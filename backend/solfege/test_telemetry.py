"""Server side of docs/TELEMETRY-DESIGN.md: client_stats, minigame plays, learning_report, grading_review."""
import copy
import csv
import io
import json
import tempfile
import uuid
from datetime import datetime, timezone as dt_timezone
from pathlib import Path
from django.conf import settings
from django.contrib.auth import get_user_model
from django.core.management import call_command
from django.test import TestCase, override_settings
from django.utils import timezone
from PIL import Image
from rest_framework.authtoken.models import Token
from rest_framework.test import APIClient
from .account_consents import POLICIES, save_choices
from .ai_consent import VERSION as AI_CONSENT_VERSION
from .accounts import delete_account
from .grading import claim_job
from .learning_report import Report
from .management.commands.grading_review import compare
from .models import AccountConsent, Attempt, GradingJob, IdempotencyRecord, MinigamePlay, UserProfile
from .recommendation import current_versions

STATS = dict(version=1, pause_count=2, skip_wait_count=1, tutorial_open_count=0, background_count=1,
             writing_active_ms=91000, stroke_count=140, stroke_removed_count=12)


class TelemetryTests(TestCase):
    @classmethod
    def setUpClass(cls):
        cls.media_directory = tempfile.TemporaryDirectory(prefix="solfege-tests-", dir=settings.FILE_UPLOAD_TEMP_DIR)
        cls.media_override = override_settings(MEDIA_ROOT=cls.media_directory.name)
        cls.media_override.enable()
        super().setUpClass()

    @classmethod
    def tearDownClass(cls):
        super().tearDownClass()
        cls.media_override.disable()
        cls.media_directory.cleanup()

    @classmethod
    def setUpTestData(cls):
        call_command("seed_questions", verbosity=0)
        buffer = io.BytesIO(); Image.new("RGB", (2660, 1692), "white").save(buffer, "PNG")
        cls.png = buffer.getvalue()
        manifest = json.loads((settings.CONTENT_ROOT / "client-content-manifest.json").read_text())
        entry = manifest["assets"]["memory-run-v3.json"]
        cls.memory_sha = entry["sha256"]
        catalog = json.loads((settings.CONTENT_ROOT / manifest["files"][entry["sha256"]]["path"]).read_text())
        cls.excerpt = catalog["excerpts"][0]

    def setUp(self):
        self.client = APIClient()
        self.act_as("learner")

    def act_as(self, username, consent=True, **extra):
        self.user, created = get_user_model().objects.get_or_create(username=username, defaults=extra)
        token, _ = Token.objects.get_or_create(user=self.user)
        self.client.credentials(HTTP_AUTHORIZATION="Bearer " + token.key)
        if created:
            self.consent(consent)
            # Exams send answers to the AI grader only after the account's own AI sharing consent.
            UserProfile.objects.update_or_create(user=self.user, defaults=dict(ai_consent_version=AI_CONSENT_VERSION, ai_consented_at=timezone.now()))

    def consent(self, telemetry, at=datetime(2026, 1, 1, tzinfo=dt_timezone.utc)):
        """Accepts the required consents and sets analytics; an acceptance is dated before the fixture plays."""
        save_choices(self.user, {kind: {"version": policy["version"], "accepted": telemetry if kind == "telemetry" else True}
                                 for kind, policy in POLICIES.items()})
        if telemetry and at is not None:
            AccountConsent.objects.filter(user=self.user).update(created_at=at)

    def post(self, path, data=None, key=None):
        return self.client.post("/api/v1/" + path, data, format="json", HTTP_IDEMPOTENCY_KEY=key or str(uuid.uuid4()))

    def begin(self, mode="exam", version=None):
        if version is None:
            taken = Attempt.objects.filter(user=self.user).values("question_version__question_id")
            pool = current_versions(mode if mode == "exam" else "practice")
            version = pool.exclude(question_id__in=taken).order_by("question__order").first()
        q = version.metadata
        data = {"question_id": q["id"], "question_version": q["version"]}
        if mode == "practice":
            data["mode"] = "practice"
        attempt = self.post("attempts/", data)
        self.assertEqual(attempt.status_code, 201, attempt.data)
        self.assertEqual(self.post(f'attempts/{attempt.data["id"]}/start/').status_code, 200)
        return attempt.data

    def upload(self, attempt):
        file = io.BytesIO(self.png); file.name = "answer.png"
        response = self.client.post(f'/api/v1/attempts/{attempt["id"]}/answers/', {
            "image": file, "client_answer_id": str(uuid.uuid4()), "answer_format_version": "1",
            "sheet_layout_id": attempt["question"]["sheet_layout"]["id"]}, format="multipart", HTTP_IDEMPOTENCY_KEY=str(uuid.uuid4()))
        self.assertEqual(response.status_code, 201, response.data)
        return response.data

    def graded_exam(self, score, version=None, annotations=()):
        attempt = self.begin("exam", version)
        answer = self.upload(attempt)
        submitted = self.post(f'attempts/{attempt["id"]}/submit/', {"answer_id": answer["id"]})
        self.assertEqual(submitted.status_code, 202, submitted.data)
        job = claim_job()
        GradingJob.objects.filter(id=job.id).update(status="completed", stage="done", score=score, pitch_accuracy=score / 100,
                                                    rhythm_accuracy=score / 100, annotations=list(annotations),
                                                    error_observations=[dict(source="ai", error_type=a["type"], measure=a["measure"]) for a in annotations],
                                                    usage={"total_tokens": 1000, "cost": 0.01})
        return Attempt.objects.get(id=attempt["id"])

    # client_stats ------------------------------------------------------------------------
    def test_client_stats_are_kept_from_the_first_submission_and_validated(self):
        attempt = self.begin("exam")
        answer = self.upload(attempt)
        path = f'attempts/{attempt["id"]}/submit/'
        for broken in ({**STATS, "extra": 1}, {**STATS, "version": 2}, {**STATS, "pause_count": -1},
                       {**STATS, "writing_active_ms": 1.5}, {**STATS, "stroke_count": True}, [STATS]):
            response = self.post(path, {"answer_id": answer["id"], "client_stats": broken})
            self.assertEqual((response.status_code, response.data["error"]["code"]), (400, "VALIDATION_ERROR"), broken)
        self.assertEqual(Attempt.objects.get(id=attempt["id"]).status, "in_progress")
        key = str(uuid.uuid4())
        self.assertEqual(self.post(path, {"answer_id": answer["id"], "client_stats": STATS}, key=key).status_code, 202)
        # A retry whose counts moved on (a pause tapped while offline) replays instead of conflicting.
        again = self.post(path, {"answer_id": answer["id"], "client_stats": {**STATS, "pause_count": 3}}, key=key)
        self.assertEqual(again.status_code, 202, again.data)
        self.assertEqual(self.post(path, {"answer_id": answer["id"]}).status_code, 202)
        self.assertEqual(Attempt.objects.get(id=attempt["id"]).client_stats, STATS)

    def test_client_stats_need_analytics_consent_and_go_with_its_withdrawal(self):
        self.act_as("declined", consent=False)
        attempt = self.begin("exam"); answer = self.upload(attempt)
        response = self.post(f'attempts/{attempt["id"]}/submit/', {"answer_id": answer["id"], "client_stats": STATS})
        self.assertEqual(response.status_code, 202, "a missing consent never blocks the submission")
        self.assertEqual(Attempt.objects.get(id=attempt["id"]).client_stats, {})
        self.act_as("learner")
        attempt = self.begin("exam"); answer = self.upload(attempt)
        self.assertEqual(self.post(f'attempts/{attempt["id"]}/submit/', {"answer_id": answer["id"], "client_stats": STATS}).status_code, 202)
        self.assertEqual(self.send(self.echo_play()).status_code, 201)
        self.consent(False)
        self.assertEqual(Attempt.objects.get(id=attempt["id"]).client_stats, {})
        self.assertFalse(MinigamePlay.objects.filter(user=self.user).exists())
        self.assertFalse(IdempotencyRecord.objects.filter(user=self.user, path="/api/v1/drills/plays/").exists())
        self.assertEqual(Attempt.objects.get(id=attempt["id"]).status, "submitted", "the learning record itself stays")

    def test_practice_submission_without_stats_still_works(self):
        attempt = self.begin("practice")
        answer = self.upload(attempt)
        response = self.post(f'attempts/{attempt["id"]}/submit/', {"answer_id": answer["id"]})
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(Attempt.objects.get(id=attempt["id"]).client_stats, {})

    # minigame plays ----------------------------------------------------------------------
    def memory_play(self, **changes):
        expected = [60, 62, 64, 65]
        play = dict(client_play_id=str(uuid.uuid4()), game="memoryRun", source="daily", started_at="2026-12-01T10:00:00+09:00",
                    active_ms=30000, catalog_sha256=self.memory_sha, excerpt_id=self.excerpt["id"], level="beginner",
                    mode="standard", first=self.excerpt["first"], bars=self.excerpt["bars"], quarter_bpm=80,
                    expected=expected, given_indices=[0], actual=[None, 62, 64, 66], outcome="submitted",
                    listen_starts=2, listen_completed=1, interruptions=0, replay_with_count_in=1, replay_direct=0,
                    prior_exposures=0, prior_pattern_exposures=0, input_policy="keyboard", retry_of=None)
        play.update(changes)
        return play

    def echo_play(self, **changes):
        play = dict(client_play_id=str(uuid.uuid4()), game="echoDragon", source="stairs", started_at="2026-12-01T01:00:00Z",
                    active_ms=40000, stage=3, version="echo-interval-stages-1", distances=[2, -3, 4, 5, -7, 12, 1, -2, 3, 4],
                    errors=[0, 1, 0, 0, 0, 0, 0, 0, 0, 0], solved=[True] * 10, outcome="complete")
        play.update(changes)
        return play

    def send(self, play, key=None):
        return self.post("drills/plays/", play, key=key or play["client_play_id"])

    def test_memory_run_is_regraded_against_the_published_catalog(self):
        response = self.send(self.memory_play())
        self.assertEqual(response.status_code, 201, response.data)
        # Three graded notes (the given first note is not graded), two right: 67%, not cleared.
        self.assertEqual(response.data["result"], dict(source="deterministic", outcome="submitted", graded_notes=3,
                                                       correct_notes=2, accuracy=67, clear=False))
        abandoned = self.send(self.memory_play(outcome="abandoned", actual=[None, None, None, None]))
        self.assertIsNone(abandoned.data["result"]["accuracy"])
        self.assertEqual(self.send(self.memory_play(catalog_sha256="0" * 64)).data["error"]["code"], "MINIGAME_CATALOG_MISMATCH")
        for broken in (dict(first=self.excerpt["first"] + 1), dict(excerpt_id="missing"), dict(actual=[None, 62]),
                       dict(given_indices=[0, 0]), dict(quarter_bpm=5), dict(source="web"), dict(started_at="2026-12-01T10:00:00")):
            response = self.send(self.memory_play(**broken))
            self.assertEqual((response.status_code, response.data["error"]["code"]), (400, "VALIDATION_ERROR"), broken)
        extra = self.memory_play(); extra["accuracy"] = 100
        self.assertEqual(self.send(extra).status_code, 400)
        self.assertEqual(MinigamePlay.objects.count(), 2)

    def test_echo_dragon_result_is_recomputed_and_impossible_runs_are_rejected(self):
        response = self.send(self.echo_play())
        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(response.data["result"], dict(source="deterministic", outcome="complete", solved=10, mistakes=1, clear=True, first_try=9))
        failed = self.echo_play(errors=[1, 1, 0, 1, 0, 0, 0, 0, 0, 0], solved=[True, True, True] + [False] * 7, outcome="failed")
        self.assertEqual(self.send(failed).data["result"]["outcome"], "failed")
        quit_run = self.echo_play(errors=[0] * 10, solved=[True, True] + [False] * 8, outcome="quit")
        self.assertEqual(self.send(quit_run).data["result"]["solved"], 2)
        for broken in (dict(outcome="failed"), dict(solved=[True, False] + [True] * 8),
                       dict(errors=[0, 0, 0, 0, 0, 0, 0, 0, 0, 1], solved=[True] * 5 + [False] * 5, outcome="quit"),
                       dict(errors=[2, 2] + [0] * 8), dict(distances=[0] * 10), dict(stage=11)):
            response = self.send(self.echo_play(**broken))
            self.assertEqual(response.status_code, 400, broken)
        self.assertEqual(self.send(self.echo_play(version="echo-interval-stages-0")).status_code, 409)

    def test_plays_need_analytics_consent_given_before_the_play(self):
        self.act_as("declined", consent=False)
        response = self.send(self.echo_play())
        self.assertEqual((response.status_code, response.data["error"]["code"]), (403, "TELEMETRY_CONSENT_REQUIRED"))
        self.consent(True, at=None)   # accepted now, after the fixture's started_at
        response = self.send(self.memory_play())
        self.assertEqual((response.status_code, response.data["error"]["code"]), (403, "TELEMETRY_BEFORE_CONSENT"))
        self.assertEqual(self.send(self.echo_play(started_at=timezone.now().isoformat())).status_code, 201)
        self.assertEqual(MinigamePlay.objects.filter(user=self.user).count(), 1)

    def test_plays_deduplicate_by_client_id_list_per_user_and_cascade_on_deletion(self):
        play = self.echo_play()
        self.assertEqual(self.send(play).status_code, 201)
        self.assertEqual(self.send(play, key=str(uuid.uuid4())).status_code, 200)
        changed = copy.deepcopy(play); changed["active_ms"] += 1
        self.assertEqual(self.send(changed, key=str(uuid.uuid4())).data["error"]["code"], "MINIGAME_PLAY_CONFLICT")
        self.assertEqual(self.client.get("/api/v1/drills/plays/").data["count"], 1)
        learner = self.user
        self.act_as("other")
        self.assertEqual(self.client.get("/api/v1/drills/plays/").data["count"], 0)
        self.assertEqual(self.send(play).status_code, 201, "client ids are scoped to each learner")
        delete_account(learner)
        self.assertEqual(list(MinigamePlay.objects.values_list("user__username", flat=True)), ["other"])

    def test_published_api_examples_are_accepted(self):
        examples = Path(settings.BASE_DIR).parent / "docs/solfege-api/examples"
        if not examples.exists():
            self.skipTest("docs/solfege-api is not in this checkout")
        for name, game in (("minigame-play-memory-run", "memoryRun"), ("minigame-play-echo-dragon", "echoDragon")):
            play = json.loads((examples / f"{name}.json").read_text())
            response = self.send(play)
            self.assertEqual((response.status_code, response.data["game"]), (201, game), response.data)
        request = json.loads((examples / "submit-request-with-client-stats.json").read_text())
        attempt = self.begin("exam")
        request["answer_id"] = self.upload(attempt)["id"]
        self.assertEqual(self.post(f'attempts/{attempt["id"]}/submit/', request).status_code, 202)
        self.assertEqual(Attempt.objects.get(id=attempt["id"]).client_stats, request["client_stats"])

    # learning_report ---------------------------------------------------------------------
    def test_learning_report_hides_small_groups_and_leaves_out_team_accounts(self):
        since = timezone.now() - timezone.timedelta(minutes=5)
        version = current_versions("exam").order_by("question__order").first()
        error = {"id": "a1", "type": "pitch_error", "measure": 2, "note_index": 0}
        for name, score in (("u1", 60), ("u2", 70)):
            self.act_as(name)
            self.graded_exam(score, version, [error])
            Attempt.objects.filter(user=self.user).update(client_stats=STATS)
        self.act_as("team", is_staff=True)
        self.graded_exam(10, version)
        tables = Report(since).tables()
        question = next(r for r in tables["questions"] if r["question_id"] == str(version.question_id))
        self.assertEqual((question["users"], question["exam_graded"]), (2, 2))
        self.assertIsNone(question["mean_score"], "two learners are below the minimum of three")
        self.assertIn("n_small", question["flags"])
        self.act_as("u3")
        self.graded_exam(80, version)
        tables = Report(since).tables()
        question = next(r for r in tables["questions"] if r["question_id"] == str(version.question_id))
        self.assertEqual(question["mean_score"], 70)
        grading = tables["grading"][0]
        self.assertEqual((grading["jobs"], grading["completed_rate"], grading["mean_total_tokens"]), (3, 1.0, 1000))
        self.assertEqual(Report(since, include_team=True).tables()["levels"][0]["exam_graded"], 4)
        self.assertEqual(Report(since, exclude=["u3"]).tables()["levels"][0]["exam_graded"], 2)
        measures = [r for r in tables["measures"] if r["question_id"] == str(version.question_id)]
        self.assertEqual([(m["measure"], m["error_type"], m["attempts_with_error"], m["attempts"]) for m in measures], [(2, "pitch_error", 2, 3)])
        behavior = tables["behavior"][0]
        self.assertEqual((behavior["attempts"], behavior["median_pause_count"]), (2, None))
        with tempfile.TemporaryDirectory() as out:
            call_command("learning_report", since=since.date().isoformat(), out=out, stdout=io.StringIO())
            files = sorted(p.name for p in Path(out).iterdir())
            self.assertEqual(files, sorted(f"{n}.csv" for n in ("funnel", "levels", "questions", "measures", "grading", "rating", "minigames", "behavior")))
            # No cell names a learner: compare whole cells, since a numeric id can occur inside a UUID.
            learners = get_user_model().objects.filter(username__in=["u1", "u2", "u3", "team"])
            identities = {u.username for u in learners} | {str(u.id) for u in learners}
            for path in Path(out).iterdir():
                with open(path, newline="", encoding="utf-8-sig") as handle:
                    cells = {cell for row in csv.reader(handle) for cell in row}
                self.assertFalse(cells & identities, path.name)

    def test_minigame_table_reads_uploaded_plays(self):
        since = timezone.now() - timezone.timedelta(minutes=5)
        for name in ("a", "b", "c"):
            self.act_as(name)
            self.assertEqual(self.send(self.echo_play()).status_code, 201)
        row = next(r for r in Report(since).minigames() if r["game"] == "echoDragon")
        self.assertEqual((row["plays"], row["users"], row["clear_rate"], row["mean_accuracy"]), (3, 3, 1.0, 90.0))

    # grading_review ----------------------------------------------------------------------
    def test_grading_review_samples_learner_jobs_and_scores_agreement(self):
        error = {"id": "a1", "type": "pitch_error", "measure": 3, "note_index": 0}
        self.act_as("r1"); self.graded_exam(80, annotations=[error])
        self.act_as("team", is_staff=True); self.graded_exam(50)
        with tempfile.TemporaryDirectory() as out:
            call_command("grading_review", "sample", "--count", "5", "--seed", "1", "--out", out, "--copy-images", stdout=io.StringIO())
            with open(Path(out) / "review.csv", encoding="utf-8-sig") as handle:
                rows = list(csv.DictReader(handle))
            self.assertEqual(len(rows), 1, "the team account's job is not sampled")
            self.assertEqual((rows[0]["ai_score"], rows[0]["ai_error_measures"]), ("80", "3"))
            self.assertTrue((Path(out) / rows[0]["answer_image"]).exists())
        rows[0].update(human_score="65", human_error_measures="3 4")
        summary = compare(rows + [dict(rows[0], human_score="")])
        self.assertEqual(len(summary), 1)
        self.assertEqual((summary[0]["reviewed"], summary[0]["within_10_rate"], summary[0]["mean_abs_diff"],
                          summary[0]["mean_measure_jaccard"], summary[0]["measures_missed_by_ai"]), (1, 0.0, 15.0, 0.5, 1))

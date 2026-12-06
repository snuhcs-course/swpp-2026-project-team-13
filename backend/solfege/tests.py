import hashlib
import io
import json
import subprocess
import uuid
import tempfile
from pathlib import Path
from django.conf import settings
from django.test import override_settings
from unittest.mock import patch
from django.contrib.auth import get_user_model
from django.core.management import call_command
from django.db.models import F
from django.test import TestCase, SimpleTestCase
from PIL import Image
from rest_framework.authtoken.models import Token
from rest_framework.test import APIClient
from .grading import claim_job, execute_job, validate_result
from .models import Answer, Attempt, GradingJob, Question, QuestionVersion
from .practice_bank import manifest as difficulty_manifest
from .question_pools import ids as pool_ids, membership
from .recommendation import current_versions

class FlowTests(TestCase):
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
        assert Path(cls.media_directory.name).resolve().is_relative_to(Path(settings.FILE_UPLOAD_TEMP_DIR).resolve())
        cls.media_directory.cleanup()

    @classmethod
    def setUpTestData(cls):
        call_command("seed_questions", verbosity=0)
        cls.user = get_user_model().objects.create_user(username="learner")
        cls.token = Token.objects.create(user=cls.user).key
        buffer = io.BytesIO(); Image.new("RGB", (2660,1692), "white").save(buffer, "PNG")
        cls.png = buffer.getvalue()

    def setUp(self):
        self.client = APIClient()
        self.client.credentials(HTTP_AUTHORIZATION="Bearer " + self.token)
        self.accept_ai_consent()

    def accept_ai_consent(self):
        """The signed-in learner allows AI grading; without it a submission answers AI_CONSENT_REQUIRED."""
        from .ai_consent import VERSION
        response = self.client.post("/api/v1/me/ai-consent/", {"version":VERSION,"accepted":True}, format="json")
        self.assertEqual(response.status_code, 200, response.data)

    def post(self, path, data=None, key=None, **kwargs):
        options = {"HTTP_IDEMPOTENCY_KEY": key or str(uuid.uuid4())}
        return self.client.post("/api/v1/"+path, data, format="json", **options, **kwargs)

    def current_questions(self):
        return QuestionVersion.objects.filter(version=F("question__current_version")).order_by("question__order")

    def begin(self):
        q = current_versions("exam").exclude(question_id__in=Attempt.objects.filter(user=self.user).values("question_version__question_id")).order_by("question__order").first().metadata
        response = self.post("attempts/", {"question_id":q["id"], "question_version":q["version"]})
        self.assertEqual(response.status_code, 201, response.data)
        attempt = response.data
        response = self.post(f'attempts/{attempt["id"]}/start/')
        self.assertEqual(response.status_code, 200)
        return attempt

    def upload(self, attempt, client_id=None, key=None, png=None):
        file = io.BytesIO(self.png if png is None else png); file.name="answer.png"
        return self.client.post(f'/api/v1/attempts/{attempt["id"]}/answers/', {"image":file, "client_answer_id":client_id or str(uuid.uuid4()), "answer_format_version":"1", "sheet_layout_id":attempt["question"]["sheet_layout"]["id"]}, format="multipart", HTTP_IDEMPOTENCY_KEY=key or str(uuid.uuid4()))

    def submitted(self):
        attempt = self.begin()
        answer = self.upload(attempt)
        self.assertEqual(answer.status_code, 201, answer.data)
        response = self.post(f'attempts/{attempt["id"]}/submit/', {"answer_id":answer.data["id"]})
        self.assertEqual(response.status_code, 202, response.data)
        return attempt, answer.data, response.data


    def test_classical_collection_is_separate_and_paginates_with_composer_and_key(self):
        from urllib.parse import urlsplit
        practice = self.client.get("/api/v1/questions/")
        self.assertEqual(practice.data["count"],len(pool_ids("practice")))
        url = "/api/v1/questions/?collection=classical&page_size=3"
        results = []
        while url:
            response = self.client.get(url)
            self.assertEqual(response.status_code,200,response.data)
            self.assertEqual(response.data["count"],34)
            results.extend(response.data["results"])
            next_url = response.data["next"]
            if next_url:
                self.assertIn("collection=classical",next_url)
                parts = urlsplit(next_url); url = parts.path+"?"+parts.query
            else: url = None
        self.assertEqual(len({q["id"] for q in results}),34)
        self.assertEqual(len({q["composer"] for q in results}),9)
        self.assertEqual(sum(q["composer"]=="브람스" for q in results),10)
        self.assertEqual(sum(q["composer"]=="말러" for q in results),13)
        self.assertEqual([q["id"] for q in results],json.loads((settings.CONTENT_ROOT/"classical-question-order.json").read_text(encoding="utf-8")))
        for summary in results:
            self.assertEqual(summary["collection"],"classical")
            q = self.client.get(f'/api/v1/questions/{summary["id"]}/').data
            self.assertGreaterEqual(summary['difficulty_score'],0)
            self.assertEqual(summary['difficulty_score'],q['difficulty_score'])
            self.assertEqual(summary['tempo'],q['tempo'])
            self.assertNotIn('practice_level',q)
            self.assertEqual(q["key_signature"],summary["key_signature"])
            template = self.client.get(urlsplit(q["sheet_layout"]["template_png_url"]).path)
            self.assertEqual(template.status_code,200)
            data = b"".join(template.streaming_content)
            self.assertEqual(hashlib.sha256(data).hexdigest(),q["sheet_layout"]["template_sha256"])
            self.assertEqual(q["correct_score"]["renderer"],"MuseScore Studio 4.6.3")
        self.assertEqual(self.client.get("/api/v1/questions/?collection=unknown").status_code,400)

    def test_recommended_question_is_a_current_non_classical_question(self):
        ids = set()
        for _ in range(30):
            response = self.client.get("/api/v1/questions/recommended/")
            self.assertEqual(response.status_code,200,response.data)
            self.assertNotEqual(response.data.get("collection"),"classical")
            version = QuestionVersion.objects.get(question_id=response.data["id"],version=response.data["version"])
            self.assertEqual(version.version,version.question.current_version)
            self.assertEqual(response.data["id"],self.client.get(f'/api/v1/questions/{response.data["id"]}/').data["id"])
            ids.add(response.data["id"])
        self.assertEqual(len(ids),1)  # Pinned until an attempt reserves the question.

    def test_recommended_question_skips_unpublished_and_reports_when_none_remain(self):
        keep = self.client.get("/api/v1/questions/recommended/").data["id"]
        Question.objects.exclude(id=keep).update(published=False)
        self.assertEqual(self.client.get("/api/v1/questions/recommended/").data["id"],keep)
        Question.objects.filter(id=keep).update(published=False)
        response = self.client.get("/api/v1/questions/recommended/")
        self.assertEqual(response.status_code,404)
        self.assertEqual(response.data["error"]["code"],"RECOMMENDATION_UNAVAILABLE")

    def test_recommended_question_requires_authentication(self):
        self.assertEqual(APIClient().get("/api/v1/questions/recommended/").status_code,401)

    def test_classical_uses_the_same_immutable_attempt_upload_and_submission_flow(self):
        q = self.client.get("/api/v1/questions/?collection=classical").data["results"][0]
        response = self.post("attempts/",{"question_id":q["id"],"question_version":q["version"],"mode":"practice"})
        self.assertEqual(response.status_code,201,response.data)
        attempt = response.data
        self.assertEqual(attempt["question"]["collection"],"classical")
        self.assertEqual(self.post(f'attempts/{attempt["id"]}/start/').status_code,200)
        answer = self.upload(attempt)
        self.assertEqual(answer.status_code,201,answer.data)
        submitted = self.post(f'attempts/{attempt["id"]}/submit/',{"answer_id":answer.data["id"]})
        self.assertEqual(submitted.status_code,200,submitted.data)
        restored = self.client.get(f'/api/v1/attempts/{attempt["id"]}/').data
        self.assertEqual(restored["status"],"submitted")
        self.assertEqual(restored["question"]["key_signature"],q["key_signature"])

    def test_exam_plan_countins_waits_and_timer_match_all_catalog_meters(self):
        from datetime import datetime
        import math
        for version in self.current_questions():
            if membership(version.question_id) is None and version.metadata.get("collection") != "classical":continue
            original = dict(version.metadata)
            q = self.client.get(f"/api/v1/questions/{version.question_id}/").data
            # Each row is an independent playback fixture, not an abandoned-exam chain.
            self.client.force_authenticate(get_user_model().objects.create_user(username=f"meter-{version.pk}"))
            a = self.post("attempts/", {"question_id":q["id"], "question_version":q["version"], "mode":membership(version.question_id) or "practice"}).data
            plan = a["playback_plan"]
            self.assertEqual(plan["version"], 4)
            self.assertEqual(plan["initial_delay_ms"], 2000)
            self.assertEqual(plan["pause_after_scale_ms"], 2000)
            self.assertEqual(plan["count_in"]["before_step_orders"], [1,11])
            self.assertEqual(plan["count_in"]["beats_per_measure"], q["time_signature"]["numerator"])
            self.assertEqual(plan["count_in"]["beat_unit"], q["time_signature"]["denominator"])
            self.assertEqual([s["pause_after_ms"] for s in plan["steps"]], [20000]*10+[120000])
            started = self.post(f'attempts/{a["id"]}/start/').data
            tempo=q["tempo"];factor={"quarter":1,"half":2,"dotted_quarter":1.5,"dotted_half":3}[tempo["beat_unit"]]
            self.assertEqual(plan["tempo_bpm"],tempo["bpm"]*factor)
            quarters=q["time_signature"]["numerator"]*4/q["time_signature"]["denominator"]
            # Eleven excerpts total 40 bars, plus two count-in bars and the
            # actual scale length. Silence totals 324 seconds for every meter.
            expected=math.ceil(324+(42+q["score_assets"]["scale"]["measure_count"])*quarters*60/(tempo["bpm"]*factor))
            self.assertEqual(q["recommended_duration_seconds"], expected)
            self.assertEqual(a["question"]["recommended_duration_seconds"], expected)
            self.assertEqual((datetime.fromisoformat(started["recommended_end_at"].replace("Z","+00:00")) -
                              datetime.fromisoformat(started["started_at"].replace("Z","+00:00"))).total_seconds(), expected)
            replay = self.client.get(f'/api/v1/attempts/{a["id"]}/').data
            self.assertEqual(replay["playback_plan"], plan)
            version.refresh_from_db()
            self.assertEqual(version.metadata, original)

    def test_brahms_tempo_and_classical_reordering_preserve_existing_attempt(self):
        from .playback import make_playback_plan,timed_question
        item=json.loads((settings.CONTENT_ROOT/"brahms-catalog.json").read_text(encoding="utf-8"))[0]
        old=QuestionVersion.objects.get(question_id=item["metadata"]["id"],version=1)
        snapshot=timed_question(old.metadata);plan=make_playback_plan(snapshot)
        attempt=Attempt.objects.create(user=self.user,question_version=old,question_snapshot=snapshot,playback_plan=plan)
        old.question.order=9999;old.question.save(update_fields=["order"])
        call_command("seed_questions",verbosity=0)
        old.refresh_from_db();old.question.refresh_from_db();attempt.refresh_from_db()
        self.assertEqual(old.metadata,item["metadata"])
        self.assertEqual(attempt.question_snapshot,snapshot);self.assertEqual(attempt.playback_plan,plan)
        self.assertEqual(plan["tempo_bpm"],80)
        current=self.client.get(f'/api/v1/questions/{old.question_id}/').data
        self.assertEqual(current["version"],4);self.assertEqual(current["tempo"]["bpm"],100)
        order=json.loads((settings.CONTENT_ROOT/"classical-question-order.json").read_text(encoding="utf-8"))
        self.assertEqual(old.question.order,1001+order.index(str(old.question_id)))

    def test_publish_current_sheet_preserves_the_old_version_and_attempt_plan(self):
        old_item=json.loads((settings.CONTENT_ROOT / "catalog-v1.json").read_text(encoding="utf-8"))[0]
        current=QuestionVersion.objects.get(question_id=old_item["metadata"]["id"],version=2)
        old=QuestionVersion.objects.create(question=current.question,version=1,metadata=old_item["metadata"],main_path=old_item["main_path"],scale_path=old_item["scale_path"])
        current.question.current_version=1;current.question.save(update_fields=["current_version"])
        # The backend container does not include repository docs; keep an equivalent legacy snapshot here.
        from .playback import make_playback_plan
        legacy=make_playback_plan(old.metadata)
        legacy.update(version=3,tempo_bpm=96,instrument_profile_id="sori-piano-v1")
        legacy.pop("tempo")
        snapshot=dict(old.metadata); snapshot["recommended_duration_seconds"]=407
        attempt=Attempt.objects.create(user=self.user,question_version=old,question_snapshot=snapshot,playback_plan=legacy)
        call_command("seed_questions",verbosity=0)
        current.question.refresh_from_db();old.refresh_from_db()
        self.assertEqual(current.question.current_version,5)
        self.assertEqual(old.metadata,old_item["metadata"])
        response=self.client.get(f"/api/v1/attempts/{attempt.id}/")
        self.assertEqual(response.data["playback_plan"],legacy)
        self.assertEqual(response.data["question"]["version"],1)

    def test_compact_sheet_publication_keeps_existing_attempts_on_their_original_sheet(self):
        from .playback import make_playback_plan, timed_question
        original=QuestionVersion.objects.get(question_id=self.current_questions().first().question_id,version=2)
        snapshot=timed_question(original.metadata)
        existing=Attempt.objects.create(user=self.user,question_version=original,question_snapshot=snapshot,playback_plan=make_playback_plan(snapshot))
        call_command("seed_questions",verbosity=0)
        restored=self.client.get(f"/api/v1/attempts/{existing.id}/").data
        self.assertEqual(restored["question"]["version"],2)
        self.assertEqual(restored["question"]["sheet_layout"],snapshot["sheet_layout"] | {"template_png_url":restored["question"]["sheet_layout"]["template_png_url"]})
        self.assertEqual(restored["question"]["sheet_layout"]["systems"][1]["staff_line_y"][0],499)
        self.assertEqual(self.post(f"attempts/{existing.id}/start/").status_code,200)
        old_answer=self.upload(restored)
        self.assertEqual(old_answer.status_code,201,old_answer.data)
        current=self.client.get(f"/api/v1/questions/{original.question_id}/").data
        # The v4, v5 and MuseScore v6 sheets are new versions on top of version 2.
        self.assertEqual(current["version"],5)
        self.assertTrue(current["sheet_layout"]["id"].endswith("-v6"))
        self.assertEqual(current["sheet_layout"]["display_height"],574)
        self.assertEqual(current["sheet_layout"]["systems"][1]["staff_line_y"][0],340)
        self.assertEqual(current["sheet_layout"]["systems"][0]["barline_x"],current["sheet_layout"]["systems"][1]["barline_x"])
        compact=QuestionVersion.objects.get(question_id=original.question_id,version=3)
        self.assertTrue(compact.metadata["sheet_layout"]["id"].endswith("-v4"))
        self.assertEqual(current["score_assets"]["main"]["sha256"],snapshot["score_assets"]["main"]["sha256"])
        existing.refresh_from_db();original.refresh_from_db()
        self.assertEqual(existing.question_snapshot,snapshot)

    def test_full_catalog_pagination_and_owner_visibility(self):
        response = self.client.get("/api/v1/questions/")
        self.assertEqual(response.status_code, 200)
        expected={q:r for q,r in difficulty_manifest()['records'].items() if q in set(pool_ids('practice'))}
        self.assertEqual(response.data["count"],len(expected))
        results=list(response.data["results"])
        while response.data["next"]:
            response=self.client.get(response.data["next"])
            self.assertEqual(response.status_code,200)
            results.extend(response.data["results"])
        self.assertEqual(len(results),len(expected))
        self.assertEqual({q['id'] for q in results},set(expected))
        from collections import Counter
        self.assertEqual(Counter(q['practice_level'] for q in results),Counter(r['level'] for r in expected.values()))
        for q in results:
            self.assertAlmostEqual(q['difficulty_score'],expected[q['id']]['score'])
            self.assertEqual(q['difficulty_version'],difficulty_manifest()['version'])
        # Every new problem resolves its authenticated score and final answer image.
        # All on-disk assets are validated by test_practice_bank.py. Exercise
        # HTTP routing for the legacy set and each new level/meter combination.
        selected=results[3:62]+list({(q['practice_level'],q['time_signature']['numerator'],q['time_signature']['denominator']):q for q in results[62:]}.values())
        for summary in selected:
            q=self.client.get(f'/api/v1/questions/{summary["id"]}/').data
            for asset in [q["score_assets"]["main"],q["score_assets"]["scale"],q["correct_score"]]:
                binary=self.client.get(asset["url"])
                self.assertEqual(binary.status_code,200)
                self.assertEqual(hashlib.sha256(b"".join(binary.streaming_content)).hexdigest(),asset["sha256"])
        attempt, answer, _ = self.submitted()
        image = self.client.get(answer["image_url"])
        self.assertEqual(hashlib.sha256(b"".join(image.streaming_content)).hexdigest(), answer["sha256"])
        stranger = get_user_model().objects.create_user(username="stranger")
        self.client.credentials(HTTP_AUTHORIZATION="Bearer "+Token.objects.create(user=stranger).key)
        self.assertEqual(self.client.get(f'/api/v1/attempts/{attempt["id"]}/').status_code, 404)
        self.assertEqual(self.client.get(answer["image_url"]).status_code, 404)

    def test_binary_accept_headers_match_the_real_ipad_client(self):
        q = self.current_questions().first().metadata
        detail = self.client.get(f'/api/v1/questions/{q["id"]}/', HTTP_ACCEPT="application/json").data
        for kind, asset in detail["score_assets"].items():
            response = self.client.get(asset["url"], HTTP_ACCEPT="application/vnd.recordare.musicxml")
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response["Content-Type"], "application/vnd.recordare.musicxml")
            self.assertEqual(hashlib.sha256(b"".join(response.streaming_content)).hexdigest(), asset["sha256"])
        response = self.client.get(detail["sheet_layout"]["template_png_url"], HTTP_ACCEPT="image/png")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response["Content-Type"], "image/png")
        b"".join(response.streaming_content)
        attempt, answer, _ = self.submitted()
        response = self.client.get(answer["image_url"], HTTP_ACCEPT="image/png")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response["Content-Type"], "image/png")
        b"".join(response.streaming_content)
        self.client.credentials()
        response = self.client.get(answer["image_url"], HTTP_ACCEPT="image/png")
        self.assertEqual(response.status_code, 401)
        self.assertEqual(response["Content-Type"], "application/json")

    def test_reference_display_is_authenticated_and_pinned_to_source(self):
        q = self.current_questions().first().metadata
        preview = self.client.get(f'/api/v1/questions/{q["id"]}/').data["correct_score"]
        response = self.client.get(preview["url"], HTTP_ACCEPT="image/png")
        self.assertEqual(response.status_code,200)
        data = b"".join(response.streaming_content)
        self.assertEqual(hashlib.sha256(data).hexdigest(),preview["sha256"])
        self.assertEqual(len(data),preview["size_bytes"])
        self.client.credentials()
        self.assertEqual(self.client.get(preview["url"],HTTP_ACCEPT="image/png").status_code,401)

    def test_submission_freezes_notation_rubric_in_job_and_keeps_note_locations(self):
        attempt, _, _ = self.submitted()
        job = claim_job()
        self.assertEqual(job.prompt_version,"exam-single-v4-teacher-1")
        self.assertIn("N4 빔과 박 묶음",job.prompt_text)
        self.assertIn("notation_suggestion",job.prompt_text)
        value = {"status":"completed","recognized_musicxml":"<score-partwise/>","score":100,"pitch_accuracy":100,"rhythm_accuracy":100,"feedback":{"summary":"음정과 리듬은 맞고 표기를 더 읽기 좋게 해 봐요.","recommendations":[]},"annotations":[{"type":"notation_error","measure":1,"note_index":2,"end_note_index":5,"message":"6/8의 빔을 3개씩 묶어 봐요."},{"type":"notation_suggestion","measure":3,"note_index":1,"end_note_index":None,"message":"권장 제자리표를 적어 봐요."}]}
        provider = {"response":{"choices":[{"finish_reason":"stop","message":{"content":json.dumps(value)}}]}}
        with self.settings(OPENROUTER_API_KEY="test-not-a-real-key"), patch("solfege.grading.subprocess.run",return_value=subprocess.CompletedProcess([],0,stdout=json.dumps(provider),stderr="")):
            execute_job(job)
        job.refresh_from_db()
        self.assertEqual(job.status,"completed")
        self.assertEqual(job.score,100)
        self.assertEqual(job.annotations[0]["end_note_index"],5)
        self.assertEqual(job.annotations[1]["type"],"notation_suggestion")

    def test_repeated_create_upload_submit_never_duplicate(self):
        q = current_versions("exam").first().metadata
        key = str(uuid.uuid4()); body={"question_id":q["id"], "question_version":q["version"]}
        first=self.post("attempts/",body,key); second=self.post("attempts/",body,key)
        self.assertEqual(first.data,second.data)
        self.assertEqual(Attempt.objects.count(),1)
        attempt=first.data; self.post(f'attempts/{attempt["id"]}/start/')
        client_id=str(uuid.uuid4()); key=str(uuid.uuid4())
        one=self.upload(attempt,client_id,key); two=self.upload(attempt,client_id,key)
        self.assertEqual(one.data,two.data); self.assertEqual(Answer.objects.count(),1)
        key=str(uuid.uuid4()); path=f'attempts/{attempt["id"]}/submit/'; data={"answer_id":one.data["id"]}
        first=self.post(path,data,key); second=self.post(path,data,key)
        self.assertEqual(first.data,second.data); self.assertEqual(GradingJob.objects.count(),1)
        self.assertEqual(self.upload(attempt,client_id,key=str(uuid.uuid4())).status_code,201)
        self.assertEqual(self.upload(attempt).status_code,409)

    def test_zero_score_and_feedback_survive_worker_and_reload(self):
        attempt, answer, queued = self.submitted()
        job = claim_job()
        value={"status":"completed","recognized_musicxml":"<score-partwise/>","score":0,"pitch_accuracy":0.0,"rhythm_accuracy":0.0,"feedback":{"summary":"다음에는 첫 음부터 차근차근 들어봐요.","recommendations":["리듬을 먼저 불러보세요."]},"annotations":[{"type":"rhythm_error","measure":1,"message":"첫 마디의 리듬을 비교해 보세요."}]}
        provider={"response":{"id":"fixture-provider-id","choices":[{"finish_reason":"stop","message":{"content":json.dumps(value)}}],"usage":{"cost":0.01}}}
        completed=subprocess.CompletedProcess([],0,stdout=json.dumps(provider),stderr="")
        with self.settings(OPENROUTER_API_KEY="test-not-a-real-key"), patch("solfege.grading.subprocess.run",return_value=completed) as run:
            execute_job(job)
            sent=json.loads(run.call_args.kwargs["input"])
            self.assertEqual(sent["payload"]["model"],job.model)
            self.assertIn("data:image/png;base64,",sent["payload"]["messages"][1]["content"][1]["image_url"]["url"])
        response=self.client.get(f'/api/v1/attempts/{attempt["id"]}/result/')
        self.assertEqual(response.data["status"],"completed"); self.assertEqual(response.data["score"],0)
        self.assertEqual(response.data["answer_id"],answer["id"])
        self.assertGreater(response.data["annotations"][0]["bbox"]["width"],0)
        self.assertEqual(response.data['feedback']['summary'],response.data['feedback']['coach']['headline'])
        self.assertEqual(job.raw_response['choices'][0]['message']['content'],json.dumps(value))

    def test_failed_job_retry_pins_same_image_and_old_result_cannot_win(self):
        attempt, answer, _ = self.submitted(); job=claim_job()
        with self.settings(OPENROUTER_API_KEY="test-not-a-real-key"), patch("solfege.grading.subprocess.run",side_effect=subprocess.TimeoutExpired("test",1)):
            execute_job(job)
        failed=self.client.get(f'/api/v1/attempts/{attempt["id"]}/result/').data
        self.assertEqual(failed["status"],"failed"); self.assertIsNone(failed["score"])
        retried=self.post(f'attempts/{attempt["id"]}/grading-retries/')
        self.assertEqual(retried.status_code,202)
        self.assertEqual(retried.data["answer_id"],answer["id"])
        self.assertNotEqual(retried.data["job_id"],str(job.id))
        # Even a stale worker result is fenced by job state and the current_job pointer.
        with self.settings(OPENROUTER_API_KEY=""):
            self.assertEqual(execute_job(job),0)
        self.assertEqual(self.client.get(f'/api/v1/attempts/{attempt["id"]}/result/').data["job_id"],retried.data["job_id"])

    def act_as(self, username):
        """Switch the client to another learner: one learner may hold only one active exam."""
        user, _ = get_user_model().objects.get_or_create(username=username)
        token, _ = Token.objects.get_or_create(user=user)
        self.client.credentials(HTTP_AUTHORIZATION="Bearer " + token.key)
        # Each learner consents for their own account, as setUp does for the first one.
        self.accept_ai_consent()

    def unused_exam_question(self):
        return current_versions("exam").exclude(question_id__in=Attempt.objects.filter(user=self.user).values("question_version__question_id")).order_by("question__order").first().metadata

    def test_ai_grading_kill_switch_stops_new_exams_and_holds_submitted_answers(self):
        in_progress = self.begin()
        self.act_as("second")
        q = self.unused_exam_question()
        ready = self.post("attempts/", {"question_id":q["id"], "question_version":q["version"]})
        self.assertEqual(ready.status_code, 201, ready.data)
        with self.settings(AI_GRADING_ENABLED=False):
            self.assertEqual(self.post(f'attempts/{ready.data["id"]}/start/').data["error"]["code"], "EXAM_PAUSED")
            self.act_as("third")
            q = self.unused_exam_question()
            blocked = self.post("attempts/", {"question_id":q["id"], "question_version":q["version"]})
            self.assertEqual(blocked.status_code, 409)
            self.assertEqual(blocked.data["error"]["code"], "EXAM_PAUSED")
            level_test = self.post("attempts/", {"question_id":q["id"], "question_version":q["version"], "level_test_stage":1})
            self.assertEqual(level_test.data["error"]["code"], "EXAM_PAUSED")
            practice = self.client.get("/api/v1/questions/?collection=classical").data["results"][0]
            response = self.post("attempts/", {"question_id":practice["id"], "question_version":practice["version"], "mode":"practice"})
            self.assertEqual(response.status_code, 201, response.data)
            # An exam already in progress finishes: the answer is kept and its job waits, unfailed.
            self.act_as("learner")
            answer = self.upload(in_progress)
            submitted = self.post(f'attempts/{in_progress["id"]}/submit/', {"answer_id":answer.data["id"]})
            self.assertEqual(submitted.status_code, 202, submitted.data)
            self.assertEqual((submitted.data["status"], submitted.data["stage"], submitted.data["poll_after_ms"]), ("queued", "paused", 30000))
            self.assertIsNone(claim_job())
            self.assertEqual(GradingJob.objects.get(id=submitted.data["job_id"]).status, "queued")
        result = self.client.get(f'/api/v1/attempts/{in_progress["id"]}/result/').data
        self.assertEqual((result["stage"], result["poll_after_ms"]), ("pending", 2000))
        self.assertEqual(str(claim_job().id), submitted.data["job_id"])
        self.act_as("second")
        self.assertEqual(self.post(f'attempts/{ready.data["id"]}/start/').status_code, 200)

    def test_ai_grading_kill_switch_blocks_retries_until_enabled(self):
        attempt, _, _ = self.submitted(); job = claim_job()
        with self.settings(OPENROUTER_API_KEY=""):
            execute_job(job)
        with self.settings(AI_GRADING_ENABLED=False):
            response = self.post(f'attempts/{attempt["id"]}/grading-retries/')
            self.assertEqual((response.status_code, response.data["error"]["code"]), (409, "EXAM_PAUSED"))
        self.assertEqual(self.post(f'attempts/{attempt["id"]}/grading-retries/').status_code, 202)

    def test_check_alerts_reports_backlog_stuck_jobs_and_failures(self):
        from datetime import timedelta
        from django.utils import timezone
        from .management.commands.check_alerts import find_problems
        keys = lambda **options: [key for key, _ in find_problems(**options)]
        self.assertEqual(keys(), [])
        _, _, first = self.submitted()
        created = GradingJob.objects.get(id=first["job_id"]).created_at
        self.assertEqual(keys(now=created + timedelta(minutes=4)), [])
        self.assertEqual(keys(now=created + timedelta(minutes=6)), ["grading_backlog"])
        with self.settings(AI_GRADING_ENABLED=False):
            self.assertEqual(keys(now=created + timedelta(minutes=6)), ["ai_grading_paused"])
        job = claim_job()
        GradingJob.objects.filter(id=job.id).update(lease_expires_at=timezone.now() - timedelta(minutes=5))
        self.assertEqual(keys(), ["grading_stuck"])
        failure = {"code": "ENGINE_UNAVAILABLE", "message": "test", "retryable": True}
        GradingJob.objects.filter(id=job.id).update(status="failed", failure=failure, updated_at=timezone.now())
        self.act_as("second"); self.submitted(); self.assertIsNotNone(claim_job())
        GradingJob.objects.filter(status="processing").update(status="failed", failure=failure, updated_at=timezone.now())
        self.assertEqual(keys(), [], "two finished jobs are below the minimum sample")
        self.act_as("third"); self.submitted(); self.assertIsNotNone(claim_job())
        GradingJob.objects.filter(status="processing").update(status="completed", updated_at=timezone.now())
        problems = find_problems()
        self.assertEqual([key for key, _ in problems], ["grading_failures"])
        self.assertIn("2/3", problems[0][1]); self.assertIn("ENGINE_UNAVAILABLE 2", problems[0][1])
        out = io.StringIO(); call_command("check_alerts", stdout=out)
        self.assertTrue(out.getvalue().startswith("grading_failures\t"))
        self.assertEqual(keys(now=timezone.now() + timedelta(hours=1)), [])

    def test_rejects_wrong_size_and_missing_auth(self):
        attempt=self.begin(); data=io.BytesIO(); Image.new("RGB",(20,20),"white").save(data,"PNG")
        self.assertEqual(self.upload(attempt,png=data.getvalue()).status_code,422)
        self.client.credentials()
        self.assertEqual(self.client.get("/api/v1/me/").status_code,401)

class ResultValidationTests(SimpleTestCase):
    def test_invalid_note_ranges_cannot_be_persisted(self):
        layout = json.loads((settings.CONTENT_ROOT / "catalog.json").read_text(encoding="utf-8"))[0]["metadata"]["sheet_layout"]
        for note,end,measure in [(0,None,1),(True,None,1),(3,2,1),(None,2,1),(1,None,None),(129,None,1)]:
            value = {"status":"completed","recognized_musicxml":"","score":100,"pitch_accuracy":100,"rhythm_accuracy":100,"feedback":{"summary":"확인해요.","recommendations":[]},"annotations":[{"type":"notation_error","measure":measure,"note_index":note,"end_note_index":end,"message":"확인해요."}]}
            with self.subTest(note=note,end=end,measure=measure), self.assertRaises(ValueError):
                validate_result(value,layout)

    def test_uncertain_result_cannot_include_numeric_scores(self):
        value={"status":"needs_review","recognized_musicxml":"","score":80,"pitch_accuracy":None,"rhythm_accuracy":None,"feedback":{"summary":"확인이 필요해요.","recommendations":[]},"annotations":[]}
        with self.assertRaises(ValueError):
            validate_result(value,{})

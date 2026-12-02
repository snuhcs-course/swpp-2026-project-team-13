"""Aggregates for docs/TELEMETRY-DESIGN.md 3.2–3.3, computed from the learning records the server
already keeps. Output rows never carry usernames or user ids; aggregate values in a row seen by
fewer than `min_users` learners are left blank, and every row states its sample size."""
import math
import os
import statistics
from collections import Counter, defaultdict
from datetime import timedelta
from django.contrib.auth import get_user_model
from django.db.models import Q
from django.utils import timezone
from .models import AIFeedbackRating, Attempt, ExamRatingChange, GradingJob, MinigamePlay, RhythmPlay

ABANDON_AFTER = timedelta(hours=24)
SMALL_N = 5
PENDING = ("queued", "processing")


def team_user_ids(extra_usernames=()):
    """Staff, superusers and the named team accounts. Practice accounts made with
    create_practice_user are created_via="admin" like testers, so that field cannot tell them apart."""
    names = {n.strip() for n in extra_usernames if n.strip()}
    names |= {n.strip() for n in os.getenv("LEARNING_REPORT_TEAM_USERS", "").split(",") if n.strip()}
    query = Q(is_staff=True) | Q(is_superuser=True) | Q(username__in=names)
    return set(get_user_model().objects.filter(query).values_list("id", flat=True))


def mean(values):
    values = [v for v in values if v is not None]
    return round(statistics.fmean(values), 3) if values else None


def median(values):
    values = [v for v in values if v is not None]
    return round(statistics.median(values), 3) if values else None


def percentile(values, p):
    values = sorted(v for v in values if v is not None)
    if not values:
        return None
    k = (len(values) - 1) * p
    lo, hi = math.floor(k), math.ceil(k)
    return round(values[lo] + (values[hi] - values[lo]) * (k - lo), 3)


def ratio(part, whole):
    return round(part / whole, 3) if whole else None


def ranks(values):
    order = sorted(range(len(values)), key=lambda i: values[i])
    result = [0.0] * len(values)
    i = 0
    while i < len(order):
        j = i
        while j + 1 < len(order) and values[order[j + 1]] == values[order[i]]:
            j += 1
        for k in range(i, j + 1):
            result[order[k]] = (i + j) / 2 + 1
        i = j + 1
    return result


def spearman(xs, ys):
    pairs = [(x, y) for x, y in zip(xs, ys) if x is not None and y is not None]
    if len(pairs) < 3:
        return None
    rx, ry = ranks([p[0] for p in pairs]), ranks([p[1] for p in pairs])
    mx, my = statistics.fmean(rx), statistics.fmean(ry)
    sx = math.sqrt(sum((a - mx) ** 2 for a in rx)); sy = math.sqrt(sum((b - my) ** 2 for b in ry))
    if not sx or not sy:
        return None
    return round(sum((a - mx) * (b - my) for a, b in zip(rx, ry)) / (sx * sy), 3)


def level_of(snapshot):
    if snapshot.get("collection") == "classical":
        return "classical"
    level = snapshot.get("practice_level")
    return str(level) if level is not None else "unknown"


class Report:
    def __init__(self, since, until=None, exclude=(), include_team=False, min_users=3, now=None):
        self.now = now or timezone.now()
        self.since, self.until, self.min_users = since, until or self.now, min_users
        self.excluded = set() if include_team else team_user_ids(exclude)
        attempts = Attempt.objects.filter(created_at__gte=self.since, created_at__lt=self.until).exclude(user_id__in=self.excluded)
        self.attempts = list(attempts.select_related("current_job", "question_version").prefetch_related("self_assessments"))
        ids = [a.id for a in self.attempts]
        self.jobs = list(GradingJob.objects.filter(attempt_id__in=ids).select_related("attempt"))
        self.changes = {c.attempt_id: c for c in ExamRatingChange.objects.filter(attempt_id__in=ids)}
        self.stars = {r.job_id: r.stars for r in AIFeedbackRating.objects.filter(job__attempt_id__in=ids)}

    # Helpers -----------------------------------------------------------------------------
    def hide(self, users, value):
        return value if users >= self.min_users else None

    def abandoned(self, a):
        return a.started_at is not None and a.submitted_at is None and self.now - a.started_at > ABANDON_AFTER

    @staticmethod
    def final_job(a):
        job = a.current_job
        return job if job is not None and job.status == "completed" else None

    @staticmethod
    def self_review(a):
        reviews = sorted(a.self_assessments.all(), key=lambda r: r.revision)
        return reviews[-1] if reviews else None

    def self_error_ratio(self, a):
        review = self.self_review(a)
        measures = a.question_snapshot.get("measure_count")
        if review is None or not review.completed or not measures:
            return None
        return len(review.errors) / measures

    # Tables ------------------------------------------------------------------------------
    def funnel(self):
        groups = defaultdict(list)
        for a in self.attempts:
            groups[(timezone.localtime(a.created_at).date().isoformat(), a.mode)].append(a)
        rows = []
        for (day, mode), items in sorted(groups.items()):
            users = len({a.user_id for a in items})
            started = [a for a in items if a.started_at]
            submitted = [a for a in started if a.submitted_at]
            reviewed = [a for a in submitted if mode == "practice" and getattr(self.self_review(a), "completed", False)]
            rows.append(dict(date=day, mode=mode, users=users, created=len(items), started=len(started), submitted=len(submitted),
                             completion_rate=self.hide(users, ratio(len(submitted), len(started))),
                             self_assessment_completed=len(reviewed) if mode == "practice" else "",
                             abandoned=sum(self.abandoned(a) for a in items)))
        return rows

    def levels(self):
        groups = defaultdict(list)
        for a in self.attempts:
            groups[level_of(a.question_snapshot)].append(a)
        rows = []
        for level, items in sorted(groups.items()):
            exams = [(a, self.final_job(a)) for a in items if a.mode == "exam" and self.final_job(a)]
            practice = [a for a in items if a.mode == "practice" and a.submitted_at]
            users = len({a.user_id for a in items})
            exam_users = len({a.user_id for a, _ in exams})
            practice_users = len({a.user_id for a in practice})
            rows.append(dict(level=level, users=users, exam_graded=len(exams), exam_users=exam_users,
                             mean_score=self.hide(exam_users, mean(j.score for _, j in exams)),
                             mean_pitch_accuracy=self.hide(exam_users, mean(j.pitch_accuracy for _, j in exams)),
                             mean_rhythm_accuracy=self.hide(exam_users, mean(j.rhythm_accuracy for _, j in exams)),
                             practice_submitted=len(practice), practice_users=practice_users,
                             practice_error_measure_ratio=self.hide(practice_users, mean(self.self_error_ratio(a) for a in practice))))
        return rows

    def measure_counts(self):
        """(question version, measure, error type, source) -> attempts with that error, and attempts seen."""
        hits, seen = Counter(), Counter()
        for a in self.attempts:
            key = (str(a.question_version.question_id), a.question_version.version)
            job = self.final_job(a) if a.mode == "exam" else None
            if job is not None:
                seen[key + ("ai",)] += 1
                for pair in {(o.get("measure"), o.get("error_type")) for o in job.error_observations if o.get("measure")}:
                    hits[key + pair + ("ai",)] += 1
            review = self.self_review(a) if a.mode == "practice" else None
            if review is not None and review.completed:
                seen[key + ("self",)] += 1
                for item in review.errors:
                    for kind in item["types"]:
                        hits[key + (item["measure"], kind, "self")] += 1
        return hits, seen

    def measures(self):
        hits, seen = self.measure_counts()
        rows = []
        for (qid, version, measure, kind, source), count in sorted(hits.items(), key=lambda kv: (kv[0][0], kv[0][1], kv[0][2], kv[0][3], kv[0][4])):
            n = seen[(qid, version, source)]
            rows.append(dict(question_id=qid, question_version=version, measure=measure, error_type=kind, source=source,
                             attempts_with_error=count, attempts=n, rate=ratio(count, n)))
        return rows

    def questions(self):
        groups = defaultdict(list)
        for a in self.attempts:
            groups[(str(a.question_version.question_id), a.question_version.version)].append(a)
        level_scores = defaultdict(list)
        stats = {}
        for key, items in groups.items():
            exams = [(a, self.final_job(a)) for a in items if a.mode == "exam" and self.final_job(a)]
            scores = [j.score for _, j in exams]
            stats[key] = (items, exams)
            if scores:
                level_scores[level_of(items[0].question_snapshot)].append(statistics.fmean(scores))
        level_median = {level: statistics.median(v) for level, v in level_scores.items()}
        hits, seen = self.measure_counts()
        hotspots = defaultdict(float)
        for (qid, version, measure, kind, source), count in hits.items():
            n = seen[(qid, version, source)]
            if n >= SMALL_N:
                hotspots[(qid, version)] = max(hotspots[(qid, version)], count / n)
        rows = []
        for key, (items, exams) in sorted(stats.items()):
            snap = items[0].question_snapshot
            level = level_of(snap)
            users = len({a.user_id for a in items})
            exam_users = len({a.user_id for a, _ in exams})
            started = [a for a in items if a.started_at]
            exam_jobs = [j for j in self.jobs if j.attempt.question_version_id == items[0].question_version_id and j.status not in PENDING]
            scores = [j.score for _, j in exams]
            before = [self.changes[a.id].before if a.id in self.changes else None for a, _ in exams]
            residuals = [self.changes[a.id].grade - self.changes[a.id].expected_score for a, _ in exams if a.id in self.changes]
            practice = [a for a in items if a.mode == "practice" and a.submitted_at]
            mean_score = mean(scores)
            discrimination = spearman(scores, before)
            abandon_rate = ratio(sum(self.abandoned(a) for a in started), len(started))
            flags = []
            n = len(exams) + len(practice)
            if n < SMALL_N:
                flags.append("n_small")
            else:
                if mean_score is not None and level in level_median and abs(mean_score - level_median[level]) > 20:
                    flags.append("level_outlier")
                if discrimination is not None and len(exams) >= SMALL_N and discrimination <= 0:
                    flags.append("non_discriminating")
                if hotspots.get(key, 0) >= 0.6:
                    flags.append("measure_hotspot")
                if abandon_rate is not None and len(started) >= SMALL_N and abandon_rate >= 0.3:
                    flags.append("high_abandon")
            rows.append(dict(
                question_id=key[0], question_version=key[1], title=snap.get("title", ""), collection=snap.get("collection") or "practice",
                level=level, difficulty_score=snap.get("difficulty_score"), difficulty_version=snap.get("difficulty_version", ""),
                users=users, started=len(started), exam_graded=len(exams), practice_submitted=len(practice),
                mean_score=self.hide(exam_users, mean_score),
                rating_residual=self.hide(exam_users, mean(residuals)),
                discrimination=self.hide(exam_users, discrimination),
                abandon_rate=self.hide(users, abandon_rate),
                grading_failed_rate=self.hide(exam_users, ratio(sum(j.status == "failed" for j in exam_jobs), len(exam_jobs))),
                recognition_uncertain_rate=self.hide(exam_users, ratio(sum(any(x.get("type") == "recognition_uncertain" for x in j.annotations) for _, j in exams), len(exams))),
                practice_error_measure_ratio=self.hide(len({a.user_id for a in practice}), mean(self.self_error_ratio(a) for a in practice)),
                flags=";".join(flags)))
        return rows

    def grading(self):
        groups = defaultdict(list)
        for job in self.jobs:
            groups[(job.prompt_version, job.model)].append(job)
        rescored = defaultdict(list)
        by_answer = defaultdict(list)
        for job in self.jobs:
            if job.status == "completed" and job.score is not None:
                by_answer[job.answer_id].append(job)
        for jobs in by_answer.values():
            if len(jobs) > 1:
                jobs.sort(key=lambda j: j.created_at)
                rescored[(jobs[-1].prompt_version, jobs[-1].model)].append(abs(jobs[-1].score - jobs[0].score))
        rows = []
        for (prompt, model), jobs in sorted(groups.items()):
            finished = [j for j in jobs if j.status not in PENDING]
            queue = [(j.started_at - j.created_at).total_seconds() for j in jobs if j.started_at]
            work = [(j.updated_at - j.started_at).total_seconds() for j in finished if j.started_at]
            tokens = [(j.usage or {}).get("total_tokens") for j in finished]
            costs = [(j.usage or {}).get("cost") for j in finished]
            stars = [self.stars[j.id] for j in jobs if j.id in self.stars]
            users = len({j.attempt.user_id for j in jobs})
            rows.append(dict(prompt_version=prompt, model=model, users=users, jobs=len(jobs), finished=len(finished),
                             completed_rate=ratio(sum(j.status == "completed" for j in finished), len(finished)),
                             failed_rate=ratio(sum(j.status == "failed" for j in finished), len(finished)),
                             other_rate=ratio(sum(j.status not in ("completed", "failed") for j in finished), len(finished)),
                             failure_codes=";".join(f"{c} {n}" for c, n in Counter((j.failure or {}).get("code", "UNKNOWN") for j in finished if j.status == "failed").most_common(5)),
                             queue_p50_s=percentile(queue, .5), queue_p90_s=percentile(queue, .9),
                             processing_p50_s=percentile(work, .5), processing_p90_s=percentile(work, .9),
                             mean_total_tokens=mean(tokens), mean_cost=mean(costs),
                             rescored_answers=len(rescored[(prompt, model)]), mean_rescore_difference=mean(rescored[(prompt, model)]),
                             feedback_ratings=len(stars), mean_stars=self.hide(len({j.attempt.user_id for j in jobs if j.id in self.stars}), mean(stars))))
        return rows

    def rating(self):
        groups = defaultdict(list)
        for a in self.attempts:
            change = self.changes.get(a.id)
            if change is not None:
                groups[math.floor(change.difficulty)].append((a.user_id, change.grade - change.expected_score))
        rows = []
        for band, items in sorted(groups.items()):
            users = len({u for u, _ in items})
            residuals = [r for _, r in items]
            rows.append(dict(difficulty_band=f"{band}–{band + 1}", n=len(items), users=users,
                             mean_residual=self.hide(users, mean(residuals)),
                             mean_absolute_error=self.hide(users, mean(abs(r) for r in residuals))))
        return rows

    def minigames(self):
        rows = []
        groups = defaultdict(list)
        plays = RhythmPlay.objects.filter(created_at__gte=self.since, created_at__lt=self.until).exclude(user_id__in=self.excluded)
        for p in plays:
            task = p.result.get("task", {})
            difficulty = (task.get("difficulty") or {}).get("score") if isinstance(task.get("difficulty"), dict) else task.get("difficulty")
            groups[("rhythmPuzzle", str(difficulty), p.round_id)].append(dict(
                user=p.user_id, clear=p.result.get("outcome") == "correct", hints=max(0, len(p.result.get("results", [])) - 1),
                listens=p.result.get("replay_started", 0), accuracy=None, seen_before=(p.payload.get("prior_pattern_exposures") or 0) > 0))
        for p in MinigamePlay.objects.filter(created_at__gte=self.since, created_at__lt=self.until).exclude(user_id__in=self.excluded):
            if p.game == "memoryRun":
                groups[("memoryRun", p.payload.get("level", ""), p.payload.get("excerpt_id", ""))].append(dict(
                    user=p.user_id, clear=p.result.get("clear", False), hints=None, listens=p.payload.get("listen_starts"),
                    accuracy=p.result.get("accuracy"), seen_before=(p.payload.get("prior_pattern_exposures") or 0) > 0))
            else:
                stage = str(p.payload.get("stage", ""))
                groups[("echoDragon", stage, stage)].append(dict(
                    user=p.user_id, clear=p.result.get("clear", False), hints=None, listens=None,
                    accuracy=ratio(p.result.get("first_try", 0) * 100, max(1, p.result.get("solved", 0))), seen_before=None))
        for (game, level, item), items in sorted(groups.items()):
            users = len({i["user"] for i in items})
            first = [i["accuracy"] for i in items if i["seen_before"] is False]
            again = [i["accuracy"] for i in items if i["seen_before"] is True]
            rows.append(dict(game=game, level=level, item=item, plays=len(items), users=users,
                             clear_rate=self.hide(users, ratio(sum(i["clear"] for i in items), len(items))),
                             mean_hints=self.hide(users, mean(i["hints"] for i in items)),
                             mean_listens=self.hide(users, mean(i["listens"] for i in items)),
                             mean_accuracy=self.hide(users, mean(i["accuracy"] for i in items)),
                             accuracy_first_seen=self.hide(users, mean(first)), accuracy_seen_before=self.hide(users, mean(again))))
        return rows

    def behavior(self):
        groups = defaultdict(list)
        for a in self.attempts:
            if a.client_stats:
                groups[(a.mode, level_of(a.question_snapshot))].append(a)
        rows = []
        keys = ("pause_count", "skip_wait_count", "tutorial_open_count", "background_count", "writing_active_ms", "stroke_count", "stroke_removed_count")
        for (mode, level), items in sorted(groups.items()):
            users = len({a.user_id for a in items})
            durations = [(a.submitted_at - a.started_at).total_seconds() / a.question_snapshot["recommended_duration_seconds"]
                         for a in items if a.started_at and a.submitted_at and a.question_snapshot.get("recommended_duration_seconds")]
            row = dict(mode=mode, level=level, attempts=len(items), users=users,
                       median_duration_ratio=self.hide(users, median(durations)))
            for key in keys:
                row["median_" + key] = self.hide(users, median(a.client_stats.get(key) for a in items))
            rows.append(row)
        return rows

    def tables(self):
        return dict(funnel=self.funnel(), levels=self.levels(), questions=self.questions(), measures=self.measures(),
                    grading=self.grading(), rating=self.rating(), minigames=self.minigames(), behavior=self.behavior())

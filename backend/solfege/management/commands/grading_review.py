"""Weekly human check of AI grading (docs/TELEMETRY-DESIGN.md 4.5).

    python manage.py grading_review sample [--count 10] [--since 2026-11-24] [--seed 7] [--copy-images]
    python manage.py grading_review score .local/grading-review/*/review.csv

`sample` picks completed exam gradings from learners (team accounts excluded) and writes a
review.csv with the AI's result and blank human columns. A team member fills human_score
(0–100), human_error_measures (measure numbers separated by spaces) and mismatch_reason.
`score` compares the filled rows with the AI per prompt_version.
"""
import csv
import random
import shutil
from collections import defaultdict
from datetime import datetime, time, timedelta
from pathlib import Path
from django.conf import settings
from django.core.management.base import BaseCommand, CommandError
from django.db.models import F
from django.utils import timezone
from solfege.exam_observations import ERROR_TYPES
from solfege.learning_report import level_of, team_user_ids
from solfege.models import GradingJob

FIELDS = ["job_id", "prompt_version", "model", "title", "level", "ai_score", "ai_pitch_accuracy", "ai_rhythm_accuracy",
          "ai_error_measures", "answer_image", "reviewer", "human_score", "human_error_measures", "mismatch_reason"]
AGREE_WITHIN = 10


def error_measures(annotations):
    return sorted({a["measure"] for a in annotations if a.get("type") in ERROR_TYPES and isinstance(a.get("measure"), int)})


def parse_measures(text):
    try:
        return {int(x) for x in text.replace(",", " ").split()}
    except ValueError:
        raise CommandError(f"마디 번호를 읽지 못했습니다: {text!r}") from None


def compare(rows):
    """Per prompt_version agreement for rows a reviewer filled in."""
    groups = defaultdict(list)
    for row in rows:
        if str(row.get("human_score", "")).strip() == "":
            continue
        try:
            human = int(row["human_score"])
            ai = int(row["ai_score"])
        except ValueError:
            raise CommandError(f"점수를 읽지 못했습니다: job {row.get('job_id')}") from None
        if not 0 <= human <= 100:
            raise CommandError(f"human_score는 0–100이어야 합니다: job {row.get('job_id')}")
        ai_measures, human_measures = parse_measures(row["ai_error_measures"]), parse_measures(row["human_error_measures"])
        union = ai_measures | human_measures
        groups[row["prompt_version"]].append(dict(
            diff=abs(ai - human), signed=ai - human,
            jaccard=len(ai_measures & human_measures) / len(union) if union else 1.0,
            missed=len(human_measures - ai_measures), extra=len(ai_measures - human_measures)))
    result = []
    for prompt, items in sorted(groups.items()):
        n = len(items)
        result.append(dict(prompt_version=prompt, reviewed=n,
                           within_10_rate=round(sum(i["diff"] <= AGREE_WITHIN for i in items) / n, 3),
                           mean_abs_diff=round(sum(i["diff"] for i in items) / n, 2),
                           mean_ai_minus_human=round(sum(i["signed"] for i in items) / n, 2),
                           mean_measure_jaccard=round(sum(i["jaccard"] for i in items) / n, 3),
                           measures_missed_by_ai=sum(i["missed"] for i in items),
                           measures_ai_only=sum(i["extra"] for i in items)))
    return result


class Command(BaseCommand):
    help = "AI 채점 사람 검증용 표본을 뽑거나(sample), 채워 넣은 결과를 집계합니다(score)."

    def add_arguments(self, parser):
        sub = parser.add_subparsers(dest="action", required=True)
        sample = sub.add_parser("sample")
        sample.add_argument("--count", type=int, default=10)
        sample.add_argument("--since", help="이 날짜(YYYY-MM-DD) 이후 채점만. 기본은 7일 전")
        sample.add_argument("--seed", type=int, help="같은 표본을 다시 뽑을 때")
        sample.add_argument("--out", help="기본은 .local/grading-review/<시각>")
        sample.add_argument("--exclude-users", default="", help="쉼표로 구분한 팀 계정 아이디")
        sample.add_argument("--copy-images", action="store_true", help="답안 이미지를 결과 폴더로 복사")
        score = sub.add_parser("score")
        score.add_argument("files", nargs="+")

    def handle(self, *args, **options):
        if options["action"] == "score":
            rows = []
            for name in options["files"]:
                with open(name, newline="", encoding="utf-8-sig") as handle:
                    rows.extend(csv.DictReader(handle))
            summary = compare(rows)
            if not summary:
                self.stdout.write("채워진 human_score가 없습니다.")
            for row in summary:
                self.stdout.write("\t".join(f"{k}={v}" for k, v in row.items()))
            return
        self.sample(options)

    def sample(self, options):
        if options["since"]:
            try:
                since = timezone.make_aware(datetime.combine(datetime.strptime(options["since"], "%Y-%m-%d").date(), time.min))
            except ValueError:
                raise CommandError("--since는 YYYY-MM-DD 형식이어야 합니다.") from None
        else:
            since = timezone.now() - timedelta(days=7)
        # The job the learner sees: the attempt's current job, completed with a score.
        jobs = list(GradingJob.objects.filter(status="completed", score__isnull=False, updated_at__gte=since,
                                              attempt__mode="exam", attempt__current_job=F("id"))
                    .exclude(attempt__user_id__in=team_user_ids(options["exclude_users"].split(",")))
                    .select_related("attempt", "answer").order_by("id"))
        picked = random.Random(options["seed"]).sample(jobs, min(max(0, options["count"]), len(jobs)))
        out = Path(options["out"] or settings.BASE_DIR / ".local" / "grading-review" / timezone.localtime().strftime("%Y%m%d-%H%M%S"))
        out.mkdir(parents=True, exist_ok=True)
        rows = []
        for job in picked:
            image = job.answer.image.name
            if options["copy_images"]:
                target = out / "answers" / f"{job.id}{Path(image).suffix or '.png'}"
                target.parent.mkdir(exist_ok=True)
                with job.answer.image.open("rb") as source, open(target, "wb") as handle:
                    shutil.copyfileobj(source, handle)
                image = str(target.relative_to(out))
            snap = job.attempt.question_snapshot
            rows.append(dict(job_id=str(job.id), prompt_version=job.prompt_version, model=job.model, title=snap.get("title", ""),
                             level=level_of(snap), ai_score=job.score, ai_pitch_accuracy=job.pitch_accuracy,
                             ai_rhythm_accuracy=job.rhythm_accuracy, ai_error_measures=" ".join(map(str, error_measures(job.annotations))),
                             answer_image=image, reviewer="", human_score="", human_error_measures="", mismatch_reason=""))
        with open(out / "review.csv", "w", newline="", encoding="utf-8-sig") as handle:
            writer = csv.DictWriter(handle, fieldnames=FIELDS)
            writer.writeheader()
            writer.writerows(rows)
        self.stdout.write(f"후보 {len(jobs)}건 중 {len(rows)}건 → {out / 'review.csv'}")

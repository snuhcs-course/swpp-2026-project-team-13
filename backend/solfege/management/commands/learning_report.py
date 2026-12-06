"""Write the learning-quality tables of docs/TELEMETRY-DESIGN.md 4.4 as CSV files.

    python manage.py learning_report --since 2026-11-01 [--until 2026-12-01] [--out DIR]

Team accounts (staff, superusers and the usernames given by --exclude-users or the
LEARNING_REPORT_TEAM_USERS environment variable) are left out unless --include-team.
"""
import csv
from datetime import datetime, time
from pathlib import Path
from django.conf import settings
from django.core.management.base import BaseCommand, CommandError
from django.utils import timezone
from solfege.learning_report import Report


def day(value):
    try:
        return timezone.make_aware(datetime.combine(datetime.strptime(value, "%Y-%m-%d").date(), time.min))
    except ValueError:
        raise CommandError(f"날짜는 YYYY-MM-DD 형식이어야 합니다: {value}") from None


def write_csv(path, rows):
    with open(path, "w", newline="", encoding="utf-8-sig") as handle:
        if not rows:
            handle.write("")
            return
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


class Command(BaseCommand):
    help = "학습 기록을 집계해 funnel, levels, questions, measures, grading, rating, minigames, behavior CSV를 만듭니다."

    def add_arguments(self, parser):
        parser.add_argument("--since", required=True, help="시작일(포함), YYYY-MM-DD")
        parser.add_argument("--until", help="종료일(제외), YYYY-MM-DD. 기본은 지금")
        parser.add_argument("--out", help="CSV를 쓸 폴더. 기본은 .local/reports/<시각>")
        parser.add_argument("--exclude-users", default="", help="쉼표로 구분한 팀 계정 아이디")
        parser.add_argument("--include-team", action="store_true", help="팀 계정도 포함")
        parser.add_argument("--min-users", type=int, default=3, help="이보다 적은 학습자의 집계값은 비움")

    def handle(self, *args, **options):
        since = day(options["since"])
        until = day(options["until"]) if options["until"] else None
        if until is not None and until <= since:
            raise CommandError("--until은 --since보다 뒤여야 합니다.")
        out = Path(options["out"] or settings.BASE_DIR / ".local" / "reports" / timezone.localtime().strftime("%Y%m%d-%H%M%S"))
        out.mkdir(parents=True, exist_ok=True)
        report = Report(since, until, exclude=options["exclude_users"].split(","),
                        include_team=options["include_team"], min_users=max(1, options["min_users"]))
        for name, rows in report.tables().items():
            write_csv(out / f"{name}.csv", rows)
            self.stdout.write(f"{name}.csv\t{len(rows)}행")
        self.stdout.write(f"제외한 팀 계정 {len(report.excluded)}개, 응시 {len(report.attempts)}건 → {out}")

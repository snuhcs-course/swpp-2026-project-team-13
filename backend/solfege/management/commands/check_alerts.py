"""Health checks for the core grading path, run every 5 minutes by deploy/monitor.sh.

Prints one line per problem as "<key>\t<message>" and nothing when all is well. The key
stays the same while the problem lasts, so the monitor can deduplicate repeated alerts.
"""
from collections import Counter
from datetime import timedelta
from django.conf import settings
from django.core.management.base import BaseCommand
from django.utils import timezone
from solfege.models import GradingJob

PENDING = ("queued", "processing")


def find_problems(now=None, queue_max_age=300, window=1800, failure_rate=0.3, min_jobs=3):
    now = now or timezone.now()
    problems = []
    queued = GradingJob.objects.filter(status="queued")
    if not settings.AI_GRADING_ENABLED:
        problems.append(("ai_grading_paused", f"AI 채점 킬 스위치가 꺼져 있습니다. 보류 중인 채점 {queued.count()}건. 다시 켜면 이어서 채점합니다."))
    else:
        oldest = queued.order_by("created_at").values_list("created_at", flat=True).first()
        if oldest and (now - oldest).total_seconds() > queue_max_age:
            minutes = int((now - oldest).total_seconds() // 60)
            problems.append(("grading_backlog", f"채점 대기 {queued.count()}건, 가장 오래된 작업이 {minutes}분째 대기 중입니다. worker 상태를 확인하세요."))
    # A live worker fails expired leases within a second; one that stays means no worker is claiming.
    stuck = GradingJob.objects.filter(status="processing", lease_expires_at__lt=now - timedelta(seconds=60)).count()
    if stuck:
        problems.append(("grading_stuck", f"처리 시간이 지난 채점 작업 {stuck}건이 그대로 있습니다. worker가 멈췄을 수 있습니다."))
    finished = GradingJob.objects.filter(updated_at__gte=now - timedelta(seconds=window)).exclude(status__in=PENDING)
    total = finished.count()
    failed = list(finished.filter(status="failed").values_list("failure", flat=True))
    if total >= min_jobs and len(failed) / total >= failure_rate:
        codes = Counter((failure or {}).get("code", "UNKNOWN") for failure in failed).most_common(3)
        detail = ", ".join(f"{code} {count}" for code, count in codes)
        problems.append(("grading_failures", f"최근 {window // 60}분 채점 실패 {len(failed)}/{total}건({detail}). AI 장애가 계속되면 AI_GRADING_ENABLED=false로 끄세요."))
    return problems


class Command(BaseCommand):
    help = "Report problems on the AI grading path, one '<key>\\t<message>' line each."

    def add_arguments(self, parser):
        parser.add_argument("--queue-max-age", type=int, default=300, help="seconds the oldest queued job may wait")
        parser.add_argument("--window", type=int, default=1800, help="seconds of finished jobs for the failure rate")
        parser.add_argument("--failure-rate", type=float, default=0.3)
        parser.add_argument("--min-jobs", type=int, default=3, help="finished jobs needed before the failure rate counts")

    def handle(self, *args, **options):
        for key, message in find_problems(queue_max_age=options["queue_max_age"], window=options["window"],
                                          failure_rate=options["failure_rate"], min_jobs=options["min_jobs"]):
            self.stdout.write(f"{key}\t{message}")

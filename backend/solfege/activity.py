"""The same account-owned completion facts drive monthly history and weekly profile."""
import calendar
import re
from datetime import datetime, time, timedelta
from zoneinfo import ZoneInfo
from django.db.models import Min, Q
from django.utils import timezone
from rest_framework.decorators import api_view
from rest_framework.response import Response
from .errors import ContractError
from .models import Attempt, ExamRatingChange, ExamRatingState
from .presentation import timestamp

ZONE = ZoneInfo("Asia/Seoul")


def period(year, month):
    start = datetime(year, month, 1, tzinfo=ZONE)
    end = start + timedelta(days=calendar.monthrange(year, month)[1])
    return start, end


@api_view(["GET"])
def activity(request):
    now = timezone.now().astimezone(ZONE)
    key = request.query_params.get("month", now.strftime("%Y-%m"))
    if not re.fullmatch(r"20[0-9]{2}-(0[1-9]|1[0-2])", key):
        raise ContractError("VALIDATION_ERROR", "조회할 월을 YYYY-MM 형식으로 보내 주세요.")
    try:
        page = int(request.query_params.get("page", "1"))
        if page < 1 or str(page) != request.query_params.get("page", "1"):
            raise ValueError
    except ValueError:
        raise ContractError("INVALID_PAGE", "페이지 범위를 확인해 주세요.") from None
    start, end = period(*map(int, key.split("-")))
    week_start = datetime.combine(now.date()-timedelta(days=now.weekday()), time(), ZONE)
    week_end = week_start+timedelta(days=7)
    rows = Attempt.objects.filter(user=request.user,status="submitted").filter(
        Q(mode="practice") | Q(mode="exam",exam_result_viewed_at__isnull=False)
    ).annotate(
        first_practice_completed=Min("self_assessments__completed_at", filter=Q(self_assessments__completed=True)),
    ).filter(Q(created_at__gte=start, created_at__lt=end) |
             Q(current_job__updated_at__gte=start, current_job__updated_at__lt=end) |
             Q(first_practice_completed__gte=start, first_practice_completed__lt=end) |
             Q(current_job__updated_at__gte=week_start, current_job__updated_at__lt=week_end) |
             Q(first_practice_completed__gte=week_start, first_practice_completed__lt=week_end)
    ).select_related("current_job")
    changes = {c.attempt_id:c for c in ExamRatingChange.objects.filter(attempt__user=request.user)}
    monthly = {"exam_count":0,"practice_count":0,"active_days":0}
    weekly = {"exam_count":0,"practice_count":0,"active_days":0}
    month_days, week_days, records = set(), set(), []
    for attempt in rows:
        grade = attempt.current_job
        complete = None
        if attempt.status == "submitted":
            complete = (grade.updated_at if attempt.mode == "exam" and grade and grade.status == "completed" else
                        attempt.first_practice_completed if attempt.mode == "practice" else None)
        if complete:
            local = complete.astimezone(ZONE)
            field = "exam_count" if attempt.mode == "exam" else "practice_count"
            if start <= local < end:
                monthly[field] += 1; month_days.add(local.date())
            if week_start <= local < week_end:
                weekly[field] += 1; week_days.add(local.date())
        date = complete or attempt.submitted_at or attempt.created_at
        if not start <= date.astimezone(ZONE) < end:
            continue
        change = changes.get(attempt.id)
        records.append({"id":str(attempt.id),"mode":attempt.mode,"title":attempt.question_snapshot["title"],
            "question_id":attempt.question_snapshot["id"],"status":attempt.status,"completed":complete is not None,
            "activity_at":timestamp(date),"score":grade.score if grade and grade.status == "completed" else None,
            "grading_status":grade.status if grade else None,"rating_delta":change.delta if change else None,
            "practice_level":attempt.question_snapshot.get("practice_level"),
            "difficulty_score":attempt.question_snapshot.get("difficulty_score")})
    monthly["active_days"] = len(month_days); weekly["active_days"] = len(week_days)
    records.sort(key=lambda r:(r["activity_at"],r["id"]),reverse=True)
    size = 50
    if page > max(1, (len(records)+size-1)//size):
        raise ContractError("INVALID_PAGE", "없는 페이지입니다.")
    rating = ExamRatingState.objects.filter(user=request.user).first()
    latest = ExamRatingChange.objects.filter(attempt__user=request.user).order_by("-created_at").first()
    return Response({"month":key,"timezone":"Asia/Seoul","week_start":str(week_start.date()),
        "week_end":str((week_end-timedelta(days=1)).date()),"weekly":weekly,"monthly":monthly,
        "rating":rating.rating if rating else None,"latest_rating_delta":latest.delta if latest else None,
        "count":len(records),"has_next":page*size<len(records),"page":page,
        "records":records[(page-1)*size:page*size],"server_time":timestamp(timezone.now())})

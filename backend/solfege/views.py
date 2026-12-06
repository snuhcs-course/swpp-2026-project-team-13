import copy
import hashlib
import io
import uuid
from datetime import timedelta
from pathlib import Path
from django.conf import settings
from django.core.files.base import ContentFile
from django.core.files.storage import default_storage
from django.db import transaction
from django.db.models import Max
from django.http import FileResponse
from django.shortcuts import get_object_or_404
from django.utils import timezone
from PIL import Image, UnidentifiedImageError
from rest_framework.decorators import api_view, parser_classes, permission_classes, renderer_classes
from rest_framework.exceptions import NotAuthenticated
from rest_framework.parsers import JSONParser, MultiPartParser
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.renderers import JSONRenderer
from .accounts import delete_account, profile_body
from .renderers import MXLRenderer, PNGRenderer
from .engraving import reference_asset
from .playback import make_playback_plan
from .practice_bank import timed_practice_question as timed_question
from .errors import ContractError
from .idempotency import run_idempotent, uuid_value
from .models import Answer, Attempt, GradingJob, Question, QuestionVersion, SelfAssessmentRevision, UserProfile
from .presentation import absolute, answer_json, attempt_json, grading_json, question_json, self_assessment_json
from .features import FeatureError
from .features.registration import ensure_question_analysis
from .self_assessment import normalize_errors
from .client_stats import normalize_client_stats
from .account_consents import telemetry_allowed
from .catalogs import shipped_questions, practice_difficulty
from .recommendation import current_versions, recommended_version


def fields(data, required, optional=()):
    if not isinstance(data, dict) or set(data) - set(required) - set(optional) or not set(required) <= set(data):
        raise ContractError("VALIDATION_ERROR", "필수 필드와 지원하는 필드를 확인해 주세요.")

def owned(request, attempt_id, lock=False):
    query = Attempt.objects.select_for_update() if lock else Attempt.objects.all()
    return get_object_or_404(query, id=attempt_id, user=request.user)

def result_location(request, attempt):
    return absolute(request, f"/api/v1/attempts/{attempt.id}/result/")

def require_ai_grading():
    """AI_GRADING_ENABLED is the kill switch. 409, not 5xx, so the app shows it at once instead of retrying."""
    if not settings.AI_GRADING_ENABLED:
        raise ContractError("EXAM_PAUSED", "지금은 AI 채점을 잠시 멈췄어요. Practice는 계속할 수 있어요.", 409)

def new_job(attempt, answer):
    if attempt.mode != "exam":
        raise ContractError("AI_GRADING_NOT_AVAILABLE", "Practice는 자기채점으로 진행합니다.", 409)
    from .ai_consent import snapshot
    consent = snapshot(attempt.user)
    job = GradingJob.objects.create(attempt=attempt, answer=answer, consent_snapshot=consent, grading_version=attempt.grading_version, model=settings.OPENROUTER_MODEL, reasoning_effort=settings.OPENROUTER_REASONING_EFFORT, prompt_version=settings.AI_PROMPT_VERSION, timeout_seconds=settings.AI_TIMEOUT_SECONDS, max_output_tokens=settings.AI_MAX_OUTPUT_TOKENS, prompt_text=(settings.BASE_DIR / "solfege" / "grading-prompt-v5.txt").read_text(encoding="utf-8") + "\n" + (settings.BASE_DIR / "solfege" / "notation-rules-v2.txt").read_text(encoding="utf-8"))
    attempt.current_job = job
    if job.grading_version in ("ai-melodic-v3", "ai-melodic-v4"):
        job.prompt_text += "\n위치 규칙(v3): note_index/end_note_index는 반드시 정답 MusicXML의 해당 마디 안 note 요소 순서입니다(쉼표 포함, 1부터, 타이로 연결된 기보 음도 각각 셈). 학생 필기의 순서가 아닙니다. 대응 불명확·추가 음은 null로 두세요. 임의 좌표·순서를 만들지 마세요."
    from .coaching import freeze_for_job
    job.coaching = freeze_for_job(attempt, answer)
    job.prompt_text += '\n' + job.coaching['prompt_text']
    job.save(update_fields=["coaching", "prompt_text"])
    if attempt.exam_result_viewed_at is not None:
        # Acknowledgement belongs to the exact current result, never a later job.
        Attempt.objects.filter(pk=attempt.pk).update(exam_result_viewed_at=None)
        attempt.exam_result_viewed_at = None
    return job

@api_view(["GET", "DELETE"])
def me(request):
    if request.method == "DELETE":
        if request.user.is_staff or request.user.is_superuser:
            raise ContractError("ACCOUNT_DELETION_NOT_ALLOWED", "관리자 계정은 앱에서 삭제할 수 없습니다.", 403)
        if not delete_account(request.user, request.request_id):
            raise NotAuthenticated()
        return Response(status=204)
    profile, _ = UserProfile.objects.get_or_create(user=request.user)
    return Response(profile_body(request.user, profile))

@api_view(["GET"])
def questions(request):
    try:
        page = int(request.query_params.get("page", "1"))
        size = int(request.query_params.get("page_size", "20"))
        if str(page) != request.query_params.get("page", "1") or page < 1 or not 1 <= size <= 200:
            raise ValueError
    except ValueError:
        raise ContractError("INVALID_PAGE", "페이지 범위를 확인해 주세요.") from None
    collection = request.query_params.get("collection", "practice")
    if collection not in ("practice", "classical"):
        raise ContractError("VALIDATION_ERROR", "문제 분류를 확인해 주세요.")
    items = current_versions(collection).order_by("question__order", "question_id")
    count = items.count()
    if page > max(1, (count + size - 1) // size):
        raise ContractError("INVALID_PAGE", "없는 페이지입니다.")
    # Select exactly the advertised current version, even when old versions remain for existing attempts.
    result = []
    versions = list(items[(page - 1) * size:page * size])
    # Completion belongs to the learner, not the device or the catalog version.
    # A later review edit does not turn a previously solved question into a new one.
    completed = set(SelfAssessmentRevision.objects.filter(
        attempt__user=request.user, attempt__mode="practice", attempt__status="submitted",
        attempt__question_version__question_id__in=[v.question_id for v in versions], completed=True,
    ).values_list("attempt__question_version__question_id", flat=True))
    for version in versions:
        metadata = timed_question(version.metadata)
        summary = {k: metadata[k] for k in ("id", "version", "title", "source", "key_signature", "time_signature", "measure_count", "recommended_duration_seconds", "tempo")}
        summary.update({k: metadata[k] for k in ("collection", "composer", "practice_level", "difficulty_score", "difficulty_version") if k in metadata})
        difficulty = practice_difficulty(metadata)
        if difficulty is not None:
            summary["difficulty"] = difficulty
        summary["practice_completed"] = version.question_id in completed
        result.append(summary)
    def url(p):
        return absolute(request, f"/api/v1/questions/?page={p}&page_size={size}&collection={collection}")
    return Response({"count": count, "next": url(page + 1) if page * size < count else None, "previous": url(page - 1) if page > 1 else None, "results": result})

@api_view(["GET"])
def recommended_question(request):
    version = recommended_version(request.user)
    if version is None:
        raise ContractError("RECOMMENDATION_UNAVAILABLE", "추천할 문제가 없습니다.", 404)
    return Response(question_json(request, timed_question(version.metadata)))

@api_view(["GET"])
def question_detail(request, question_id):
    question = get_object_or_404(Question, id=question_id, published=True)
    version = get_object_or_404(QuestionVersion, question=question, version=question.current_version)
    return Response(question_json(request, timed_question(version.metadata)))


@api_view(["GET"])
def exam_recommendations(request):
    from .exam_rating import offer_for
    return Response(offer_for(request.user))

@api_view(["GET"])
def level_test_state(request):
    from .level_test import current
    return Response(current(request.user))

def _no_body(request):
    if request.body:
        raise ContractError("VALIDATION_ERROR", "이 요청은 본문을 보내지 않습니다.")

@api_view(["POST"])
@parser_classes([JSONParser])
def level_test_next(request):
    from .level_test import next_question
    _no_body(request)
    return Response(next_question(request.user))

@api_view(["POST"])
@parser_classes([JSONParser])
def level_test_finish(request):
    from .level_test import finish
    _no_body(request)
    return Response(finish(request.user))

@api_view(["POST"])
@parser_classes([JSONParser])
def level_test_skip(request):
    from .level_test import skip
    _no_body(request)
    return Response(skip(request.user))

@api_view(["POST"])
@parser_classes([JSONParser])
def create_attempt(request):
    fields(request.data, {"question_id", "question_version"}, {"mode", "level_test_stage"})
    mode = request.data.get("mode", "exam")
    if not isinstance(mode, str) or mode not in ("practice", "exam"):
        raise ContractError("VALIDATION_ERROR", "mode는 practice 또는 exam이어야 합니다.")
    level_test_stage = request.data.get("level_test_stage")
    if level_test_stage is not None and (type(level_test_stage) is not int or not 1 <= level_test_stage <= 3 or mode != "exam"):
        raise ContractError("VALIDATION_ERROR", "level_test_stage는 Exam의 1–3 단계여야 합니다.")
    question_id = uuid_value(request.data["question_id"], "question_id")
    version_number = request.data["question_version"]
    if type(version_number) is not int or version_number < 1:
        raise ContractError("VALIDATION_ERROR", "question_version은 양의 정수여야 합니다.")
    def operation():
        if mode == "exam":
            require_ai_grading()
        question = get_object_or_404(Question.objects.select_for_update(), id=question_id, published=True)
        if question.current_version != version_number:
            raise ContractError("QUESTION_VERSION_MISMATCH", "문제 버전이 변경되었습니다.", 409)
        version = get_object_or_404(QuestionVersion, question=question, version=version_number)
        snapshot = timed_question(version.metadata)
        rating_snapshot = None
        if mode == "exam" and level_test_stage is not None:
            from .level_test import reserve
            rating_snapshot = reserve(request.user, version, snapshot, level_test_stage)
        elif mode == "exam":
            from .exam_rating import reserve_exam
            rating_snapshot = reserve_exam(request.user, version, snapshot)
        elif snapshot.get("collection") != "classical":
            from .question_pools import membership
            if membership(question_id) != "practice":
                raise ContractError("QUESTION_NOT_IN_PRACTICE_POOL", "Practice 전용 문제를 선택해 주세요.", 409)
        plan = make_playback_plan(snapshot)
        try:
            analysis = ensure_question_analysis(version)
        except (FeatureError, OSError):
            raise ContractError("QUESTION_ANALYSIS_UNAVAILABLE", "문제 분석 데이터를 준비하지 못했습니다. 다시 시도해 주세요.", 503) from None
        attempt = Attempt.objects.create(user=request.user, question_version=version, question_snapshot=snapshot, playback_plan=plan,
                                         mode=mode, feature_analysis=analysis,
                                         grading_mode="self" if mode == "practice" else "automatic",
                                         grading_version="self-measure-v1" if mode == "practice" else "ai-melodic-v4",
                                         exam_rating_snapshot=rating_snapshot)
        if level_test_stage is not None:
            from .level_test import record_stage
            record_stage(attempt)
        return attempt_json(request, attempt), 201, absolute(request, f"/api/v1/attempts/{attempt.id}/")
    return run_idempotent(request, dict(request.data), operation)

@api_view(["GET", "DELETE"])
def attempt_detail(request, attempt_id):
    if request.method == 'DELETE':
        from .attempt_lifecycle import discard_practice
        return discard_practice(request, attempt_id)
    return Response(attempt_json(request, owned(request, attempt_id)))

@api_view(["POST"])
@parser_classes([JSONParser])
def start_attempt(request, attempt_id):
    if request.body:
        raise ContractError("VALIDATION_ERROR", "시작 요청은 본문을 보내지 않습니다.")
    with transaction.atomic():
        attempt = owned(request, attempt_id, lock=True)
        if attempt.status == "submitted":
            raise ContractError("ATTEMPT_ALREADY_SUBMITTED", "이미 제출한 응시입니다.", 409)
        if attempt.status == "ready":
            # An exam already in progress may finish; its answer waits in the queue.
            if attempt.mode == "exam":
                require_ai_grading()
            attempt.started_at = timezone.now()
            attempt.recommended_end_at = attempt.started_at + timedelta(seconds=attempt.question_snapshot["recommended_duration_seconds"])
            attempt.status = "in_progress"
            attempt.save(update_fields=["status", "started_at", "recommended_end_at"])
        return Response(attempt_json(request, attempt))

@api_view(["POST"])
@parser_classes([MultiPartParser])
def upload_answer(request, attempt_id):
    owned(request, attempt_id)
    fields(request.data, {"image", "client_answer_id", "answer_format_version", "sheet_layout_id"})
    if any(len(values) != 1 for _, values in request.data.lists()):
        raise ContractError("VALIDATION_ERROR", "중복 multipart 필드입니다.")
    image = request.FILES.get("image")
    if image is None or image.size > 10 * 1024 * 1024:
        raise ContractError("IMAGE_TOO_LARGE", "PNG는 10 MiB 이하여야 합니다.", 413)
    if image.content_type != "image/png" or request.data["answer_format_version"] != "1":
        raise ContractError("INVALID_IMAGE_FORMAT", "PNG와 answer_format_version=1이 필요합니다.", 422)
    client_id = uuid_value(request.data["client_answer_id"], "client_answer_id")
    layout_id = request.data["sheet_layout_id"]
    image_bytes = image.read()
    digest = hashlib.sha256(image_bytes).hexdigest()
    if len(image_bytes) < 33 or image_bytes[:8] != b"\x89PNG\r\n\x1a\n" or image_bytes[24] != 8:
        raise ContractError("INVALID_IMAGE_FORMAT", "8비트 PNG 파일이 필요합니다.", 422)
    try:
        with Image.open(io.BytesIO(image_bytes)) as decoded:
            if decoded.format != "PNG" or decoded.size != (2660, 1692):
                raise ContractError("IMAGE_DIMENSIONS_MISMATCH", "답안은 2660 × 1692 PNG여야 합니다.", 422)
            decoded.load()
            if decoded.mode not in ("RGB", "RGBA") or getattr(decoded, "n_frames", 1) != 1 or (decoded.mode == "RGBA" and decoded.getchannel("A").getextrema() != (255, 255)):
                raise ContractError("INVALID_IMAGE_FORMAT", "불투명한 8비트 RGB/RGBA PNG가 필요합니다.", 422)
    except (UnidentifiedImageError, OSError, ValueError):
        raise ContractError("INVALID_IMAGE_FORMAT", "PNG 파일을 읽지 못했습니다.", 422) from None
    saved_name = None
    def operation():
        nonlocal saved_name
        attempt = owned(request, attempt_id, lock=True)
        if layout_id != attempt.question_snapshot["sheet_layout"]["id"]:
            raise ContractError("SHEET_LAYOUT_MISMATCH", "응시의 오선 템플릿과 다릅니다.", 422)
        old = attempt.answers.filter(client_answer_id=client_id).first()
        if old:
            if old.sha256 != digest or old.sheet_layout_id != layout_id:
                raise ContractError("ANSWER_ID_REUSED", "이 답안 ID는 다른 이미지에 사용되었습니다.", 409)
            return answer_json(request, old), 201, absolute(request, f"/api/v1/attempts/{attempt.id}/answers/{old.id}/image/")
        if attempt.status != "in_progress":
            raise ContractError("ATTEMPT_ALREADY_SUBMITTED" if attempt.status == "submitted" else "ATTEMPT_NOT_STARTED", "시작한 응시에만 업로드할 수 있습니다.", 409)
        answer_id = uuid.uuid4()
        saved_name = default_storage.save(f"answers/{request.user.pk}/{attempt.id}/{answer_id}.png", ContentFile(image_bytes))
        revision = (attempt.answers.aggregate(value=Max("revision"))["value"] or 0) + 1
        answer = Answer.objects.create(id=answer_id, attempt=attempt, client_answer_id=client_id, revision=revision, image=saved_name, sheet_layout_id=layout_id, sha256=digest, size_bytes=len(image_bytes))
        return answer_json(request, answer), 201, absolute(request, f"/api/v1/attempts/{attempt.id}/answers/{answer.id}/image/")
    try:
        return run_idempotent(request, {"client_answer_id": str(client_id), "answer_format_version": 1, "sheet_layout_id": layout_id, "sha256": digest}, operation)
    except Exception:
        if saved_name and not Answer.objects.filter(image=saved_name).exists():
            default_storage.delete(saved_name)
        raise

@api_view(["GET"])
@renderer_classes([JSONRenderer, PNGRenderer])
def answer_image(request, attempt_id, answer_id):
    attempt = owned(request, attempt_id)
    answer = get_object_or_404(Answer, id=answer_id, attempt=attempt)
    return FileResponse(answer.image.open("rb"), content_type="image/png")

@api_view(["POST"])
@parser_classes([JSONParser])
def submit_attempt(request, attempt_id):
    owned(request, attempt_id)
    fields(request.data, {"answer_id"}, {"client_stats"})
    answer_id = uuid_value(request.data["answer_id"], "answer_id")
    client_stats = None
    if "client_stats" in request.data:
        try:
            client_stats = normalize_client_stats(request.data["client_stats"])
        except ValueError:
            raise ContractError("VALIDATION_ERROR", "client_stats의 항목과 값 범위를 확인해 주세요.") from None
    def operation():
        attempt = owned(request, attempt_id, lock=True)
        answer = get_object_or_404(Answer, id=answer_id, attempt=attempt)
        if attempt.status == "submitted":
            if attempt.submitted_answer_id != answer.id:
                raise ContractError("ATTEMPT_ALREADY_SUBMITTED", "다른 답안으로 이미 제출했습니다.", 409)
            if attempt.mode == "practice":
                assessment = attempt.self_assessments.order_by("-revision").first()
                if assessment is None:
                    raise ContractError("SELF_ASSESSMENT_UNAVAILABLE", "자기채점 기록을 불러오지 못했습니다.", 503)
                return self_assessment_json(assessment, attempt), 200, result_location(request, attempt)
            return grading_json(attempt.current_job), 202, result_location(request, attempt)
        if attempt.status != "in_progress":
            raise ContractError("ATTEMPT_NOT_STARTED", "아직 시작하지 않은 응시입니다.", 409)
        attempt.status, attempt.submitted_at, attempt.submitted_answer = "submitted", timezone.now(), answer
        # Kept from the first accepted submission only; the fingerprint below leaves it out, so a
        # retried submit with slightly different counts replays instead of conflicting.
        # Analytics data: stored only while the account accepts analytics; never blocks the submission.
        if client_stats is not None and telemetry_allowed(request.user):
            attempt.client_stats = client_stats
        if attempt.mode == "practice":
            assessment = SelfAssessmentRevision.objects.create(attempt=attempt, revision=0)
            attempt.save(update_fields=["status", "submitted_at", "submitted_answer", "client_stats"])
            return self_assessment_json(assessment, attempt), 200, result_location(request, attempt)
        job = new_job(attempt, answer)
        attempt.save(update_fields=["status", "submitted_at", "submitted_answer", "current_job", "client_stats"])
        return grading_json(job), 202, result_location(request, attempt)
    return run_idempotent(request, {"answer_id": str(answer_id)}, operation)

@api_view(["GET"])
def result(request, attempt_id):
    attempt = owned(request, attempt_id)
    if attempt.mode == "practice":
        assessment = attempt.self_assessments.order_by("-revision").first()
        if attempt.status != "submitted" or assessment is None:
            raise ContractError("NOT_SUBMITTED", "아직 제출하지 않았습니다.", 409)
        return Response(self_assessment_json(assessment, attempt))
    if not attempt.current_job_id:
        raise ContractError("NOT_SUBMITTED", "아직 제출하지 않았습니다.", 409)
    return Response(grading_json(attempt.current_job))

@api_view(["PUT"])
@parser_classes([JSONParser])
def save_feedback_rating(request, attempt_id):
    from .feedback_ratings import feedback_id, feedback_snapshot, state
    from .models import AIFeedbackRating
    with transaction.atomic():
        attempt = owned(request, attempt_id, lock=True)
        if not settings.AI_FEEDBACK_RATINGS_ENABLED:
            raise ContractError("FEEDBACK_RATINGS_DISABLED", "지금은 피드백 평가를 받고 있지 않아요.", 409)
        fields(request.data, {"job_id", "feedback_id", "stars"}, {"reason"})
        job = get_object_or_404(GradingJob, id=uuid_value(request.data["job_id"], "job_id"), attempt=attempt)
        if attempt.mode != "exam" or job.status != "completed":
            raise ContractError("FEEDBACK_NOT_READY", "채점이 완료된 뒤 평가해 주세요.", 409)
        if request.data["feedback_id"] != feedback_id(job):
            raise ContractError("FEEDBACK_CHANGED", "피드백을 새로 불러온 뒤 평가해 주세요.", 409)
        stars, reason = request.data["stars"], request.data.get("reason", "")
        if type(stars) is not int or not 1 <= stars <= 5 or not isinstance(reason, str) or len(reason) > 500:
            raise ContractError("VALIDATION_ERROR", "별점은 1~5점, 사유는 500자 이내로 입력해 주세요.")
        AIFeedbackRating.objects.update_or_create(job=job, defaults={"stars": stars, "reason": reason.strip(),
            "feedback_id": feedback_id(job), "feedback_snapshot": feedback_snapshot(job)})
        return Response(state(job))


@api_view(["PUT"])
@parser_classes([JSONParser])
def save_self_assessment(request, attempt_id):
    attempt = owned(request, attempt_id)
    fields(request.data, {"expected_revision", "errors", "completed"})
    revision, completed = request.data["expected_revision"], request.data["completed"]
    if type(revision) is not int or revision < 0 or type(completed) is not bool:
        raise ContractError("VALIDATION_ERROR", "자기채점 버전과 완료 여부를 확인해 주세요.")
    try:
        errors = normalize_errors(request.data["errors"], attempt.question_snapshot["measure_count"])
    except ValueError:
        raise ContractError("VALIDATION_ERROR", "마디 번호와 음정·리듬·기타 항목을 확인해 주세요.") from None
    def operation():
        attempt = owned(request, attempt_id, lock=True)
        if attempt.mode != "practice":
            raise ContractError("SELF_ASSESSMENT_NOT_AVAILABLE", "Exam은 AI 채점으로 진행합니다.", 409)
        current = attempt.self_assessments.order_by("-revision").first()
        if attempt.status != "submitted" or current is None:
            raise ContractError("NOT_SUBMITTED", "답안을 먼저 제출해 주세요.", 409)
        if current.revision != revision:
            raise ContractError("SELF_ASSESSMENT_REVISION_CONFLICT", "채점 기록이 변경됐습니다. 최신 기록을 확인해 주세요.", 409)
        saved = SelfAssessmentRevision.objects.create(attempt=attempt, revision=revision + 1, errors=errors,
                                                      completed=completed, completed_at=timezone.now() if completed else None)
        return self_assessment_json(saved, attempt), 200, result_location(request, attempt)
    return run_idempotent(request, {"expected_revision": revision, "errors": errors, "completed": completed}, operation)

@api_view(["POST"])
@parser_classes([JSONParser])
def retry_grading(request, attempt_id):
    owned(request, attempt_id)
    if request.body:
        raise ContractError("VALIDATION_ERROR", "재시도 요청은 본문을 보내지 않습니다.")
    def operation():
        attempt = owned(request, attempt_id, lock=True)
        if attempt.mode != "exam":
            raise ContractError("AI_GRADING_NOT_AVAILABLE", "Practice는 자기채점으로 진행합니다.", 409)
        previous = attempt.current_job
        if previous is None:
            raise ContractError("NOT_SUBMITTED", "아직 제출하지 않았습니다.", 409)
        if previous.status in ("queued", "processing"):
            raise ContractError("GRADING_IN_PROGRESS", "채점이 진행 중입니다.", 409)
        if previous.status != "failed" or not (previous.failure or {}).get("retryable"):
            raise ContractError("GRADING_NOT_RETRYABLE", "재시도할 수 없는 결과입니다.", 409)
        require_ai_grading()
        if attempt.jobs.count() >= settings.AI_MAX_JOBS_PER_ATTEMPT:
            raise ContractError("GRADING_NOT_RETRYABLE", "이 답안의 채점 재시도 한도에 도달했습니다.", 409)
        job = new_job(attempt, attempt.submitted_answer)
        attempt.save(update_fields=["current_job"])
        return grading_json(job), 202, result_location(request, attempt)
    return run_idempotent(request, {}, operation)

@api_view(["GET"])
@renderer_classes([JSONRenderer, MXLRenderer])
def score_asset(request, question_id, version, kind):
    if kind not in ("main", "scale"):
        raise ContractError("RESOURCE_NOT_FOUND", "악보를 찾을 수 없습니다.", 404)
    item = get_object_or_404(QuestionVersion, question_id=question_id, version=version)
    visible = item.question.published and item.question.current_version == version
    if not visible and not Attempt.objects.filter(user=request.user, question_version=item).exists():
        raise ContractError("RESOURCE_NOT_FOUND", "악보를 찾을 수 없습니다.", 404)
    path = settings.CONTENT_ROOT / getattr(item, f"{kind}_path")
    return FileResponse(path.open("rb"), content_type="application/vnd.recordare.musicxml")

@api_view(["GET"])
@permission_classes([AllowAny])
@renderer_classes([JSONRenderer, PNGRenderer])
def sheet_asset(request, layout_id):
    # Names come from a fixed manifest, never from a filesystem path supplied by the client.
    import json
    manifest = shipped_questions()
    allowed = {item["metadata"]["sheet_layout"]["id"] for item in manifest}
    if layout_id not in allowed:
        raise ContractError("RESOURCE_NOT_FOUND", "오선 템플릿을 찾을 수 없습니다.", 404)
    return FileResponse((settings.CONTENT_ROOT / "sheets" / f"{layout_id}.png").open("rb"), content_type="image/png")

@api_view(["GET"])
@renderer_classes([JSONRenderer, PNGRenderer])
def score_display(request, question_id, version):
    item = get_object_or_404(QuestionVersion, question_id=question_id, version=version)
    visible = item.question.published and item.question.current_version == version
    if not visible and not Attempt.objects.filter(user=request.user, question_version=item).exists():
        raise ContractError("RESOURCE_NOT_FOUND", "악보를 찾을 수 없습니다.", 404)
    asset = reference_asset(item.metadata)
    if asset is None:
        raise ContractError("RESOURCE_NOT_FOUND", "정답 이미지가 준비되지 않았습니다.", 404)
    response = FileResponse((settings.CONTENT_ROOT / "engraving" / (asset["resource"] + ".png")).open("rb"), content_type="image/png")
    response["ETag"] = '"' + asset["sha256"] + '"'
    response["Cache-Control"] = "private, max-age=86400"
    return response

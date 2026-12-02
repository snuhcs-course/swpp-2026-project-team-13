"""Explicit Practice discard and account-owned Exam result acknowledgement."""
from django.db import transaction
from django.utils import timezone
from rest_framework.decorators import api_view, parser_classes
from rest_framework.parsers import JSONParser
from rest_framework.response import Response
from .accounts import delete_stored_images
from .errors import ContractError
from .idempotency import uuid_value
from .models import Answer, Attempt, GradingJob, SelfAssessmentRevision, IdempotencyRecord
from .presentation import timestamp


def discard_practice(request, attempt_id):
    if request.body:
        raise ContractError('VALIDATION_ERROR', '나가기 요청에는 본문을 보내지 않습니다.')
    with transaction.atomic():
        attempt = Attempt.objects.select_for_update().filter(pk=attempt_id, user=request.user).first()
        # Repeated deletion is harmless and does not reveal another user's IDs.
        if attempt is None:
            return Response(status=204)
        if attempt.mode != 'practice':
            raise ContractError('EXAM_CANNOT_BE_DISCARDED', 'Exam은 같은 시험으로 이어서 진행해 주세요.', 409)
        if attempt.self_assessments.filter(completed=True).exists():
            raise ContractError('PRACTICE_ALREADY_COMPLETED', '완료된 연습 기록은 이 방법으로 삭제할 수 없어요.', 409)
        images = list(attempt.answers.values_list('image', flat=True))
        attempt.current_job = None
        attempt.submitted_answer = None
        attempt.save(update_fields=['current_job', 'submitted_answer'])
        GradingJob.objects.filter(attempt=attempt).delete()
        SelfAssessmentRevision.objects.filter(attempt=attempt).delete()
        Answer.objects.filter(attempt=attempt).delete()
        # A late upload/assessment retry must not receive a cached success for
        # an answer that was discarded. Keep only the create receipt so its old
        # key can never create the cancelled attempt again.
        IdempotencyRecord.objects.filter(user=request.user,path__startswith=f'/api/v1/attempts/{attempt.id}/').delete()
        attempt.delete()
        transaction.on_commit(lambda: delete_stored_images(images, request.request_id))
    return Response(status=204)


@api_view(['POST'])
@parser_classes([JSONParser])
def view_result(request, attempt_id):
    if not isinstance(request.data, dict) or set(request.data) != {'job_id'}:
        raise ContractError('VALIDATION_ERROR', '확인한 채점 결과의 job_id를 보내 주세요.')
    job_id = uuid_value(request.data['job_id'], 'job_id')
    from .views import owned
    with transaction.atomic():
        attempt = owned(request, attempt_id, lock=True)
        job = attempt.current_job
        if attempt.mode != 'exam' or attempt.status != 'submitted' or job is None or job.status != 'completed':
            raise ContractError('EXAM_RESULT_NOT_READY', '완료된 시험 결과를 먼저 불러와 주세요.', 409)
        if job.id != job_id:
            raise ContractError('EXAM_RESULT_CHANGED', '현재 시험 결과를 다시 불러와 주세요.', 409)
        if attempt.exam_result_viewed_at is None:
            attempt.exam_result_viewed_at = timezone.now()
            attempt.save(update_fields=['exam_result_viewed_at'])
        return Response({'attempt_id': str(attempt.id), 'job_id': str(job.id),
                         'viewed_at': timestamp(attempt.exam_result_viewed_at)})


@api_view(['GET'])
def exam_progress(request):
    from .exam_rating import active_exam
    attempt = active_exam(request.user)
    job = attempt.current_job if attempt else None
    return Response({'active_attempt_id': str(attempt.id) if attempt else None,
                     'status': attempt.status if attempt else None,
                     'grading_status': job.status if job else None,
                     'result_viewed_at': timestamp(attempt.exam_result_viewed_at) if attempt else None,
                     'requires_attention': attempt is not None})

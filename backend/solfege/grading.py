import base64
import json
import subprocess
import sys
import zipfile
from datetime import timedelta
from django.conf import settings
from django.db import transaction
from django.utils import timezone
from .models import Attempt, GradingJob

from .assessment import ANNOTATION_TYPES, RESULT_SCHEMA, validate_result, schema_for_version, validate_result_for_version
from .exam_observations import build_error_observations


def claim_job():
    now = timezone.now()
    # A terminated worker or HTTP child cannot leave the UI polling forever. No automatic paid replay.
    GradingJob.objects.filter(status="processing", lease_expires_at__lt=now).update(status="failed", failure={"code": "RECOGNITION_TIMEOUT", "message": "채점 작업이 중단되었습니다. 같은 답안으로 재시도할 수 있습니다.", "retryable": True}, updated_at=now)
    if not settings.AI_GRADING_ENABLED:
        return None  # Kill switch: queued jobs wait, unfailed, until grading is enabled again.
    with transaction.atomic():
        job = GradingJob.objects.select_for_update(skip_locked=True).filter(status="queued").order_by("created_at").first()
        if job is None:
            return None
        job.status, job.stage, job.started_at = "processing", "recognizing", now
        job.lease_expires_at = now + timedelta(seconds=job.timeout_seconds + 30)
        job.save(update_fields=["status", "stage", "started_at", "lease_expires_at", "updated_at"])
        return job

def execute_job(job):
    updates = {"updated_at": timezone.now()}
    try:
        from .ai_consent import VERSION
        consent = job.consent_snapshot
        if settings.AI_ENFORCE_CONSENT and not (isinstance(consent, dict) and consent.get("accepted") is True and consent.get("version") == VERSION and consent.get("accepted_at") and consent.get("user_id") == str(job.attempt.user_id)):
            updates.update(status="failed", failure={"code":"AI_CONSENT_REQUIRED", "message":"AI 답안 전송 동의가 필요합니다. 안내 확인 후 같은 답안으로 다시 시도해 주세요.", "retryable":True})
        elif not settings.OPENROUTER_API_KEY:
            updates.update(status="failed", failure={"code": "ENGINE_UNAVAILABLE", "message": "서버의 OpenRouter API 키가 설정되지 않았습니다.", "retryable": True})
        else:
            with job.answer.image.open("rb") as source:
                image = base64.b64encode(source.read()).decode("ascii")
            with zipfile.ZipFile(settings.CONTENT_ROOT / job.attempt.question_version.main_path) as archive:
                reference = archive.read("score.xml").decode("utf-8")
            unified = (job.coaching or {}).get('pipeline') == 'single-call-v1'
            validation_version = 'ai-melodic-v4' if unified else job.grading_version
            schema = schema_for_version(validation_version)
            payload = {"model": job.model, "reasoning": {"effort": job.reasoning_effort}, "max_tokens": job.max_output_tokens, "provider": {"require_parameters": True}, "response_format": {"type": "json_schema", "json_schema": {"name": "solfege_assessment", "strict": True, "schema": schema}}, "messages": [{"role": "system", "content": job.prompt_text}, {"role": "user", "content": [{"type": "text", "text": "정답 MusicXML (비교 기준):\n" + reference}, {"type": "image_url", "image_url": {"url": "data:image/png;base64," + image, "detail": "high"}}]}]}
            if unified:
                from .coaching import prompt_history
                payload['messages'][1]['content'].append({'type':'text', 'text':json.dumps(
                    {'coaching_context':{'history':prompt_history(job.coaching)}}, ensure_ascii=False)})
            child = subprocess.run([sys.executable, "-m", "solfege.provider"], input=json.dumps({"key": settings.OPENROUTER_API_KEY, "timeout": job.timeout_seconds, "payload": payload}), text=True, encoding="utf-8", capture_output=True, timeout=job.timeout_seconds, cwd=settings.BASE_DIR, check=True)
            transport = json.loads(child.stdout)
            if "error_code" in transport:
                updates.update(status="failed", failure={"code": transport["error_code"], "message": transport["error_message"], "retryable": transport["retryable"]})
            else:
                response = transport["response"]
                updates.update(raw_response=response, usage=response.get("usage") or {}, provider_request_id=str(response.get("id") or ""))
                choice = response["choices"][0]
                if choice.get("finish_reason") != "stop" or choice["message"].get("refusal"):
                    raise ValueError("incomplete or refused response")
                raw_result = json.loads(choice['message']['content'])
                result = validate_result_for_version(raw_result, job.attempt.question_snapshot['sheet_layout'], validation_version)
                updates.update(status=result["status"], stage="done" if result["status"] == "completed" else "recognizing", score=result["score"], pitch_accuracy=result["pitch_accuracy"], rhythm_accuracy=result["rhythm_accuracy"], feedback=result["feedback"], annotations=result["annotations"], recognized_musicxml=result["recognized_musicxml"], error_observations=build_error_observations(result, job.attempt.feature_analysis_id))
                from .coaching import attach_single_call_coach
                raw_feedback = raw_result.get('feedback')
                candidate = raw_feedback.get('coach') if isinstance(raw_feedback,dict) else None
                feedback, coaching = attach_single_call_coach(job, result, candidate)
                updates.update(feedback=feedback, coaching=coaching)

    except subprocess.TimeoutExpired:
        updates.update(status="failed", failure={"code": "RECOGNITION_TIMEOUT", "message": "AI 평가 시간이 초과되었습니다. 제출한 답안은 보관되어 있습니다.", "retryable": True})
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, IndexError, TypeError, zipfile.BadZipFile):
        updates.update(status="failed", failure={"code": "GRADING_INTERNAL_ERROR", "message": "AI 평가 결과를 검증하지 못했습니다. 같은 답안으로 재시도할 수 있습니다.", "retryable": True})
    updates["updated_at"] = timezone.now()
    return finish_job(job, updates)


def finish_job(job, updates):
    # A late worker cannot overwrite a terminal job or count another observation.
    from .exam_rating import apply_rating
    with transaction.atomic():
        attempt = Attempt.objects.select_for_update().filter(pk=job.attempt_id).first()
        if attempt is None or attempt.current_job_id != job.id:
            return 0
        changed = GradingJob.objects.filter(id=job.id, status="processing").update(**updates)
        if changed:
            job.refresh_from_db()
            apply_rating(attempt, job)
        return changed

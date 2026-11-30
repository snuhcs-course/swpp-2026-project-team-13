"""Explicit, account-scoped permission before any paid third-party AI request."""
from django.conf import settings
from django.db import transaction
from django.utils import timezone
from rest_framework.decorators import api_view
from rest_framework.response import Response
from .errors import ContractError
from .models import UserProfile
from .presentation import timestamp

VERSION = "exam-ai-sharing-v1"


def state(profile):
    accepted = profile.ai_consent_version == VERSION and profile.ai_consented_at is not None
    return {"version": VERSION, "accepted": accepted,
            "accepted_at": timestamp(profile.ai_consented_at) if accepted else None}


def snapshot(user):
    profile, _ = UserProfile.objects.get_or_create(user=user)
    value = state(profile)
    if settings.AI_ENFORCE_CONSENT and not value["accepted"]:
        raise ContractError("AI_CONSENT_REQUIRED", "AI 채점을 위한 답안 전송 안내를 확인하고 동의해 주세요.", 409)
    return {**value, "user_id": str(user.pk)}


@api_view(["GET", "POST"])
def consent(request):
    profile, _ = UserProfile.objects.get_or_create(user=request.user)
    if request.method == "POST":
        if not isinstance(request.data, dict) or set(request.data) != {"version", "accepted"}:
            raise ContractError("VALIDATION_ERROR", "동의 항목을 확인해 주세요.")
        if request.data["version"] != VERSION or request.data["accepted"] is not True:
            raise ContractError("VALIDATION_ERROR", "현재 버전의 안내에 명시적으로 동의해 주세요.")
        # Concurrent devices preserve the first acceptance time too.
        with transaction.atomic():
            profile = UserProfile.objects.select_for_update().get(pk=profile.pk)
            if not state(profile)["accepted"]:
                profile.ai_consent_version = VERSION
                profile.ai_consented_at = timezone.now()
                profile.save(update_fields=["ai_consent_version", "ai_consented_at"])
    return Response(state(profile))

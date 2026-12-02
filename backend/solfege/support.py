"""Bounded, idempotent support submissions; never forwarded to external AI."""
from datetime import timedelta
from django.db import transaction
from django.utils import timezone
from rest_framework.decorators import api_view, permission_classes
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from .auth_views import json_body, recent_events, limit_wait, WINDOW_SECONDS
from .client_ip import client_ip_key
from .errors import ContractError
from .idempotency import uuid_value
from .models import SupportMessage, locked_throttle
from .presentation import timestamp


def validate_message(data):
    if not isinstance(data, dict) or set(data) != {"title", "body"}:
        raise ContractError("VALIDATION_ERROR", "제목과 내용을 입력해 주세요.")
    result = {}
    for name, maximum in (("title", 120), ("body", 4000)):
        value = data[name]
        if not isinstance(value, str):
            raise ContractError("VALIDATION_ERROR", "제목과 내용을 확인해 주세요.")
        value = value.strip()
        try:
            value.encode("utf-8")
        except UnicodeError:
            raise ContractError("VALIDATION_ERROR", "입력한 글자를 확인해 주세요.") from None
        if (not value or len(value) > maximum or "\0" in value
                or (name == "title" and any(char in value for char in "\r\n"))):
            label = "제목" if name == "title" else "내용"
            raise ContractError("VALIDATION_ERROR", f"{label}은 1~{maximum}자로 입력해 주세요.",
                                fields=[{"field": name, "code": "invalid", "message": f"{label}을 확인해 주세요."}])
        result[name] = value
    return result


@api_view(["POST"])
@permission_classes([AllowAny])
def messages(request):
    payload = validate_message(json_body(request))
    key = uuid_value(request.headers.get("Idempotency-Key"), "Idempotency-Key")
    user = request.user if request.user.is_authenticated else None
    with transaction.atomic():
        # Only a keyed IP digest is retained in the existing throttle table.
        # One shared row serializes retries from the same client network.
        row = locked_throttle("support-ip", client_ip_key(request))
        now = timezone.now()
        prior = SupportMessage.objects.filter(pk=key).first()
        if prior is None:
            row.events = recent_events(row.events, WINDOW_SECONDS, now)
            wait = limit_wait(row.events, 30, WINDOW_SECONDS, now)
            if wait:
                raise ContractError("RATE_LIMITED", "잠시 후 다시 보내 주세요.", 429, retry_after_ms=wait)
            prior, created = SupportMessage.objects.get_or_create(id=key, defaults={"user": user, **payload})
            if created:
                row.events.append(now.timestamp())
                row.save(update_fields=["events", "updated_at"])
        if prior.user_id != (user.pk if user else None) or prior.title != payload["title"] or prior.body != payload["body"]:
            raise ContractError("IDEMPOTENCY_KEY_REUSED", "전송 내용이 바뀌었어요. 다시 보내 주세요.", 409)
        return Response({"id": str(prior.id), "created_at": timestamp(prior.created_at)}, status=201)


def purge_support_messages(*, now=None):
    cutoff = (now or timezone.now()) - timedelta(days=90)
    deleted, _ = SupportMessage.objects.filter(created_at__lt=cutoff).delete()
    return deleted

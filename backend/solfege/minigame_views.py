from datetime import datetime

from django.conf import settings
from django.contrib.auth import get_user_model
from django.shortcuts import get_object_or_404
from rest_framework.decorators import api_view, parser_classes
from rest_framework.parsers import JSONParser
from rest_framework.response import Response
from .content_delivery import manifest_data
from .errors import ContractError
from .idempotency import run_idempotent
from .minigame_records import memory_catalogs, validate_echo, validate_memory
from .models import MinigamePlay, UserProfile
from .rhythm import digest

GAMES = ("memoryRun", "echoDragon")


def present(row):
    return dict(id=str(row.id), client_play_id=str(row.client_play_id), game=row.game,
                catalog_sha256=row.catalog_sha256, result=row.result, created_at=row.created_at.isoformat())


@api_view(["GET", "POST"])
@parser_classes([JSONParser])
def plays(request):
    if request.method == "GET":
        try:
            page = int(request.query_params.get("page", "1"))
            if page < 1:
                raise ValueError
        except ValueError:
            raise ContractError("VALIDATION_ERROR", "페이지를 확인해 주세요.") from None
        rows = MinigamePlay.objects.filter(user=request.user).order_by("-created_at", "id")
        return Response(dict(count=rows.count(), results=[present(r) for r in rows[(page - 1) * 30:page * 30]]))
    if len(request.body) > 64 * 1024:
        raise ContractError("RECORD_TOO_LARGE", "게임 기록이 허용 크기를 초과했습니다.", 413)
    data = request.data
    try:
        if not isinstance(data, dict) or data.get("game") not in GAMES:
            raise ValueError("invalid_game")
        if data["game"] == "memoryRun":
            catalog_sha256, result = validate_memory(data, memory_catalogs(settings.CONTENT_ROOT, manifest_data()))
        else:
            catalog_sha256, result = validate_echo(data)
    except (ValueError, TypeError, KeyError) as error:
        code = "MINIGAME_CATALOG_MISMATCH" if str(error) == "catalog_version_mismatch" else "VALIDATION_ERROR"
        raise ContractError(code, "앱과 서버의 게임 버전 또는 게임 기록을 확인해 주세요.", 409 if code == "MINIGAME_CATALOG_MISMATCH" else 400) from None

    def operation():
        # Serialize with account deletion and with consent changes, as rhythm plays do.
        get_object_or_404(get_user_model().objects.select_for_update(), pk=request.user.pk)
        UserProfile.objects.get_or_create(user=request.user)
        UserProfile.objects.select_for_update().get(user=request.user)
        from .account_consents import telemetry_granted_at
        granted_at = telemetry_granted_at(request.user)
        if granted_at is None:
            raise ContractError("TELEMETRY_CONSENT_REQUIRED", "분석 기록 전송에 동의하지 않았어요. 게임은 계속 이용할 수 있어요.", 403)
        if datetime.fromisoformat(data["started_at"].replace("Z", "+00:00")) < granted_at:
            raise ContractError("TELEMETRY_BEFORE_CONSENT", "동의하기 전의 풀이 기록은 전송하지 않아요.", 403)
        fingerprint = digest(data)
        old = MinigamePlay.objects.filter(user=request.user, client_play_id=data["client_play_id"]).first()
        if old:
            if old.payload_sha256 != fingerprint:
                raise ContractError("MINIGAME_PLAY_CONFLICT", "이미 저장된 기록을 덮어쓸 수 없습니다.", 409)
            return present(old), 200, ""
        row = MinigamePlay.objects.create(user=request.user, client_play_id=data["client_play_id"], game=data["game"],
                                          catalog_sha256=catalog_sha256, payload_sha256=fingerprint, payload=data, result=result)
        return present(row), 201, ""
    return run_idempotent(request, data, operation)

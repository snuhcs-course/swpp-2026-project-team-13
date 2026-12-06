"""Versioned service choices. AI answer sharing remains a separate permission."""
from django.db import transaction
from django.contrib.auth import get_user_model
from rest_framework.decorators import api_view, permission_classes
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from .auth_views import json_body
from .errors import ContractError
from .models import AccountConsent, Attempt, IdempotencyRecord, MinigamePlay, RhythmPlay, UserProfile
from .presentation import timestamp

BASE = 'https://team13.swpp-2026-a.snu.ac.kr/legal/'
POLICIES = {
    'terms': {'version':'terms-ko-2026-12-07-v1', 'required':True, 'title':'이용약관 동의',
              'document_url':BASE+'terms/', 'description':'서비스 이용 조건을 확인하고 동의해 주세요.'},
    'privacy': {'version':'privacy-ko-2026-12-07-v2', 'required':True, 'title':'개인정보 수집·이용 동의',
                'document_url':BASE+'privacy-v2/', 'description':'계정·제출 답안·학습 기록을 서비스 제공과 기록 확인에 이용해요. 계정 탈퇴 또는 베타 종료 후 90일 중 먼저 도래하는 때 삭제해요.'},
    'telemetry': {'version':'analytics-diagnostics-v1', 'required':False, 'title':'앱 이용·오류 분석 정보 수집 동의',
                  'document_url':BASE+'privacy-v2/', 'description':'기능 사용, 오류·멈춤, 응답 시간과 일부 미니게임 풀이 정보를 앱 개선에 사용해요. 동의하지 않아도 학습할 수 있어요.'},
}


def parse_choices(value, *, complete=False):
    if not isinstance(value, dict) or set(value)-set(POLICIES) or (not value and not complete):
        raise ContractError('VALIDATION_ERROR', '동의 항목을 확인해 주세요.')
    if complete and not {'terms','privacy'} <= set(value):
        raise ContractError('SERVICE_CONSENT_REQUIRED', '이용약관과 개인정보 수집·이용 안내를 확인하고 동의해 주세요.')
    parsed = {}
    for kind, choice in value.items():
        policy = POLICIES[kind]
        if (not isinstance(choice, dict) or set(choice) != {'version','accepted'}
                or type(choice['accepted']) is not bool):
            raise ContractError('VALIDATION_ERROR', '각 동의의 버전과 선택을 보내 주세요.')
        if choice['version'] != policy['version']:
            raise ContractError('POLICY_VERSION_CHANGED', '최신 안내를 다시 확인해 주세요.', 409)
        if policy['required'] and choice['accepted'] is not True:
            raise ContractError('SERVICE_CONSENT_REQUIRED', '필수 안내에 동의해야 계정을 이용할 수 있어요. 이용을 마치려면 계정을 삭제할 수 있어요.')
        parsed[kind] = dict(choice)
    if complete and 'telemetry' not in parsed:
        parsed['telemetry'] = {'version':POLICIES['telemetry']['version'], 'accepted':False}
    return parsed


def latest_choices(user):
    choices = {}
    for row in AccountConsent.objects.filter(user=user).order_by('-id'):
        if row.kind not in choices:
            choices[row.kind] = row
        if len(choices) == len(POLICIES):
            break
    return choices


def telemetry_allowed(user):
    return telemetry_granted_at(user) is not None


def telemetry_granted_at(user):
    latest = latest_choices(user)
    if not all(kind in latest and latest[kind].accepted and latest[kind].version == policy['version']
               for kind, policy in POLICIES.items()):
        return None
    return max(row.created_at for row in latest.values())


def state(user):
    latest = latest_choices(user)
    items = []
    for kind, policy in POLICIES.items():
        row = latest.get(kind)
        current = row is not None and row.version == policy['version']
        items.append({'kind':kind, **policy, 'accepted':bool(current and row.accepted),
                      'updated_at':timestamp(row.created_at) if current else None})
    required_ok = all(i['accepted'] for i in items if i['required'])
    return {'items':items, 'needs_required_consent':not required_ok,
            'telemetry_enabled':required_ok and next(i['accepted'] for i in items if i['kind']=='telemetry')}


def save_choices(user, choices):
    # Serialize with another device and with the Rhythm telemetry write gate.
    with transaction.atomic():
        get_user_model().objects.select_for_update().get(pk=user.pk)
        UserProfile.objects.get_or_create(user=user)
        UserProfile.objects.select_for_update().get(user=user)
        latest = latest_choices(user)
        for kind, value in choices.items():
            old = latest.get(kind)
            if old is None or old.version != value['version'] or old.accepted != value['accepted']:
                AccountConsent.objects.create(user=user, kind=kind, **value)
        if choices.get('telemetry', {}).get('accepted') is False:
            RhythmPlay.objects.filter(user=user).delete()
            IdempotencyRecord.objects.filter(user=user,path='/api/v1/drills/rhythm/plays/').delete()
            # The other analytics data: Memory run/Echo Dragon plays and per-answer behaviour counts.
            MinigamePlay.objects.filter(user=user).delete()
            IdempotencyRecord.objects.filter(user=user,path='/api/v1/drills/plays/').delete()
            Attempt.objects.filter(user=user).exclude(client_stats={}).update(client_stats={})
    return state(user)


@api_view(['GET'])
@permission_classes([AllowAny])
def requirements(request):
    return Response({'items':[{'kind':k, **v} for k,v in POLICIES.items()]})


@api_view(['GET','PUT'])
def consents(request):
    if request.method == 'PUT':
        return Response(save_choices(request.user, parse_choices(json_body(request))))
    return Response(state(request.user))

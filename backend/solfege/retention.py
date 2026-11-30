"""Approved beta retention; no deletion before the published deadline."""
from datetime import datetime, timedelta
import json
from zoneinfo import ZoneInfo
from django.conf import settings
from django.contrib.auth import get_user_model
from django.utils import timezone
from .accounts import delete_account

BETA_END = datetime(2026,12,14,tzinfo=ZoneInfo('Asia/Seoul'))
DELETE_AFTER = BETA_END + timedelta(days=90)


def policy_ready():
    try:
        root=settings.POLICY_ROOT
        info=json.loads((root/'service-information.json').read_text(encoding='utf-8'))
        return (info.get('policies_ready') is True and info.get('operator_name','').strip()
                and info.get('support_email','').strip() and info.get('effective_date','').strip()
                and all(len(body.strip()) >= 100 and '[입력 필요]' not in body
                        for body in ((root/(name+'.txt')).read_text(encoding='utf-8') for name in ('privacy','terms'))))
    except (OSError,ValueError,AttributeError):
        return False


def purge_beta_accounts(*, dry_run=True, now=None):
    now=now or timezone.now()
    if now < DELETE_AFTER:
        return {'due':False,'count':0,'deleted':0,'policy_ready':policy_ready()}
    ready=policy_ready()
    # Expire this beta's accounts, never users enrolled in a later release.
    # Staff/admin accounts operate the server, rather than participating as testers.
    users=get_user_model().objects.filter(is_staff=False,is_superuser=False,date_joined__lt=BETA_END)
    count=users.count()
    if dry_run or not ready:
        return {'due':True,'count':count,'deleted':0,'policy_ready':ready}
    deleted=0
    for user in users.iterator(chunk_size=100):
        deleted+=int(delete_account(user,request_id='beta-retention'))
    return {'due':True,'count':count,'deleted':deleted,'policy_ready':ready}

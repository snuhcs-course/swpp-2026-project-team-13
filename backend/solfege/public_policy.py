"""Login-free policy URLs; only explicitly approved documents are published."""
import json
import re
from django.conf import settings
from django.http import Http404, HttpResponse
from django.shortcuts import render


def document(request, name):
    if name not in ('privacy','privacy-v2','terms'):
        raise Http404
    try:
        info=json.loads((settings.POLICY_ROOT/'service-information.json').read_text(encoding='utf-8'))
        body=(settings.POLICY_ROOT/(name+'.txt')).read_text(encoding='utf-8')
        ready=(info.get('policies_ready') is True and info.get('operator_name','').strip()
               and re.fullmatch(r'[^\s@]+@[^\s@]+\.[^\s@]+',info.get('support_email',''))
               and re.fullmatch(r'20\d{2}-\d{2}-\d{2}',info.get('effective_date',''))
               and len(body.strip()) >= 100 and '[입력 필요]' not in body)
    except (OSError,ValueError,TypeError,AttributeError):
        ready=False
    if not ready:
        response=HttpResponse('정책 문서를 준비하고 있습니다.',status=503,content_type='text/plain; charset=utf-8')
    else:
        response=render(request,'solfege/policy.html',{'info':info,'title':'개인정보처리방침' if name.startswith('privacy') else '이용약관','body':body})
    response['Cache-Control']='no-store'
    response['X-Content-Type-Options']='nosniff'
    response['Content-Security-Policy']="default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'"
    return response

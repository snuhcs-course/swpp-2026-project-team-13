"""Fail before TestFlight archiving when approved service information is missing."""
import argparse
from datetime import date
import json
from pathlib import Path
import plistlib
import re

ROOT=Path(__file__).resolve().parents[1]
RES=ROOT/'frontend/IPadApp/IPadApp/Resources'


def check(app=None):
    errors=[]
    info=json.loads((RES/'service-information.json').read_text(encoding='utf-8'))
    server=json.loads((ROOT/'backend/policies/service-information.json').read_text(encoding='utf-8'))
    if info != server: errors.append('앱과 서버의 service-information.json이 다릅니다.')
    if info.get('policies_ready') is not True: errors.append('팀의 정책 문서 확정이 필요합니다(policies_ready=false).')
    if not info.get('operator_name','').strip(): errors.append('운영 주체를 입력하세요.')
    if not re.fullmatch(r'[^\s@]+@[^\s@]+\.[^\s@]+',info.get('support_email','')): errors.append('실제 문의 이메일을 입력하세요.')
    try: date.fromisoformat(info.get('effective_date',''))
    except ValueError: errors.append('정책 시행일을 YYYY-MM-DD로 입력하세요.')
    for name in ('privacy','terms'):
        if not str(info.get(name+'_url','')).startswith('https://'): errors.append(name+' 공개 HTTPS URL이 필요합니다.')
        body=(ROOT/'backend/policies'/(name+'.txt')).read_text(encoding='utf-8')
        if '[입력 필요]' in body or len(body.strip())<100: errors.append(name+' 문서가 아직 초안입니다.')
        resource='privacy-policy-ko-v1.txt' if name=='privacy' else 'terms-of-use-ko-v1.txt'
        if (RES/resource).read_text(encoding='utf-8') != body: errors.append(name+' 앱 문서와 서버 문서가 다릅니다.')
        if app and not (Path(app)/resource).is_file(): errors.append(name+' 문서가 앱에 포함되지 않았습니다.')
    # Kept out of Git and placed on each Mac, so an archive can silently lose them.
    local={'GeneralUser-GS.sf2':RES,'melody-classical-piano.sf2':RES,'GoogleService-Info.plist':RES.parent}
    for name,folder in local.items():
        if not (folder/name).is_file(): errors.append('이 Mac에 '+name+' 파일이 없습니다. 음원은 scripts/fetch_soundfont.py·fetch_classical_piano.py로 받고, Firebase 설정은 팀에서 받아 넣으세요.')
        elif app and not (Path(app)/name).is_file(): errors.append(name+' 파일이 앱에 포함되지 않았습니다.')
    privacy=plistlib.loads((ROOT/'frontend/IPadApp/IPadApp/PrivacyInfo.xcprivacy').read_bytes())
    reasons={r['NSPrivacyAccessedAPIType']:r['NSPrivacyAccessedAPITypeReasons'] for r in privacy['NSPrivacyAccessedAPITypes']}
    for name in ('UserDefaults','SystemBootTime','FileTimestamp'):
        if not reasons.get('NSPrivacyAccessedAPICategory'+name): errors.append('필수 API 사용 사유 누락: '+name)
    if app:
        app=Path(app)
        plist=plistlib.loads((app/'Info.plist').read_bytes())
        if not (app/'PrivacyInfo.xcprivacy').is_file(): errors.append('빌드에 개인정보 매니페스트가 없습니다.')
        if plist.get('APIBaseURL')!='https://team13.swpp-2026-a.snu.ac.kr/api/v1/': errors.append('운영 API 주소를 확인하세요.')
        if plist.get('ITSAppUsesNonExemptEncryption') is not False: errors.append('수출 규정 키를 확인하세요.')
        if plist.get('DevelopmentToolsEnabled')=='YES': errors.append('배포판의 개발 도구가 켜져 있습니다.')
        if not re.fullmatch(r'[1-9][0-9]*',str(plist.get('CFBundleVersion',''))): errors.append('유효한 빌드 번호가 필요합니다.')
        marker=json.loads((app/'bundled-content.json').read_text(encoding='utf-8'))
        if marker['mode']!='online': errors.append('전체 문제은행이 앱에 포함되어 있습니다.')
        # The bundle policy installs v2 and falls back to v1 only where v2 does not exist.
        pack=RES/'installed-minigames-v2.json'
        if not pack.is_file(): pack=RES/'installed-minigames-v1.json'
        names=[pack.name]+[entry['file'] for entry in json.loads(pack.read_text(encoding='utf-8'))['assets'].values()] if pack.is_file() else []
        if not names or any(not (app/name).is_file() for name in names): errors.append('고정 미니게임 팩이 빠졌습니다.')
    return errors


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__); parser.add_argument('--app',type=Path); args=parser.parse_args()
    errors=check(args.app)
    if errors:
        for error in errors: print('- '+error)
        raise SystemExit(1)
    print('TestFlight 설정과 정책 문서 검사 통과. 실제 공개 URL 접근성과 서명은 별도로 확인하세요.')

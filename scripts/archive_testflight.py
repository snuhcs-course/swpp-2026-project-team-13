"""Archive/export on a signed-in Mac. This script never uploads or publishes."""
import argparse
import plistlib
import re
import subprocess
import sys
from check_beta_release import ROOT, check


def run():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--team-id',required=True)
    parser.add_argument('--build-number',required=True)
    parser.add_argument('--bundle-id',default='org.snuhcs.team13.ipadapp')
    args=parser.parse_args()
    if sys.platform!='darwin': parser.error('Apple 서명이 가능한 Mac에서 실행하세요.')
    if not re.fullmatch(r'[A-Z0-9]{10}',args.team_id): parser.error('10자리 유료 Apple Developer Team ID가 필요합니다.')
    if not re.fullmatch(r'[1-9][0-9]*',args.build_number): parser.error('App Store Connect의 기존 빌드보다 큰 정수 번호를 지정하세요.')
    if not re.fullmatch(r'[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+){2,}',args.bundle_id): parser.error('등록한 Bundle ID를 지정하세요.')
    errors=check()
    if errors: parser.error('\n'+'\n'.join(errors))
    output=ROOT/'build'/'TestFlight'/('build-'+args.build_number)
    if output.exists(): parser.error('같은 빌드 번호의 출력 폴더가 있습니다. 기존 아카이브는 덮어쓰지 않습니다.')
    output.mkdir(parents=True)
    archive=output/'solfege.xcarchive'
    # Lets automatic signing fetch the team's certificates and profiles through the Apple ID
    # signed in under Xcode > Settings > Accounts, so a Mac that never built for this team works.
    command=['xcodebuild','-allowProvisioningUpdates','-project',str(ROOT/'frontend/IPadApp/IPadApp.xcodeproj'),'-scheme','IPadApp',
        '-configuration','Release','-destination','generic/platform=iOS','-archivePath',str(archive),
        'DEVELOPMENT_TEAM='+args.team_id,'PRODUCT_BUNDLE_IDENTIFIER='+args.bundle_id,
        'CURRENT_PROJECT_VERSION='+args.build_number,'SORI_FULL_DEMO=NO','SORI_DEVELOPMENT_TOOLS=NO',
        'ENABLE_DEBUG_DYLIB=NO','ENABLE_PREVIEWS=NO','archive']
    subprocess.run(command,cwd=ROOT,check=True)
    errors=check(archive/'Products/Applications/IPadApp.app')
    if errors: raise SystemExit('\n'.join(errors))
    options=output/'ExportOptions.plist'
    options.write_bytes(plistlib.dumps({'method':'app-store-connect','teamID':args.team_id,'signingStyle':'automatic',
        'destination':'export','manageAppVersionAndBuildNumber':False,'uploadSymbols':True}))
    subprocess.run(['xcodebuild','-exportArchive','-allowProvisioningUpdates','-archivePath',str(archive),'-exportOptionsPlist',str(options),
        '-exportPath',str(output/'Export')],cwd=ROOT,check=True)
    print('아카이브·IPA 준비 완료: '+str(output))
    print('업로드하지 않았습니다. Xcode Organizer 또는 Transporter에서 최종 확인 후 업로드하세요.')


if __name__=='__main__': run()

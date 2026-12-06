"""Resolve pinned Xcode packages once, retrying bounded network failures only."""
import argparse
import json
import os
from pathlib import Path
import signal
import subprocess
import time

ROOT=Path(__file__).resolve().parents[1]
PROJECT=ROOT/'frontend/IPadApp/IPadApp.xcodeproj'
LOCK=PROJECT/'project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
NETWORK_ERRORS=('rpc failed','early eof','unexpected disconnect','timed out','timeout',
                'could not resolve host','connection reset','network connection was lost',
                'failed to connect','could not connect','remote end hung up')


def run_resolver(command, *, stdout, stderr, timeout, check=False):
    # A timed-out Xcode process can leave its git clone running. End that entire
    # process group before retrying, so the second attempt cannot race its locks.
    with subprocess.Popen(command,stdout=stdout,stderr=stderr,start_new_session=os.name!='nt') as child:
        try:
            return subprocess.CompletedProcess(command,child.wait(timeout=timeout))
        except subprocess.TimeoutExpired:
            try:
                if os.name=='nt':child.kill()
                else:os.killpg(child.pid,signal.SIGTERM)
                child.wait(timeout=10)
            except subprocess.TimeoutExpired:
                os.killpg(child.pid,signal.SIGKILL);child.wait()
            except ProcessLookupError:
                pass
            raise


def resolve(project=PROJECT, packages=None, *, attempts=2, timeout=480, runner=run_resolver, sleep=time.sleep):
    project=Path(project).resolve()
    lock=project/'project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
    def pins(data):
        try:
            return sorted(json.loads(data)['pins'],key=lambda pin:json.dumps(pin,sort_keys=True))
        except (ValueError,KeyError,TypeError) as error:
            raise RuntimeError('Invalid Package.resolved') from error
    pinned=pins(lock.read_bytes())
    packages=Path(packages or ROOT/'build/SourcePackages').resolve()
    packages.mkdir(parents=True,exist_ok=True)
    command=['xcodebuild','-resolvePackageDependencies','-project',str(project),'-scheme','IPadApp',
             '-clonedSourcePackagesDirPath',str(packages),'-onlyUsePackageVersionsFromResolvedFile']
    for attempt in range(1,attempts+1):
        log=packages.parent/f'swift-package-resolution-{attempt}.log'
        print(f'Resolving pinned Swift packages ({attempt}/{attempts})',flush=True)
        expired=False
        with log.open('wb') as output:
            try:
                result=runner(command,stdout=output,stderr=subprocess.STDOUT,timeout=timeout,check=False)
                code=result.returncode
            except subprocess.TimeoutExpired:
                expired=True;code=124
        text=log.read_text(encoding='utf-8',errors='replace')
        print('\n'.join(text.splitlines()[-60:]),flush=True)
        if pins(lock.read_bytes())!=pinned:
            raise RuntimeError('Xcode changed Package.resolved; refusing an unreviewed dependency update')
        if code==0:
            print('Pinned package resolution completed',flush=True)
            return
        transient=expired or any(value in text.lower() for value in NETWORK_ERRORS)
        if not transient or attempt==attempts:
            raise RuntimeError(f'Swift package resolution failed (exit {code}); see {log.name}')
        print('A dependency download was interrupted; retrying the same pinned versions once',flush=True)
        sleep(3)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--packages',type=Path,default=ROOT/'build/SourcePackages')
    args=parser.parse_args()
    resolve(packages=args.packages)

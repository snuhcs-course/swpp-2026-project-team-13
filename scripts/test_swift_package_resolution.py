import contextlib
import io
from pathlib import Path
import subprocess
import tempfile
import unittest
from prepare_swift_packages import resolve


class PackageResolutionTests(unittest.TestCase):
    def fixture(self,root):
        project=Path(root)/'App.xcodeproj'
        lock=project/'project.xcworkspace/xcshareddata/swiftpm/Package.resolved'
        lock.parent.mkdir(parents=True);lock.write_bytes(b'{"pins":["fixed"]}\n')
        return project,lock

    def test_network_failure_retries_identical_pins_and_source_directory(self):
        with tempfile.TemporaryDirectory() as root,contextlib.redirect_stdout(io.StringIO()):
            project,_=self.fixture(root);calls=[]
            def run(command,**kwargs):
                calls.append(command)
                if len(calls)==1:
                    kwargs['stdout'].write(b'error: RPC failed; curl 56\nfatal: early EOF\n')
                    return subprocess.CompletedProcess(command,1)
                return subprocess.CompletedProcess(command,0)
            resolve(project,Path(root)/'build/SourcePackages',runner=run,sleep=lambda _:None)
            self.assertEqual(len(calls),2);self.assertEqual(calls[0],calls[1])
            self.assertIn('-onlyUsePackageVersionsFromResolvedFile',calls[0])

    def test_invalid_dependency_is_not_retried_and_changed_lock_is_rejected(self):
        for changed in [False,True]:
            with self.subTest(changed=changed),tempfile.TemporaryDirectory() as root,contextlib.redirect_stdout(io.StringIO()):
                project,lock=self.fixture(root);calls=[]
                def run(command,**kwargs):
                    calls.append(command)
                    if changed:lock.write_bytes(b'new dependency versions')
                    kwargs['stdout'].write(b'error: package product not found\n')
                    return subprocess.CompletedProcess(command,0 if changed else 1)
                with self.assertRaises(RuntimeError):resolve(project,Path(root)/'build/SourcePackages',runner=run,sleep=lambda _:None)
                self.assertEqual(len(calls),1)


if __name__=='__main__':unittest.main()

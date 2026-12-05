"""A local-server archive must share one build and never alter its source app."""
import importlib.util
import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch
import zipfile

spec=importlib.util.spec_from_file_location('ipad_package',Path(__file__).with_name('package-ipad.py'))
package_module=importlib.util.module_from_spec(spec);spec.loader.exec_module(package_module)


class IPAPackagingTests(unittest.TestCase):
    def test_two_archives_preserve_code_and_enable_tools_only_for_local_debug_copy(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);app=root/'IPadApp.app';app.mkdir()
            info=dict(DTPlatformName='iphoneos',CFBundleSupportedPlatforms=['iPhoneOS'],
                      CFBundleExecutable='IPadApp',UIDeviceFamily=[2],CFBundleIdentifier='org.test.ipad',
                      CFBundleShortVersionString='1',CFBundleVersion='2',
                      NSAppTransportSecurity=dict(NSAllowsArbitraryLoads=True),DevelopmentToolsEnabled='NO')
            original=plistlib.dumps(info)
            (app/'Info.plist').write_bytes(original);(app/'IPadApp').write_bytes(b'one compiled executable')
            with patch.object(package_module,'verify_online',return_value=dict(mode='online',resource_bytes=42)):
                package_module.package(app,root/'normal','fixture')
                package_module.package(app,root/'local','fixture',local_server=True)
            self.assertEqual((app/'Info.plist').read_bytes(),original)
            for folder,name,enabled in [('normal','solfege-iPad-unsigned.ipa','NO'),('local','solfege-iPad-local-server-unsigned.ipa','YES')]:
                with zipfile.ZipFile(root/folder/name) as archive:
                    self.assertEqual(archive.read('Payload/IPadApp.app/IPadApp'),b'one compiled executable')
                    self.assertEqual(plistlib.loads(archive.read('Payload/IPadApp.app/Info.plist'))['DevelopmentToolsEnabled'],enabled)
                self.assertEqual(json.loads((root/folder/'build-info.json').read_text())['local_server_tools'],enabled=='YES')
            # A normal Release app cannot accidentally be repackaged this way.
            info['NSAppTransportSecurity']={};(app/'Info.plist').write_bytes(plistlib.dumps(info))
            with self.assertRaisesRegex(ValueError,'Debug app'):
                package_module.package(app,root/'rejected','fixture',local_server=True)


if __name__=='__main__':unittest.main()

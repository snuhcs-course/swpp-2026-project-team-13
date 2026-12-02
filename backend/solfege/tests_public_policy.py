import json
from pathlib import Path
import tempfile
from django.test import SimpleTestCase, override_settings


class PublicPolicyTests(SimpleTestCase):
    def test_proxy_allows_only_known_public_policy_paths_and_still_blocks_admin(self):
        import ipaddress
        with override_settings(TRUSTED_PROXIES=[ipaddress.ip_network('127.0.0.1/32')]):
            # Use a nonexistent policy directory: 503 proves the public view,
            # rather than the proxy's blanket 404, handled the request.
            with tempfile.TemporaryDirectory() as tmp, override_settings(POLICY_ROOT=Path(tmp)):
                for path in ('/legal/privacy/', '/legal/terms/'):
                    self.assertEqual(self.client.get(path).status_code,503)
                for path in ('/admin/', '/legal/unknown/'):
                    self.assertEqual(self.client.get(path).status_code,404)
    def test_drafts_are_not_presented_as_final_policies(self):
        with tempfile.TemporaryDirectory(prefix='policy-draft-') as tmp,override_settings(POLICY_ROOT=Path(tmp)):
            response=self.client.get('/legal/privacy/')
            self.assertEqual(response.status_code,503)
            self.assertNotContains(response,'[입력 필요]',status_code=503)
            self.assertEqual(self.client.get('/legal/unknown/').status_code,404)

    def test_approved_document_is_public_escaped_and_contains_no_tracking_script(self):
        with tempfile.TemporaryDirectory(prefix='policy-') as tmp,override_settings(POLICY_ROOT=Path(tmp)):
            root=Path(tmp)
            (root/'service-information.json').write_text(json.dumps({'policies_ready':True,'operator_name':'Test team',
                'effective_date':'2026-12-01','support_email':'test@example.com'}),encoding='utf-8')
            (root/'privacy.txt').write_text('Actual approved policy. '*10+'<script>alert(1)</script>',encoding='utf-8')
            response=self.client.get('/legal/privacy/')
            self.assertEqual(response.status_code,200)
            self.assertContains(response,'Test team'); self.assertContains(response,'&lt;script&gt;')
            self.assertNotContains(response,'<script>')
            self.assertEqual(response['Cache-Control'],'no-store')

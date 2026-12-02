import uuid
from django.contrib.auth import get_user_model
from django.test import TestCase, override_settings
from rest_framework.test import APIClient
from .account_consents import POLICIES, save_choices, state, telemetry_allowed
from .models import AccountConsent, FeatureAnalysis, IdempotencyRecord, Question, QuestionVersion, RhythmPlay, UserProfile


def choices(telemetry=False):
    return {kind:{'version':policy['version'],'accepted':telemetry if kind=='telemetry' else True}
            for kind,policy in POLICIES.items()}


@override_settings(SIGNUP_ENABLED=True,ACCOUNT_ENFORCE_SIGNUP_CONSENT=True,
                   PASSWORD_HASHERS=['django.contrib.auth.hashers.MD5PasswordHasher'])
class ServiceConsentTests(TestCase):
    def setUp(self):
        self.client=APIClient()

    def signup(self, **changes):
        return self.client.post('/api/v1/auth/signup/',{'username':'consent_student','display_name':'학습자',
            'password':'quiet-lantern-48','age_over_14':True,**changes},format='json')

    def test_signup_requires_explicit_required_choices_and_optional_refusal_still_succeeds(self):
        rejected=self.signup()
        self.assertEqual(rejected.status_code,400)
        self.assertEqual(rejected.data['error']['code'],'SERVICE_CONSENT_REQUIRED')
        self.assertFalse(get_user_model().objects.exists())
        accepted=self.signup(consents=choices())
        self.assertEqual(accepted.status_code,201,accepted.data)
        user=get_user_model().objects.get()
        self.assertFalse(state(user)['needs_required_consent']); self.assertFalse(telemetry_allowed(user))
        self.assertEqual(AccountConsent.objects.filter(user=user).count(),3)
        profile=UserProfile.objects.get(user=user)
        self.assertIsNone(profile.ai_consented_at,'Signup must not imply third-party AI sharing consent')

    def test_unknown_legacy_accounts_default_to_no_optional_collection(self):
        user=get_user_model().objects.create_user(username='legacy_consent')
        self.assertFalse(telemetry_allowed(user)); self.assertTrue(state(user)['needs_required_consent'])
        self.client.force_authenticate(user)
        self.assertEqual(self.client.get('/api/v1/me/consents/').status_code,200)
        self.assertFalse(AccountConsent.objects.exists())

    def test_current_versions_boolean_types_and_required_refusal_are_checked(self):
        for kind,change in [('terms',{'accepted':False}),('privacy',{'version':'old'}),('telemetry',{'accepted':1})]:
            value=choices(); value[kind].update(change)
            self.assertIn(self.signup(consents=value).status_code,(400,409))
        self.assertFalse(AccountConsent.objects.exists()); self.assertFalse(get_user_model().objects.exists())

    def test_updates_are_account_owned_idempotent_and_withdrawal_removes_raw_rhythm_data(self):
        user=get_user_model().objects.create_user(username='chosen_consent')
        other=get_user_model().objects.create_user(username='other_consent')
        save_choices(user,choices(telemetry=True)); save_choices(user,choices(telemetry=True))
        self.assertEqual(AccountConsent.objects.filter(user=user).count(),3)
        self.assertTrue(telemetry_allowed(user)); self.assertFalse(telemetry_allowed(other))
        q=Question.objects.create()
        v=QuestionVersion.objects.create(question=q,version=1,metadata={},main_path='',scale_path='')
        f=FeatureAnalysis.objects.create(question_version=v,analysis_key='a'*64,schema_version='v1',extractor_version='v1',
            source_xml_sha256='0'*64,payload_sha256='0'*64,analysis_status='complete',config={},payload={})
        for owner in (user,other):
            RhythmPlay.objects.create(user=owner,client_play_id=uuid.uuid4(),question_version=v,feature_analysis=f,
                round_id='fixture',catalog_sha256='0'*64,payload_sha256='0'*64,payload={},result={})
        IdempotencyRecord.objects.create(user=user,method='POST',path='/api/v1/drills/rhythm/plays/',key=uuid.uuid4(),
            request_hash='0'*64,response_body={},response_status=201,location='')
        self.client.force_authenticate(user)
        response=self.client.put('/api/v1/me/consents/',{'telemetry':{'version':POLICIES['telemetry']['version'],'accepted':False}},format='json')
        self.assertEqual(response.status_code,200,response.data); self.assertFalse(telemetry_allowed(user))
        self.assertFalse(RhythmPlay.objects.filter(user=user).exists()); self.assertTrue(RhythmPlay.objects.filter(user=other).exists())
        self.assertFalse(IdempotencyRecord.objects.filter(user=user).exists())
        user_id=user.pk
        user.delete(); self.assertFalse(AccountConsent.objects.filter(user_id=user_id).exists())

    def test_requirements_are_public_but_receipts_and_writes_require_login(self):
        response=self.client.get('/api/v1/auth/consent-requirements/')
        self.assertEqual(response.status_code,200)
        self.assertEqual(len(response.data['items']),3)
        self.assertEqual(self.client.get('/api/v1/me/consents/').status_code,401)
        self.assertEqual(self.client.put('/api/v1/me/consents/',choices(),format='json').status_code,401)

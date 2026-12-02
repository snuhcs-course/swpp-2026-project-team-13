import uuid
from datetime import datetime, timedelta
from unittest.mock import patch
from zoneinfo import ZoneInfo
from django.contrib.auth import get_user_model
from django.test import TestCase, override_settings
from rest_framework.test import APIClient
from .ai_consent import VERSION, snapshot
from .errors import ContractError
from .grading import execute_job
from .models import Answer, Attempt, ExamRatingState, GradingJob, Question, QuestionVersion, SelfAssessmentRevision
from .views import new_job

ZONE = ZoneInfo('Asia/Seoul')


def load_tests(loader, suite, pattern):
    # The workflow already runs this module explicitly before the full bank and
    # auth suite. Include the new service contracts in that fast entry point.
    # Normal discovery supplies a pattern and discovers each module once itself.
    if pattern is None:
        from . import tests_attempt_lifecycle, tests_service_consents, tests_single_call
        for module in (tests_attempt_lifecycle, tests_service_consents, tests_single_call):
            suite.addTests(loader.loadTestsFromModule(module))
        # Run the three affected legacy regressions here too, before waiting
        # for full catalog/auth discovery. Normal discovery still runs all tests.
        for name in (
            'solfege.test_signup.SignupValidationTests.test_unsupported_media_type_and_method',
            'solfege.tests_level_test.LevelTestTests.test_high_scores_unlock_harder_stages_and_finish_places_once',
            'solfege.tests_practice.PracticeFlowTests.test_exam_and_legacy_requests_still_enqueue_ai',
        ):
            suite.addTests(loader.loadTestsFromName(name))
    return suite


class AccountFixture(TestCase):
    def setUp(self):
        self.user = get_user_model().objects.create_user(username='account-service-learner')
        self.other = get_user_model().objects.create_user(username='other-account-service-learner')
        self.client = APIClient(); self.client.force_authenticate(self.user)
        question = Question.objects.create()
        self.version = QuestionVersion.objects.create(question=question,version=1,metadata={},main_path='unused',scale_path='unused')

    def attempt(self, mode='exam', user=None, at=None):
        at = at or datetime(2026,12,1,10,tzinfo=ZONE)
        a = Attempt.objects.create(user=user or self.user,question_version=self.version,mode=mode,status='submitted',
            question_snapshot={'id':str(self.version.question_id),'title':'Test question','difficulty_score':7},
            playback_plan={},submitted_at=at)
        Attempt.objects.filter(pk=a.pk).update(created_at=at)
        answer = Answer.objects.create(attempt=a,client_answer_id=uuid.uuid4(),revision=1,image='unused.png',
            sheet_layout_id='staff-8bars-v1',sha256='0'*64,size_bytes=0)
        a.submitted_answer=answer; a.save(update_fields=['submitted_answer'])
        return a,answer

    def grade(self, attempt, answer, at, status='completed', consent=None):
        job=GradingJob.objects.create(attempt=attempt,answer=answer,status=status,score=80 if status=='completed' else None,
            grading_version='ai-melodic-v3',model='fixture',reasoning_effort='medium',prompt_version='fixture',prompt_text='fixture',
            consent_snapshot=consent or {})
        GradingJob.objects.filter(pk=job.pk).update(updated_at=at)
        attempt.current_job=job
        if status=='completed': attempt.exam_result_viewed_at=at
        attempt.save(update_fields=['current_job','exam_result_viewed_at']); job.refresh_from_db()
        return job


@override_settings(AI_ENFORCE_CONSENT=True)
class AIConsentTests(AccountFixture):
    path='/api/v1/me/ai-consent/'

    def accept(self):
        response=self.client.post(self.path,{'version':VERSION,'accepted':True},format='json')
        self.assertEqual(response.status_code,200,response.data)
        return response.data

    def test_consent_is_explicit_versioned_idempotent_and_account_owned(self):
        self.assertEqual(APIClient().get(self.path).status_code,401)
        self.assertFalse(self.client.get(self.path).data['accepted'])
        for body in ({'version':'old','accepted':True},{'version':VERSION,'accepted':False},
                     {'version':VERSION,'accepted':1},{'version':VERSION,'accepted':True,'extra':'x'}):
            self.assertEqual(self.client.post(self.path,body,format='json').status_code,400)
        first=self.accept(); self.assertIsNotNone(first['accepted_at']); self.assertEqual(first,self.accept())
        self.client.force_authenticate(self.other)
        self.assertFalse(self.client.get(self.path).data['accepted'])

    def test_no_job_is_created_until_consent_then_receipt_is_frozen(self):
        attempt,answer=self.attempt()
        with self.assertRaises(ContractError): new_job(attempt,answer)
        self.assertFalse(GradingJob.objects.exists())
        self.accept()
        job=new_job(attempt,answer)
        self.assertEqual(job.consent_snapshot,snapshot(self.user))
        self.assertEqual(job.consent_snapshot['user_id'],str(self.user.pk))

    @override_settings(OPENROUTER_API_KEY='test-only')
    def test_worker_never_reads_upload_or_calls_provider_without_owned_receipt(self):
        for receipt in ({},{'version':VERSION,'accepted':True,'accepted_at':'2026-12-01T01:00:00Z','user_id':str(self.other.pk)}):
            attempt,answer=self.attempt()
            job=self.grade(attempt,answer,datetime.now(ZONE),status='processing',consent=receipt)
            with patch('solfege.grading.subprocess.run') as provider:
                self.assertEqual(execute_job(job),1)
                provider.assert_not_called()
            job.refresh_from_db()
            self.assertEqual(job.failure['code'],'AI_CONSENT_REQUIRED')
            self.assertEqual(job.status,'failed')


class ActivityTests(AccountFixture):
    now=datetime(2026,12,1,10,tzinfo=ZONE)
    path='/api/v1/me/activity/'

    def test_unsubmitted_drafts_are_hidden_but_submitted_self_assessment_is_retained(self):
        for state in ('ready', 'in_progress'):
            draft,_ = self.attempt(mode='practice')
            Attempt.objects.filter(pk=draft.pk).update(status=state,submitted_at=None,submitted_answer=None)
        pending,_ = self.attempt(mode='practice')
        data = self.activity()
        self.assertEqual([row['id'] for row in data['records']], [str(pending.pk)])
        self.assertFalse(data['records'][0]['completed'])

    def activity(self, **query):
        with patch('solfege.activity.timezone.now',return_value=self.now):
            response=self.client.get(self.path,{'month':'2026-12',**query})
        self.assertEqual(response.status_code,200,response.data)
        return response.data

    def test_first_practice_completion_and_current_exam_job_are_the_only_completion_facts(self):
        before=datetime(2026,11,30,23,59,tzinfo=ZONE)
        a,_=self.attempt(mode='practice',at=before)
        SelfAssessmentRevision.objects.create(attempt=a,revision=1,completed=True,completed_at=before)
        SelfAssessmentRevision.objects.create(attempt=a,revision=2,completed=True,completed_at=self.now)
        exam,answer=self.attempt(); self.grade(exam,answer,self.now)
        # A superseded result must not count twice.
        self.grade(exam,answer,self.now+timedelta(minutes=1))
        stranger,answer=self.attempt(user=self.other); self.grade(stranger,answer,self.now)
        pending,answer=self.attempt(); self.grade(pending,answer,self.now,status='failed')
        unreviewed,_=self.attempt(mode='practice')
        SelfAssessmentRevision.objects.create(attempt=unreviewed,revision=1,completed=False)
        data=self.activity()
        self.assertEqual(data['monthly'],{'exam_count':1,'practice_count':0,'active_days':1})
        self.assertEqual(data['weekly'],{'exam_count':1,'practice_count':1,'active_days':2})
        self.assertEqual(data['week_start'],'2026-11-30'); self.assertEqual(data['week_end'],'2026-12-06')
        self.assertEqual(len(data['records']),2)
        self.assertNotIn(str(pending.pk),{r['id'] for r in data['records']},'Unresolved Exam stays outside history')
        self.assertNotIn(str(stranger.pk),{r['id'] for r in data['records']})
        self.assertEqual(next(r for r in data['records'] if r['id']==str(exam.pk))['question_id'],str(self.version.question_id))

    def test_month_and_week_have_exclusive_upper_boundaries(self):
        for at in (datetime(2026,12,1,tzinfo=ZONE),datetime(2027,1,1,tzinfo=ZONE)):
            a,answer=self.attempt(at=at); self.grade(a,answer,at)
        data=self.activity()
        self.assertEqual(data['monthly']['exam_count'],1)
        self.assertEqual(data['weekly']['exam_count'],1)
        self.assertEqual(data['count'],1)

    def test_pagination_validation_and_rating_source(self):
        ExamRatingState.objects.create(user=self.user,rating=23.5)
        for _ in range(51): self.attempt(mode='practice')
        first=self.activity(); second=self.activity(page='2')
        self.assertEqual(first['rating'],23.5)
        self.assertEqual(len(first['records']),50); self.assertTrue(first['has_next'])
        self.assertEqual(len(second['records']),1); self.assertFalse(second['has_next'])
        self.assertFalse({r['id'] for r in first['records']}&{r['id'] for r in second['records']})
        for query in ({'month':'2026-13'},{'page':'0'},{'page':'01'},{'page':'3'}):
            self.assertEqual(self.client.get(self.path,query).status_code,400)
        self.assertEqual(APIClient().get(self.path).status_code,401)


class BetaRetentionTests(AccountFixture):
    def test_no_data_is_deleted_before_deadline_or_without_final_policy(self):
        from .retention import DELETE_AFTER, purge_beta_accounts
        with patch('solfege.retention.policy_ready',return_value=True):
            result=purge_beta_accounts(dry_run=False,now=DELETE_AFTER-timedelta(seconds=1))
        self.assertFalse(result['due']); self.assertEqual(result['deleted'],0)
        with patch('solfege.retention.policy_ready',return_value=False):
            result=purge_beta_accounts(dry_run=False,now=DELETE_AFTER)
        self.assertFalse(result['policy_ready']); self.assertEqual(result['deleted'],0)
        self.assertTrue(get_user_model().objects.filter(pk=self.user.pk).exists())

    def test_preview_is_read_only_and_due_purge_preserves_admin_and_question_content(self):
        from .retention import BETA_END, DELETE_AFTER, purge_beta_accounts
        a,answer=self.attempt(); self.grade(a,answer,DELETE_AFTER)
        admin=get_user_model().objects.create_user(username='beta-operator',is_staff=True)
        later=get_user_model().objects.create_user(username='later-release-learner',date_joined=BETA_END+timedelta(days=1))
        with patch('solfege.retention.policy_ready',return_value=True):
            preview=purge_beta_accounts(now=DELETE_AFTER)
            self.assertEqual(preview['count'],2); self.assertEqual(preview['deleted'],0)
            result=purge_beta_accounts(dry_run=False,now=DELETE_AFTER)
        self.assertEqual(result['deleted'],2)
        self.assertTrue(get_user_model().objects.filter(pk=admin.pk).exists())
        self.assertTrue(get_user_model().objects.filter(pk=later.pk).exists())
        self.assertTrue(QuestionVersion.objects.filter(pk=self.version.pk).exists())
        self.assertFalse(Answer.objects.exists()); self.assertFalse(GradingJob.objects.exists())

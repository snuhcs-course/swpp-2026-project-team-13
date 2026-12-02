import importlib
import tempfile
import uuid
from django.apps import apps
from django.contrib.auth import get_user_model
from django.core.files.base import ContentFile
from django.core.files.storage import default_storage
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient
from .exam_rating import active_exam
from .models import Answer, Attempt, ExamRatingState, GradingJob, Question, QuestionVersion, SelfAssessmentRevision, IdempotencyRecord


class AttemptLifecycleTests(TestCase):
    def setUp(self):
        self.user=get_user_model().objects.create_user(username='lifecycle-learner')
        self.other=get_user_model().objects.create_user(username='lifecycle-other')
        self.client=APIClient(); self.client.force_authenticate(self.user)
        q=Question.objects.create()
        self.version=QuestionVersion.objects.create(question=q,version=1,metadata={},main_path='',scale_path='')
        self.media=tempfile.TemporaryDirectory()
        self.override=override_settings(MEDIA_ROOT=self.media.name); self.override.enable()
        self.addCleanup(self.media.cleanup); self.addCleanup(self.override.disable)

    def attempt(self, mode='exam', status='submitted', user=None):
        from django.utils import timezone
        a=Attempt.objects.create(user=user or self.user,question_version=self.version,mode=mode,status=status,
            question_snapshot={'id':str(self.version.question_id),'title':'A problem'},playback_plan={},
            submitted_at=timezone.now() if status=='submitted' else None,
            exam_rating_snapshot={'difficulty_score':10} if mode=='exam' else None)
        answer=Answer.objects.create(attempt=a,client_answer_id=uuid.uuid4(),revision=1,
            image=ContentFile(b'handwriting',name=str(uuid.uuid4())+'.png'),sheet_layout_id='fixture',sha256='0'*64,size_bytes=11)
        a.submitted_answer=answer if status=='submitted' else None
        a.save(update_fields=['submitted_answer'])
        return a, answer

    def completed_exam(self):
        a,answer=self.attempt()
        job=GradingJob.objects.create(attempt=a,answer=answer,status='completed',score=90,
            grading_version='ai-melodic-v4',model='fixture',reasoning_effort='none',prompt_version='fixture',prompt_text='fixture',
            feedback={'summary':'짧은 코칭','recommendations':[]})
        a.current_job=job; a.save(update_fields=['current_job'])
        return a,job

    def test_explicit_discard_removes_only_unfinished_practice_and_its_image(self):
        for status in ('ready','in_progress','submitted'):
            a,answer=self.attempt(mode='practice',status=status)
            SelfAssessmentRevision.objects.create(attempt=a,revision=1,completed=False)
            IdempotencyRecord.objects.create(user=self.user,method='PUT',path=f'/api/v1/attempts/{a.id}/self-assessment/',
                key=uuid.uuid4(),request_hash='0'*64,response_body={'errors':[]},response_status=200,location='')
            name=answer.image.name
            with self.captureOnCommitCallbacks(execute=True):
                response=self.client.delete(f'/api/v1/attempts/{a.id}/')
            self.assertEqual(response.status_code,204)
            self.assertFalse(Attempt.objects.filter(pk=a.id).exists())
            self.assertFalse(IdempotencyRecord.objects.filter(user=self.user,path__startswith=f'/api/v1/attempts/{a.id}/').exists())
            self.assertFalse(default_storage.exists(name))
            self.assertEqual(self.client.delete(f'/api/v1/attempts/{a.id}/').status_code,204)
            self.assertEqual(self.client.get(f'/api/v1/attempts/{a.id}/').status_code,404)

    def test_discard_protects_completed_practice_exam_and_other_accounts(self):
        completed,_=self.attempt(mode='practice')
        SelfAssessmentRevision.objects.create(attempt=completed,revision=1,completed=True,completed_at=timezone.now())
        exam,_=self.attempt(status='in_progress')
        other,_=self.attempt(mode='practice',user=self.other)
        self.assertEqual(self.client.delete(f'/api/v1/attempts/{completed.id}/').status_code,409)
        self.assertEqual(self.client.delete(f'/api/v1/attempts/{exam.id}/').status_code,409)
        self.assertEqual(self.client.delete(f'/api/v1/attempts/{other.id}/').status_code,204)
        self.assertEqual(Attempt.objects.count(),3)

    def test_unseen_completed_exam_stays_active_and_only_explicit_view_adds_history(self):
        a,job=self.completed_exam()
        state=ExamRatingState.objects.create(user=self.user,rating=13,completed=1)
        self.assertEqual(active_exam(self.user).id,a.id)
        # Merely polling/fetching a result must not count as seeing it.
        self.assertEqual(self.client.get(f'/api/v1/attempts/{a.id}/result/').status_code,200)
        self.assertEqual(self.client.get('/api/v1/me/activity/').data['records'],[])
        progress=self.client.get('/api/v1/exam/progress/').data
        self.assertTrue(progress['requires_attention']); self.assertEqual(progress['grading_status'],'completed')
        path=f'/api/v1/attempts/{a.id}/result-viewed/'
        viewed=self.client.post(path,{'job_id':str(job.id)},format='json')
        self.assertEqual(viewed.status_code,200,viewed.data)
        self.assertEqual(self.client.post(path,{'job_id':str(job.id)},format='json').data,viewed.data)
        self.assertIsNone(active_exam(self.user))
        self.assertEqual([r['id'] for r in self.client.get('/api/v1/me/activity/').data['records']],[str(a.id)])
        state.refresh_from_db(); self.assertEqual((state.rating,state.completed),(13,1))

    def test_view_acknowledgement_is_owned_current_and_never_for_pending_grading(self):
        a,job=self.completed_exam()
        path=f'/api/v1/attempts/{a.id}/result-viewed/'
        self.assertEqual(self.client.post(path,{'job_id':str(uuid.uuid4())},format='json').status_code,409)
        job.status='processing'; job.save(update_fields=['status'])
        self.assertEqual(self.client.post(path,{'job_id':str(job.id)},format='json').status_code,409)
        self.client.force_authenticate(self.other)
        self.assertEqual(self.client.post(path,{'job_id':str(job.id)},format='json').status_code,404)
        a.refresh_from_db(); self.assertIsNone(a.exam_result_viewed_at)

    def test_completed_level_test_does_not_block_the_next_stage(self):
        a,job=self.completed_exam()
        # reserve() stores stage metadata, not a boolean marker.
        a.exam_rating_snapshot={'level_test':{'version':'level-test-1','stage':1,'tier':'easy'}}
        a.save(update_fields=['exam_rating_snapshot'])
        self.assertIsNone(active_exam(self.user))
        for status in ('queued','processing','failed'):
            with self.subTest(status=status):
                job.status=status; job.save(update_fields=['status'])
                self.assertEqual(active_exam(self.user).id,a.id)

    @override_settings(AI_ENFORCE_CONSENT=False)
    def test_a_new_grading_job_cannot_inherit_an_old_result_acknowledgement(self):
        from django.utils import timezone
        from .views import new_job
        a,old=self.completed_exam()
        a.exam_result_viewed_at=timezone.now(); a.save(update_fields=['exam_result_viewed_at'])
        new_job(a,old.answer); a.save(update_fields=['current_job'])
        a.refresh_from_db()
        self.assertIsNone(a.exam_result_viewed_at)
        self.assertEqual(active_exam(self.user).id,a.id)

    def test_migration_preserves_legacy_completed_history_without_marking_pending_exams(self):
        a,_=self.completed_exam()
        pending,_=self.attempt(status='in_progress')
        module=importlib.import_module('solfege.migrations.0014_exam_result_view_and_account_consent')
        module.preserve_existing_completed_results(apps,None)
        a.refresh_from_db(); pending.refresh_from_db()
        self.assertIsNotNone(a.exam_result_viewed_at); self.assertIsNone(pending.exam_result_viewed_at)

import copy
import json
import subprocess
import tempfile
import uuid
import zipfile
from pathlib import Path
from unittest.mock import patch
from django.contrib.auth import get_user_model
from django.core.files.base import ContentFile
from django.test import TestCase, override_settings
from .grading import execute_job
from .models import Answer, Attempt, Question, QuestionVersion
from .views import new_job


LAYOUT={'logical_width':1000,'logical_height':600,'systems':[
    {'first_measure':1,'last_measure':4,'barline_x':[0,250,500,750,1000],'staff_line_y':[100,110,120,130,140]},
    {'first_measure':5,'last_measure':8,'barline_x':[0,250,500,750,1000],'staff_line_y':[350,360,370,380,390]}]}


def coach():
    return {'headline':'2·6마디의 같은 리듬을 다르게 적었어요.','detail':'두 마디를 나란히 확인해 보세요.',
            'kind':'comparison','scope':'current','history_used':False,
            'evidence':[{'measure':2,'reason':'부점 누락'},{'measure':6,'reason':'동일 리듬은 정확'}],
            'history_evidence_ids':[],'evidence_warning':[]}


@override_settings(OPENROUTER_API_KEY='test-only-not-used',AI_ENFORCE_CONSENT=False)
class SingleCallGradingTests(TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory(); self.addCleanup(self.temp.cleanup)
        root=Path(self.temp.name)
        self.override=override_settings(CONTENT_ROOT=root,MEDIA_ROOT=root/'uploads')
        self.override.enable(); self.addCleanup(self.override.disable)
        with zipfile.ZipFile(root/'main.mxl','w') as z: z.writestr('score.xml','<score-partwise/>')
        user=get_user_model().objects.create_user(username='single-call-learner')
        q=Question.objects.create()
        v=QuestionVersion.objects.create(question=q,version=1,metadata={},main_path='main.mxl',scale_path='')
        self.attempt=Attempt.objects.create(user=user,question_version=v,mode='exam',status='submitted',
            grading_version='ai-melodic-v4',question_snapshot={'sheet_layout':LAYOUT},playback_plan={})
        answer=Answer.objects.create(attempt=self.attempt,client_answer_id=uuid.uuid4(),revision=1,
            image=ContentFile(b'actual handwriting image',name='answer.png'),sheet_layout_id='fixture',sha256='0'*64,size_bytes=24)
        self.job=new_job(self.attempt,answer)
        self.job.status='processing'; self.job.save(update_fields=['status'])
        self.attempt.submitted_answer=answer; self.attempt.save(update_fields=['current_job','submitted_answer'])

    def raw(self):
        return {'status':'completed','recognized_musicxml':'<score-partwise/>','score':80,
                'pitch_accuracy':100,'rhythm_accuracy':60,
                'feedback':{'summary':'A long grading description. '*30,'recommendations':['Do more exercises.'],'coach':coach()},
                'annotations':[{'type':'rhythm_error','measure':2,'note_index':1,'end_note_index':None,'message':'부점 누락'}]}

    def run_response(self, value):
        response={'response':{'id':'one-provider-request','usage':{'cost':0.01},
            'choices':[{'finish_reason':'stop','message':{'content':json.dumps(value)}}]}}
        with patch('solfege.grading.subprocess.run',return_value=subprocess.CompletedProcess([],0,json.dumps(response),'')) as provider:
            self.assertEqual(execute_job(self.job),1)
        self.assertEqual(provider.call_count,1)
        self.job.refresh_from_db()
        return json.loads(provider.call_args.kwargs['input'])['payload']

    def test_one_image_aware_call_produces_grade_and_preferred_short_coaching(self):
        payload=self.run_response(self.raw())
        self.assertEqual(self.job.status,'completed'); self.assertEqual(self.job.score,80)
        self.assertEqual(self.job.feedback['coach']['headline'],coach()['headline'])
        self.assertLess(len(self.job.feedback['summary']),141)
        self.assertEqual(self.job.feedback['recommendations'],[])
        self.assertTrue(any(x['type']=='image_url' for x in payload['messages'][1]['content']))
        self.assertEqual(self.job.coaching['provider_calls'],1)
        self.assertNotIn('usage',self.job.coaching,'The same request cost must not be counted twice')
        self.assertEqual(self.job.usage['cost'],0.01)

    def test_missing_or_bad_coaching_keeps_valid_grade_without_a_second_call(self):
        value=self.raw(); value['feedback']=None
        self.run_response(value)
        self.assertEqual(self.job.status,'completed'); self.assertEqual(self.job.score,80)
        self.assertEqual(self.job.coaching['status'],'fallback')
        self.assertLess(len(self.job.feedback['summary']),80)

    def test_perfect_answer_is_brief_even_if_model_produces_a_verbose_explanation(self):
        value=self.raw(); value.update(score=100,pitch_accuracy=100,rhythm_accuracy=100,annotations=[])
        value['feedback']['coach']['headline']='모든 음표와 리듬을 설명하는 문장입니다. '*20
        self.run_response(value)
        self.assertEqual(self.job.feedback['coach']['headline'],'이번에 따로 짚을 오류는 없어요.')
        self.assertEqual(self.job.feedback['coach']['detail'],'')

    def test_history_context_excludes_prior_scores_difficulty_and_ratings(self):
        self.job.coaching['history']={'available':True,'records':[
            {'job_id':str(uuid.uuid4()),'score':30,'difficulty':50,'error_counts':{'rhythm_error':2}} for _ in range(10)]}
        self.job.save(update_fields=['coaching'])
        payload=self.run_response(self.raw())
        text=payload['messages'][1]['content'][2]['text']
        context=json.loads(text)['coaching_context']['history']
        self.assertEqual(len(context['records']),8)
        self.assertTrue(all(set(r)=={'job_id','error_counts'} for r in context['records']))

    def test_invalid_numeric_grade_still_fails_and_is_not_silently_replaced(self):
        value=self.raw(); value['score']='80'
        self.run_response(value)
        self.assertEqual(self.job.status,'failed'); self.assertIsNone(self.job.score)

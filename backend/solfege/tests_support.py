import uuid
from datetime import timedelta
from django.contrib.auth import get_user_model
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient
from .models import SupportMessage
from .support import purge_support_messages


class SupportMessageTests(TestCase):
    path = '/api/v1/support/messages/'

    def setUp(self):
        self.client = APIClient()
        self.user = get_user_model().objects.create_user(username='support-learner')

    def send(self, payload=None, key=None, **headers):
        return self.client.post(self.path, payload if payload is not None else {'title':'문제 제목', 'body':'문제 설명'},
                                format='json', HTTP_IDEMPOTENCY_KEY=str(key or uuid.uuid4()), **headers)

    def test_anonymous_submission_and_identical_retry_create_one_receipt(self):
        key = uuid.uuid4()
        first = self.send({'title':'  제목  ', 'body':'  본문\n상세 내용  '}, key)
        self.assertEqual(first.status_code, 201, first.data)
        self.assertEqual(self.send({'title':'제목', 'body':'본문\n상세 내용'}, key).data, first.data)
        self.assertEqual(set(first.data), {'id','created_at'})
        saved = SupportMessage.objects.get()
        self.assertIsNone(saved.user_id)
        self.assertEqual(saved.body, '본문\n상세 내용')
        self.assertEqual(self.send({'title':'다른 제목', 'body':'다른 본문'}, key).status_code, 409)
        self.assertEqual(SupportMessage.objects.count(), 1)

    def test_account_is_owned_and_deletion_removes_its_messages(self):
        self.client.force_authenticate(self.user)
        key = uuid.uuid4()
        self.assertEqual(self.send(key=key).status_code, 201)
        self.assertEqual(SupportMessage.objects.get().user_id, self.user.pk)
        self.client.force_authenticate(None)
        conflict = self.send(key=key)
        self.assertEqual(conflict.status_code, 409)
        self.assertNotIn('문제 설명', str(conflict.data))
        self.user.delete()
        self.assertFalse(SupportMessage.objects.exists())

    def test_invalid_inputs_and_tokens_are_rejected_without_saving(self):
        for payload in ({}, {'title':'x', 'body':'x', 'extra':1}, {'title':' ', 'body':'x'},
                        {'title':'x\ny','body':'x'}, {'title':'x','body':'\0'},
                        {'title':'x'*121,'body':'x'}, {'title':'x','body':'x'*4001}):
            self.assertEqual(self.send(payload).status_code, 400)
        self.assertEqual(self.send(HTTP_AUTHORIZATION='Bearer invalid').status_code, 401)
        self.assertEqual(self.client.get(self.path).status_code, 405)
        self.assertFalse(SupportMessage.objects.exists())

    def test_network_limit_does_not_count_retries_and_raw_body_is_bounded(self):
        key = uuid.uuid4()
        self.assertEqual(self.send(key=key).status_code, 201)
        for _ in range(29):
            self.assertEqual(self.send().status_code, 201)
        self.assertEqual(self.send(key=key).status_code, 201)
        limited = self.send()
        self.assertEqual(limited.status_code, 429)
        self.assertIn('Retry-After', limited)
        response = self.client.post(self.path, 'x'*32769, content_type='application/json')
        self.assertEqual(response.status_code, 413)
        self.assertEqual(SupportMessage.objects.count(), 30)

    def test_retention_deletes_only_messages_older_than_ninety_days(self):
        old = SupportMessage.objects.create(id=uuid.uuid4(),title='old',body='old')
        recent = SupportMessage.objects.create(id=uuid.uuid4(),title='recent',body='recent')
        now = timezone.now()
        SupportMessage.objects.filter(pk=old.pk).update(created_at=now-timedelta(days=90,seconds=1))
        SupportMessage.objects.filter(pk=recent.pk).update(created_at=now-timedelta(days=90))
        self.assertEqual(purge_support_messages(now=now), 1)
        self.assertTrue(SupportMessage.objects.filter(pk=recent.pk).exists())

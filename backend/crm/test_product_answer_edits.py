from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
from unittest import skipUnless
from unittest.mock import patch

from django.contrib.auth.models import User
from django.db import connection, connections, close_old_connections
from django.db.migrations.executor import MigrationExecutor
from django.test import TestCase, TransactionTestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from .models import Doctor, ProductManager, ProductQuestion, Representative, VisitReport


class AnswerFixture:
    def setUp(self):
        self.rep_user = User.objects.create_user('sender', first_name='Original', last_name='Sender')
        self.rep = Representative.objects.create(user=self.rep_user)
        self.pm_user = User.objects.create_user('pm')
        self.pm = ProductManager.objects.create(user=self.pm_user)
        self.other_user = User.objects.create_user('other')
        self.other = Representative.objects.create(user=self.other_user)
        self.doctor = Doctor.objects.create(name='Doctor', representative=self.rep)
        self.report = VisitReport.objects.create(doctor=self.doctor, representative=self.rep, visit_date=timezone.localdate(), report='Report')
        self.question = ProductQuestion.objects.create(report=self.report, asking_representative=self.rep, assigned_product_manager=self.pm, question_text='Original question')
        self.url = f'/api/product-questions/{self.question.pk}/'
        self.client = APIClient()
        self.client.force_authenticate(self.pm_user)

    def save(self, **data):
        return self.client.patch(self.url, data, format='json')


@override_settings(ALLOWED_HOSTS=['testserver'])
class AnswerEditTests(AnswerFixture, TestCase):
    def test_edit_preserves_original_and_does_not_notify(self):
        first = self.save(answer_text='First').data
        with patch('crm.views.create_notification_if_missing') as notify:
            edited = self.save(answer_text='Updated', answer_version=first['answer_version'])
            self.assertEqual(edited.status_code, 200)
            notify.assert_not_called()
        self.assertEqual(edited.data['answered_at'], first['answered_at'])
        self.assertEqual(edited.data['question_text'], 'Original question')
        self.assertEqual(edited.data['asking_representative'], self.rep.pk)
        self.assertEqual(edited.data['answer_editor'], self.pm_user.pk)
        self.assertIsNotNone(edited.data['answer_edited_at'])
        self.client.force_authenticate(self.rep_user)
        self.assertEqual(self.client.get(self.url).data['answer_text'], 'Updated')

    def test_permissions_and_immutable_fields(self):
        self.client.force_authenticate(self.rep_user)
        self.assertEqual(self.save(answer_text='Denied').status_code, 403)
        self.client.force_authenticate(self.other_user)
        self.assertEqual(self.client.get(self.url).status_code, 404)
        other_pm = User.objects.create_user('other-pm')
        ProductManager.objects.create(user=other_pm)
        self.client.force_authenticate(other_pm)
        self.assertEqual(self.save(answer_text='Denied').status_code, 404)
        self.client.force_authenticate(self.pm_user)
        for field in ['question_text', 'report', 'asking_representative', 'answered_at', 'answer_editor']:
            self.assertEqual(self.save(answer_text='Denied', **{field: 1}).status_code, 400)

    def test_stale_and_invalid_requests_preserve_answer(self):
        self.save(answer_text='First')
        self.assertEqual(self.save(answer_text='Stale', answer_version=0).status_code, 409)
        self.assertEqual(self.save(answer_text='No version').status_code, 400)
        self.assertEqual(self.save(answer_text=' ', answer_version=1).status_code, 400)
        self.assertEqual(self.save(answer_version=1).status_code, 400)
        self.question.refresh_from_db()
        self.assertEqual(self.question.answer_text, 'First')

    def test_legacy_answer_can_be_edited_without_fabricated_metadata(self):
        self.question.answer_text = 'Legacy'
        self.question.status = 'answered'
        self.question.save()
        response = self.save(answer_text='Edited legacy', answer_version=0)
        self.assertEqual(response.status_code, 200)
        self.assertIsNone(response.data['answered_at'])

    def test_sender_and_scope_survive_reassignment(self):
        self.doctor.representative = self.other
        self.doctor.save()
        response = self.client.get(self.url)
        self.assertEqual(response.data['asking_representative_name'], 'Original Sender')
        self.client.force_authenticate(self.rep_user)
        self.assertEqual(self.client.get(self.url).status_code, 200)
        self.client.force_authenticate(self.other_user)
        self.assertEqual(self.client.get(self.url).status_code, 404)

    def test_notification_failure_rolls_back_first_answer(self):
        with patch('crm.views.create_notification_if_missing', side_effect=RuntimeError('failed')):
            with self.assertRaises(RuntimeError):
                self.save(answer_text='Not committed')
        self.question.refresh_from_db()
        self.assertIsNone(self.question.answer_text)
        self.assertEqual(self.question.answer_version, 0)

    def test_new_question_notification_uses_recorded_sender(self):
        self.client.force_authenticate(self.rep_user)
        with patch('crm.views.create_notification_if_missing') as notify:
            response = self.client.post('/api/product-questions/', {
                'report': self.report.pk, 'assigned_product_manager': self.pm.pk,
                'question_text': 'New question',
            }, format='json')
        self.assertEqual(response.status_code, 201)
        self.assertIn('Original Sender', notify.call_args.kwargs['message'])
        self.assertEqual(notify.call_args.kwargs['product_manager'], self.pm)

    def test_report_retrieval_contains_updated_answer_and_metadata(self):
        self.save(answer_text='First')
        self.save(answer_text='Revised', answer_version=1)
        self.client.force_authenticate(self.rep_user)
        response = self.client.get(f'/api/reports/{self.report.pk}/')
        self.assertEqual(response.status_code, 200)
        answer = response.data['product_questions'][0]
        self.assertEqual(answer['answer_text'], 'Revised')
        self.assertIsNotNone(answer['answer_edited_at'])

    def test_missing_display_name_uses_recorded_username(self):
        self.rep_user.first_name = ''
        self.rep_user.last_name = ''
        self.rep_user.save()
        self.assertEqual(self.client.get(self.url).data['asking_representative_name'], 'sender')


@skipUnless(connection.vendor == 'postgresql', 'Requires disposable PostgreSQL')
@override_settings(ALLOWED_HOSTS=['testserver'])
class AnswerConcurrencyTests(AnswerFixture, TransactionTestCase):
    def test_old_release_can_create_and_answer_after_schema_first_migration(self):
        # Use the exact historical model: INSERT omits all three new columns.
        old_apps = MigrationExecutor(connection).loader.project_state(
            [('crm', '0021_report_evaluation_celebration')]
        ).apps
        OldQuestion = old_apps.get_model('crm', 'ProductQuestion')
        old = OldQuestion.objects.create(
            report_id=self.report.pk, asking_representative_id=self.rep.pk,
            assigned_product_manager_id=self.pm.pk, question_text='Old release question',
        )
        old.answer_text = 'Old release answer'
        old.status = 'answered'
        old.answered_at = timezone.now()
        old.save()
        current = ProductQuestion.objects.get(pk=old.pk)
        self.assertEqual(current.answer_version, 0)
        self.assertIsNone(current.answer_editor_id)
        self.assertIsNone(current.answer_edited_at)
        self.assertEqual(current.answer_text, 'Old release answer')

    def test_simultaneous_edits_only_one_wins(self):
        self.save(answer_text='First')
        self._race(1)

    def test_simultaneous_first_answers_only_one_wins(self):
        self._race(0)

    def _race(self, version):
        barrier = Barrier(2)

        def edit(text):
            close_old_connections()
            try:
                client = APIClient()
                client.force_authenticate(User.objects.get(pk=self.pm_user.pk))
                barrier.wait(timeout=10)
                response = client.patch(self.url, {'answer_text': text, 'answer_version': version}, format='json')
                return response.status_code
            finally:
                connections.close_all()

        with ThreadPoolExecutor(max_workers=2) as pool:
            statuses = list(pool.map(edit, ['A', 'B']))
        self.assertEqual(sorted(statuses), [200, 409])
        self.question.refresh_from_db()
        self.assertEqual(self.question.answer_version, version + 1)

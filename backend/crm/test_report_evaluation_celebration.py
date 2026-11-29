from datetime import date
from unittest import skipUnless

from django.db import connection
from django.db.utils import NotSupportedError
from django.urls import reverse
from django.utils import timezone
from rest_framework import status

from .models import Doctor, ReportCelebration, VisitReport, VisitReportUserState
from .tests import CRMAPITestCase
from .views import _manager_report_queryset


class ReportEvaluationTests(CRMAPITestCase):
    def setUp(self):
        self.report = VisitReport.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            visit_date=date(2026, 11, 10),
            report="Evaluation target",
        )

    def evaluation_url(self, report=None):
        return reverse("report-evaluation", args=[(report or self.report).pk])

    def detail_url(self, report=None):
        return reverse("report-detail", args=[(report or self.report).pk])

    def test_general_manager_can_set_update_and_clear_evaluation(self):
        self.authenticate(self.general_user)

        initial = self.client.get(self.evaluation_url())
        self.assertEqual(initial.status_code, status.HTTP_200_OK)
        self.assertIsNone(initial.data["evaluation_rating"])
        self.assertIsNone(initial.data["evaluation_evaluated_at"])

        created = self.client.patch(
            self.evaluation_url(), {"rating": 5}, format="json"
        )
        self.assertEqual(created.status_code, status.HTTP_200_OK)
        self.report.refresh_from_db()
        self.assertEqual(self.report.evaluation_rating, 5)
        self.assertEqual(self.report.evaluation_evaluator, self.general_user)
        self.assertIsNotNone(self.report.evaluation_evaluated_at)

        updated = self.client.patch(
            self.evaluation_url(), {"rating": 2}, format="json"
        )
        self.assertEqual(updated.status_code, status.HTTP_200_OK)
        self.report.refresh_from_db()
        self.assertEqual(self.report.evaluation_rating, 2)
        self.assertEqual(self.report.evaluation_evaluator, self.general_user)

        cleared = self.client.patch(
            self.evaluation_url(), {"rating": None}, format="json"
        )
        self.assertEqual(cleared.status_code, status.HTTP_200_OK)
        self.report.refresh_from_db()
        self.assertIsNone(self.report.evaluation_rating)
        self.assertIsNone(self.report.evaluation_evaluator)
        self.assertIsNone(self.report.evaluation_evaluated_at)

    def test_general_manager_can_evaluate_doctor_and_pharmacy_reports(self):
        pharmacy_report = VisitReport.objects.create(
            pharmacy=self.pharmacy,
            representative=self.rep,
            visit_date=date(2026, 11, 11),
            report="Pharmacy evaluation target",
        )
        self.authenticate(self.general_user)

        for report, rating in ((self.report, 5), (pharmacy_report, 4)):
            response = self.client.patch(
                self.evaluation_url(report), {"rating": rating}, format="json"
            )
            self.assertEqual(response.status_code, status.HTTP_200_OK)
            report.refresh_from_db()
            self.assertEqual(report.evaluation_rating, rating)
            self.assertEqual(report.evaluation_evaluator, self.general_user)

    def test_rating_validation_and_role_enforcement(self):
        self.authenticate(self.general_user)
        for invalid in (0, 6, "3", True):
            response = self.client.patch(
                self.evaluation_url(), {"rating": invalid}, format="json"
            )
            self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        missing = self.client.patch(self.evaluation_url(), {}, format="json")
        self.assertEqual(missing.status_code, status.HTTP_400_BAD_REQUEST)

        for user in (self.manager_user, self.rep_user):
            self.authenticate(user)
            denied = self.client.patch(
                self.evaluation_url(), {"rating": 4}, format="json"
            )
            self.assertEqual(denied.status_code, status.HTTP_403_FORBIDDEN)

    def test_owner_can_see_evaluation_but_other_representative_cannot(self):
        self.authenticate(self.general_user)
        self.client.patch(self.evaluation_url(), {"rating": 4}, format="json")

        self.authenticate(self.rep_user)
        visible = self.client.get(self.detail_url())
        self.assertEqual(visible.status_code, status.HTTP_200_OK)
        self.assertEqual(visible.data["evaluation_rating"], 4)
        self.assertEqual(
            visible.data["evaluation_evaluator_name"],
            self.general_user.get_username(),
        )

        self.authenticate(self.other_rep_user)
        hidden = self.client.get(self.detail_url())
        self.assertEqual(hidden.status_code, status.HTTP_404_NOT_FOUND)
        evaluation_hidden = self.client.get(self.evaluation_url())
        self.assertEqual(evaluation_hidden.status_code, status.HTTP_404_NOT_FOUND)

    def test_evaluation_does_not_change_report_state_or_aggregation_fields(self):
        state = VisitReportUserState.objects.create(
            report=self.report,
            user=self.general_user,
            is_read=True,
            is_bookmarked=True,
        )
        self.authenticate(self.general_user)
        self.client.patch(self.evaluation_url(), {"rating": 3}, format="json")
        state.refresh_from_db()
        self.assertTrue(state.is_read)
        self.assertTrue(state.is_bookmarked)
        self.report.refresh_from_db()
        self.assertEqual(self.report.visit_date, date(2026, 11, 10))
        self.assertEqual(self.report.representative_id, self.rep.pk)

    def test_evaluation_lock_query_does_not_lock_nullable_customer_joins(self):
        related = _manager_report_queryset(self.general_user)
        locked = _manager_report_queryset(self.general_user, with_related=False)

        self.assertTrue(related.query.select_related)
        self.assertFalse(locked.query.select_related)

    @skipUnless(connection.vendor == "postgresql", "PostgreSQL locking regression")
    def test_postgresql_reproduces_nullable_join_locking_failure(self):
        with self.assertRaisesMessage(
            NotSupportedError,
            "nullable side of an outer join",
        ):
            list(_manager_report_queryset(self.general_user).select_for_update())


class ReportCelebrationTests(CRMAPITestCase):
    def setUp(self):
        self.report = VisitReport.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            visit_date=date(2026, 11, 11),
            report="Excellent customer discussion",
        )

    def send_url(self, report=None):
        return reverse("report-celebrate", args=[(report or self.report).pk])

    def pending_url(self):
        return reverse("pending-report-celebrations")

    def acknowledge_url(self, event):
        return reverse("report-celebration-acknowledge", args=[event.pk])

    def test_send_is_general_manager_only_and_idempotent(self):
        self.authenticate(self.rep_user)
        denied = self.client.post(
            self.send_url(), {"idempotency_key": "rep-cannot-send"}, format="json"
        )
        self.assertEqual(denied.status_code, status.HTTP_403_FORBIDDEN)

        self.authenticate(self.general_user)
        missing_key = self.client.post(self.send_url(), {}, format="json")
        self.assertEqual(missing_key.status_code, status.HTTP_400_BAD_REQUEST)
        first = self.client.post(
            self.send_url(), {"idempotency_key": "celebration-one"}, format="json"
        )
        self.assertEqual(first.status_code, status.HTTP_201_CREATED)
        self.assertEqual(first.data["recipient_representative"], self.rep.pk)
        self.assertEqual(first.data["report_id"], self.report.pk)
        self.assertEqual(ReportCelebration.objects.count(), 1)

        repeated = self.client.post(
            self.send_url(), {"idempotency_key": "different-retry-key"}, format="json"
        )
        self.assertEqual(repeated.status_code, status.HTTP_200_OK)
        self.assertEqual(repeated.data["id"], first.data["id"])
        self.assertEqual(ReportCelebration.objects.count(), 1)

        other_report = VisitReport.objects.create(
            pharmacy=self.pharmacy,
            representative=self.rep,
            visit_date=date(2026, 11, 12),
            report="Another report",
        )
        conflict = self.client.post(
            self.send_url(other_report),
            {"idempotency_key": "celebration-one"},
            format="json",
        )
        self.assertEqual(conflict.status_code, status.HTTP_409_CONFLICT)

    def test_general_manager_can_send_doctor_and_pharmacy_celebrations(self):
        pharmacy_report = VisitReport.objects.create(
            pharmacy=self.pharmacy,
            representative=self.rep,
            visit_date=date(2026, 11, 12),
            report="Pharmacy celebration target",
        )
        self.authenticate(self.general_user)

        for report, key in (
            (self.report, "doctor-celebration"),
            (pharmacy_report, "pharmacy-celebration"),
        ):
            response = self.client.post(
                self.send_url(report), {"idempotency_key": key}, format="json"
            )
            self.assertEqual(response.status_code, status.HTTP_201_CREATED)
            self.assertEqual(response.data["report_id"], report.pk)
            self.assertEqual(response.data["recipient_representative"], self.rep.pk)

    def test_recipient_is_persisted_across_customer_reassignment(self):
        self.authenticate(self.general_user)
        sent = self.client.post(
            self.send_url(), {"idempotency_key": "persist-recipient"}, format="json"
        )
        self.assertEqual(sent.status_code, status.HTTP_201_CREATED)
        self.doctor.representative = self.other_rep
        self.doctor.save(update_fields=["representative"])

        repeated = self.client.post(
            self.send_url(), {"idempotency_key": "retry-after-reassignment"}, format="json"
        )
        self.assertEqual(repeated.status_code, status.HTTP_200_OK)
        self.assertEqual(repeated.data["recipient_representative"], self.rep.pk)
        event = ReportCelebration.objects.get(report=self.report)
        self.assertEqual(event.recipient_id, self.rep.pk)

    def test_fallback_recipient_and_missing_recipient_error(self):
        fallback_report = VisitReport.objects.create(
            doctor=self.doctor,
            representative=None,
            visit_date=date(2026, 11, 13),
            report="Fallback owner report",
        )
        self.authenticate(self.general_user)
        fallback = self.client.post(
            self.send_url(fallback_report),
            {"idempotency_key": "fallback-recipient"},
            format="json",
        )
        self.assertEqual(fallback.status_code, status.HTTP_201_CREATED)
        self.assertEqual(fallback.data["recipient_representative"], self.rep.pk)

        unassigned = VisitReport.objects.create(
            doctor=Doctor.objects.create(name="Unassigned doctor"),
            representative=None,
            visit_date=date(2026, 11, 14),
            report="No recipient",
        )
        missing = self.client.post(
            self.send_url(unassigned),
            {"idempotency_key": "missing-recipient"},
            format="json",
        )
        self.assertEqual(missing.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("recipient", missing.data["detail"].lower())

    def test_pending_is_recipient_only_non_consuming_and_acknowledgement_is_idempotent(self):
        self.authenticate(self.general_user)
        sent = self.client.post(
            self.send_url(), {"idempotency_key": "pending-event"}, format="json"
        )
        event = ReportCelebration.objects.get(pk=sent.data["id"])

        self.authenticate(self.other_rep_user)
        self.assertEqual(self.client.get(self.pending_url()).data, [])
        self.assertEqual(self.client.post(self.acknowledge_url(event)).status_code, status.HTTP_404_NOT_FOUND)

        self.authenticate(self.rep_user)
        pending = self.client.get(self.pending_url())
        self.assertEqual(pending.status_code, status.HTTP_200_OK)
        self.assertEqual(len(pending.data), 1)
        self.assertEqual(pending.data[0]["report_id"], self.report.pk)
        event.refresh_from_db()
        self.assertIsNone(event.acknowledged_at)

        state = VisitReportUserState.objects.create(
            report=self.report,
            user=self.rep_user,
            is_read=False,
            is_bookmarked=True,
        )
        acknowledged = self.client.post(self.acknowledge_url(event))
        self.assertEqual(acknowledged.status_code, status.HTTP_200_OK)
        event.refresh_from_db()
        self.assertIsNotNone(event.acknowledged_at)
        acknowledged_again = self.client.post(self.acknowledge_url(event))
        self.assertEqual(acknowledged_again.status_code, status.HTTP_200_OK)
        state.refresh_from_db()
        self.assertFalse(state.is_read)
        self.assertTrue(state.is_bookmarked)
        self.assertEqual(self.client.get(self.pending_url()).data, [])

    def test_inaccessible_report_is_returned_without_report_content(self):
        self.report.representative = None
        self.report.save(update_fields=["representative"])
        self.authenticate(self.general_user)
        sent = self.client.post(
            self.send_url(), {"idempotency_key": "inaccessible-event"}, format="json"
        )
        event = ReportCelebration.objects.get(pk=sent.data["id"])
        self.doctor.representative = self.other_rep
        self.doctor.save(update_fields=["representative"])

        self.authenticate(self.rep_user)
        pending = self.client.get(self.pending_url())
        self.assertEqual(pending.status_code, status.HTTP_200_OK)
        self.assertEqual(len(pending.data), 1)
        self.assertFalse(pending.data[0]["report_available"])
        self.assertNotIn("report_excerpt", pending.data[0])
        self.assertNotIn("customer_name", pending.data[0])
        self.assertEqual(
            self.client.post(self.acknowledge_url(event)).status_code,
            status.HTTP_200_OK,
        )

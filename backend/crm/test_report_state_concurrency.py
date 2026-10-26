from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
import uuid

from django.contrib.auth.models import User
from django.db import close_old_connections, connection, connections
from django.test import TransactionTestCase, override_settings
from django.urls import reverse
from django.utils import timezone
from rest_framework.test import APIClient
from unittest import skipUnless

from .models import Area, Doctor, Manager, Representative, VisitReport, VisitReportUserState


@skipUnless(
    connection.vendor == "postgresql",
    "Report state concurrency tests require PostgreSQL; SQLite is not evidence of concurrency safety.",
)
@override_settings(ALLOWED_HOSTS=["testserver"])
class ReportStateConcurrencyTests(TransactionTestCase):
    reset_sequences = True

    def setUp(self):
        suffix = uuid.uuid4().hex[:8]
        self.manager_user = User.objects.create_user(
            f"state-manager-{suffix}", password="safe-test-password"
        )
        self.manager = Manager.objects.create(user=self.manager_user)
        self.rep_user = User.objects.create_user(
            f"state-rep-{suffix}", password="safe-test-password"
        )
        self.rep = Representative.objects.create(
            user=self.rep_user,
            manager=self.manager,
            governorate="Damascus",
        )
        self.area = Area.objects.create(name=f"State Area {suffix}")
        self.doctor = Doctor.objects.create(
            representative=self.rep,
            area=self.area,
            name=f"State Doctor {suffix}",
        )
        self.report = VisitReport.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            visit_date=timezone.localdate(),
            report="Concurrency report",
        )

    def _run_concurrently(self, operations):
        barrier = Barrier(len(operations))

        def run(operation):
            close_old_connections()
            try:
                barrier.wait(timeout=10)
                client = APIClient()
                user = User.objects.get(pk=self.manager_user.pk)
                client.force_authenticate(user=user)
                response = operation(client)
                backend_pid = connections["default"].connection.get_backend_pid()
                return response.status_code, response.data, backend_pid
            finally:
                connections.close_all()

        with ThreadPoolExecutor(max_workers=len(operations)) as executor:
            results = list(executor.map(run, operations))
        self.assertEqual(
            len({result[2] for result in results}),
            len(operations),
            "Each operation must use a separate PostgreSQL backend connection.",
        )
        return results

    def test_concurrent_read_and_bookmark_patches_preserve_both_fields(self):
        results = self._run_concurrently(
            [
                lambda client: client.patch(
                    reverse("report-state", args=[self.report.id]),
                    {"is_read": True},
                    format="json",
                ),
                lambda client: client.patch(
                    reverse("report-state", args=[self.report.id]),
                    {"is_bookmarked": True},
                    format="json",
                ),
            ]
        )

        self.assertEqual([result[0] for result in results], [200, 200])
        state = VisitReportUserState.objects.get(
            report=self.report, user=self.manager_user
        )
        self.assertTrue(state.is_read)
        self.assertTrue(state.is_bookmarked)
        self.assertEqual(
            VisitReportUserState.objects.filter(
                report=self.report, user=self.manager_user
            ).count(),
            1,
        )

    def test_bulk_read_and_bookmark_patch_preserve_both_fields(self):
        results = self._run_concurrently(
            [
                lambda client: client.post(
                    reverse("report-bulk-read"),
                    {"report_ids": [self.report.id]},
                    format="json",
                ),
                lambda client: client.patch(
                    reverse("report-state", args=[self.report.id]),
                    {"is_bookmarked": True},
                    format="json",
                ),
            ]
        )

        self.assertEqual([result[0] for result in results], [200, 200])
        state = VisitReportUserState.objects.get(
            report=self.report, user=self.manager_user
        )
        self.assertTrue(state.is_read)
        self.assertTrue(state.is_bookmarked)

    def test_first_state_creation_race_keeps_one_private_state_row(self):
        results = self._run_concurrently(
            [
                lambda client: client.patch(
                    reverse("report-state", args=[self.report.id]),
                    {"is_read": True},
                    format="json",
                ),
                lambda client: client.patch(
                    reverse("report-state", args=[self.report.id]),
                    {"is_bookmarked": True},
                    format="json",
                ),
            ]
        )

        self.assertEqual([result[0] for result in results], [200, 200])
        self.assertEqual(
            VisitReportUserState.objects.filter(report=self.report).count(),
            1,
        )
        state = VisitReportUserState.objects.get(
            report=self.report, user=self.manager_user
        )
        self.assertTrue(state.is_read)
        self.assertTrue(state.is_bookmarked)

    def test_single_patch_returns_fresh_state_and_preserves_unrelated_field(self):
        VisitReportUserState.objects.create(
            report=self.report,
            user=self.manager_user,
            is_read=False,
            is_bookmarked=True,
        )
        client = APIClient()
        client.force_authenticate(user=self.manager_user)

        response = client.patch(
            reverse("report-state", args=[self.report.id]),
            {"is_read": True},
            format="json",
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(
            response.data,
            {"is_read": True, "is_bookmarked": True},
        )
        state = VisitReportUserState.objects.get(
            report=self.report, user=self.manager_user
        )
        self.assertTrue(state.is_read)
        self.assertTrue(state.is_bookmarked)

    def test_viewer_state_is_private_between_accounts(self):
        general_user = User.objects.create_user(
            f"state-general-{uuid.uuid4().hex[:8]}", password="safe-test-password"
        )
        Manager.objects.create(
            user=general_user,
            role=Manager.ROLE_GENERAL_MANAGER,
        )
        manager_client = APIClient()
        manager_client.force_authenticate(user=self.manager_user)
        general_client = APIClient()
        general_client.force_authenticate(user=general_user)

        manager_state = manager_client.patch(
            reverse("report-state", args=[self.report.id]),
            {"is_read": True},
            format="json",
        )
        manager_view = manager_client.get(
            reverse("report-detail", args=[self.report.id])
        )
        general_view = general_client.get(
            reverse("report-detail", args=[self.report.id])
        )

        self.assertEqual(manager_state.status_code, 200)
        self.assertTrue(manager_view.data["is_read"])
        self.assertFalse(general_view.data["is_read"])
        self.assertEqual(
            VisitReportUserState.objects.filter(report=self.report).count(),
            1,
        )

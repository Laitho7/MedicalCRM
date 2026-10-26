from datetime import timedelta

from django.utils import timezone

from .models import VisitReport, VisitReportUserState
from .tests import CRMAPITestCase


class ReportCounterContractTests(CRMAPITestCase):
    def setUp(self):
        super().setUp()
        today = timezone.localdate()
        self.reports = [
            VisitReport.objects.create(
                doctor=self.doctor,
                representative=self.rep,
                visit_date=today,
                report=f"report {index}",
            )
            for index in range(30)
        ]
        VisitReportUserState.objects.create(
            report=self.reports[0],
            user=self.manager_user,
            is_read=True,
        )
        self.authenticate(self.manager_user)

    def test_paginated_response_has_stable_separate_counter_fields(self):
        params = {"view": "all", "page": 1, "page_size": 25}
        first = self.client.get("/api/reports/", params)
        second = self.client.get("/api/reports/", params)

        self.assertEqual(first.status_code, 200)
        self.assertEqual(first.data["count"], 30)
        self.assertEqual(first.data["filtered_total"], 30)
        self.assertEqual(first.data["viewer_unread_count"], 29)
        self.assertEqual(first.data["loaded_count"], 25)
        self.assertEqual(
            {
                key: second.data[key]
                for key in (
                    "count",
                    "filtered_total",
                    "viewer_unread_count",
                    "loaded_count",
                    "bookmarked_count",
                )
            },
            {
                key: first.data[key]
                for key in (
                    "count",
                    "filtered_total",
                    "viewer_unread_count",
                    "loaded_count",
                    "bookmarked_count",
                )
            },
        )

    def test_recent_and_all_counters_have_their_own_scopes(self):
        old = VisitReport.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            visit_date=timezone.localdate() - timedelta(days=7),
            report="old report",
        )
        self.assertIsNotNone(old.pk)

        all_response = self.client.get(
            "/api/reports/", {"view": "all", "page": 1, "page_size": 25}
        )
        recent_response = self.client.get(
            "/api/reports/", {"view": "recent", "page": 1, "page_size": 25}
        )

        self.assertEqual(all_response.data["filtered_total"], 31)
        self.assertEqual(recent_response.data["filtered_total"], 30)
        self.assertEqual(recent_response.data["count"], 30)

    def test_read_transition_changes_viewer_counter_once(self):
        params = {"view": "all", "page": 1, "page_size": 25}
        before = self.client.get("/api/reports/", params)
        target_id = self.reports[1].id

        first = self.client.patch(
            f"/api/reports/{target_id}/state/",
            {"is_read": True},
            format="json",
        )
        second = self.client.patch(
            f"/api/reports/{target_id}/state/",
            {"is_read": True},
            format="json",
        )
        after = self.client.get("/api/reports/", params)

        self.assertEqual(first.data["is_read"], True)
        self.assertEqual(second.data["is_read"], True)
        self.assertEqual(before.data["viewer_unread_count"] - 1, 28)
        self.assertEqual(after.data["viewer_unread_count"], 28)

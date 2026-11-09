from datetime import timedelta
from urllib.parse import urlencode

from django.contrib.auth.models import User
from django.urls import reverse
from django.utils import timezone
from rest_framework import status

from .models import Manager, ProductManager, VisitReport, VisitReportUserState
from .tests import CRMAPITestCase


class ReportBulkStateControlsTests(CRMAPITestCase):
    def setUp(self):
        super().setUp()
        self.rep.governorate = "Damascus"
        self.rep.save(update_fields=["governorate"])
        today = timezone.localdate()
        self.matching_reports = [
            VisitReport.objects.create(
                doctor=self.doctor,
                representative=self.rep,
                visit_date=today,
                report=f"Bulk Target {index}",
            )
            for index in range(5)
        ]
        self.old_matching_report = VisitReport.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            visit_date=today - timedelta(days=7),
            report="Bulk Target old date",
        )
        self.other_rep_report = VisitReport.objects.create(
            doctor=self.other_doctor,
            representative=self.other_rep,
            visit_date=today,
            report="Bulk Target other manager",
        )

        VisitReportUserState.objects.create(
            report=self.matching_reports[0],
            user=self.manager_user,
            is_read=False,
            is_bookmarked=True,
        )
        VisitReportUserState.objects.create(
            report=self.matching_reports[0],
            user=self.other_manager_user,
            is_read=True,
            is_bookmarked=True,
        )

        self.filters = {
            "view": "recent",
            "governorate": "Damascus",
            "representative": self.rep.id,
            "customer_type": "doctor",
            "search": "Bulk Target",
        }

    def test_manager_selected_read_unread_is_private_and_preserves_bookmarks(self):
        self.authenticate(self.manager_user)
        visible_page = self.client.get(
            reverse("report-list-create"),
            {**self.filters, "page": 1, "page_size": 2},
        )
        self.assertEqual(visible_page.status_code, status.HTTP_200_OK)
        self.assertEqual(visible_page.data["filtered_total"], 5)
        visible_ids = {
            row["id"] for row in visible_page.data["results"]
        }
        self.assertEqual(len(visible_ids), 2)

        selected_ids = [
            self.matching_reports[0].id,
            self.matching_reports[1].id,
            self.other_rep_report.id,
        ]
        marked_read = self.client.post(
            reverse("report-bulk-state"),
            {"report_ids": selected_ids, "is_read": True},
            format="json",
        )
        self.assertEqual(marked_read.status_code, status.HTTP_200_OK)
        self.assertEqual(marked_read.data["updated_count"], 2)
        self.assertEqual(
            set(marked_read.data["updated_ids"]),
            {self.matching_reports[1].id, self.matching_reports[0].id},
        )
        self.assertEqual(
            set(state["report_id"] for state in marked_read.data["states"]),
            {self.matching_reports[0].id, self.matching_reports[1].id},
        )
        self.assertTrue(
            VisitReportUserState.objects.get(
                report=self.matching_reports[0], user=self.manager_user
            ).is_bookmarked
        )
        self.assertTrue(
            VisitReportUserState.objects.get(
                report=self.matching_reports[0], user=self.other_manager_user
            ).is_read
        )
        self.assertFalse(
            VisitReportUserState.objects.filter(
                report=self.other_rep_report, user=self.manager_user
            ).exists()
        )

        marked_unread = self.client.post(
            reverse("report-bulk-state"),
            {
                "report_ids": [
                    self.matching_reports[0].id,
                    self.matching_reports[1].id,
                ],
                "is_read": False,
            },
            format="json",
        )
        self.assertEqual(marked_unread.status_code, status.HTTP_200_OK)
        self.assertEqual(marked_unread.data["updated_count"], 2)
        self.assertTrue(
            VisitReportUserState.objects.get(
                report=self.matching_reports[0], user=self.manager_user
            ).is_bookmarked
        )
        self.assertFalse(
            VisitReportUserState.objects.get(
                report=self.matching_reports[0], user=self.manager_user
            ).is_read
        )
        self.assertFalse(
            VisitReportUserState.objects.get(
                report=self.matching_reports[1], user=self.manager_user
            ).is_read
        )

    def test_general_manager_marks_all_filtered_pages_after_server_preview(self):
        self.authenticate(self.general_user)
        first_page = self.client.get(
            reverse("report-list-create"),
            {**self.filters, "page": 1, "page_size": 2},
        )
        second_page = self.client.get(
            reverse("report-list-create"),
            {**self.filters, "page": 2, "page_size": 2},
        )
        self.assertEqual(first_page.status_code, status.HTTP_200_OK)
        self.assertEqual(second_page.status_code, status.HTTP_200_OK)
        self.assertEqual(first_page.data["filtered_total"], 5)
        self.assertEqual(second_page.data["filtered_total"], 5)
        self.assertEqual(len(first_page.data["results"]), 2)
        self.assertEqual(len(second_page.data["results"]), 2)

        preview = self.client.get(
            reverse("report-bulk-state-preview"),
            self.filters,
        )
        self.assertEqual(preview.status_code, status.HTTP_200_OK)
        self.assertEqual(preview.data, {"matching_count": 5, "unread_count": 5})

        marked = self.client.post(
            f"{reverse('report-bulk-state')}?{urlencode(self.filters)}",
            {"scope": "matching", "is_read": True},
            format="json",
        )
        self.assertEqual(marked.status_code, status.HTTP_200_OK)
        self.assertEqual(marked.data["updated_count"], 5)
        self.assertEqual(
            set(marked.data["updated_ids"]),
            {report.id for report in self.matching_reports},
        )
        self.assertFalse(
            VisitReportUserState.objects.filter(
                report=self.old_matching_report,
                user=self.general_user,
            ).exists()
        )
        self.assertFalse(
            VisitReportUserState.objects.filter(
                report=self.other_rep_report,
                user=self.general_user,
            ).exists()
        )
        self.assertEqual(
            VisitReportUserState.objects.filter(
                report_id__in=[report.id for report in self.matching_reports],
                user=self.general_user,
                is_read=True,
            ).count(),
            5,
        )

        refreshed = self.client.get(
            reverse("report-list-create"),
            {**self.filters, "page": 1, "page_size": 2},
        )
        self.assertEqual(refreshed.data["viewer_unread_count"], 0)
        self.assertEqual(refreshed.data["bookmarked_count"], 0)

    def test_customer_card_scopes_bulk_read_across_pages_for_doctors_and_pharmacies(self):
        pharmacy_reports = [
            VisitReport.objects.create(
                pharmacy=self.pharmacy,
                representative=self.rep,
                visit_date=timezone.localdate(),
                report=f"Pharmacy Card Target {index}",
            )
            for index in range(3)
        ]
        VisitReportUserState.objects.create(
            report=pharmacy_reports[0],
            user=self.manager_user,
            is_read=True,
            is_bookmarked=True,
        )

        self.authenticate(self.manager_user)
        doctor_page_one = self.client.get(
            reverse("report-list-create"),
            {"doctor_id": self.doctor.id, "page": 1, "page_size": 2},
        )
        doctor_page_two = self.client.get(
            reverse("report-list-create"),
            {"doctor_id": self.doctor.id, "page": 2, "page_size": 2},
        )
        self.assertEqual(doctor_page_one.status_code, status.HTTP_200_OK)
        self.assertEqual(doctor_page_two.status_code, status.HTTP_200_OK)
        self.assertGreater(doctor_page_one.data["count"], len(doctor_page_one.data["results"]))
        self.assertEqual(
            doctor_page_one.data["viewer_unread_count"],
            doctor_page_one.data["count"],
        )

        doctor_preview = self.client.get(
            reverse("report-bulk-state-preview"),
            {"doctor_id": self.doctor.id},
        )
        self.assertEqual(doctor_preview.status_code, status.HTTP_200_OK)
        self.assertEqual(
            doctor_preview.data["unread_count"],
            VisitReport.objects.filter(doctor=self.doctor).count(),
        )
        doctor_marked = self.client.post(
            f"{reverse('report-bulk-state')}?doctor_id={self.doctor.id}",
            {"scope": "matching", "is_read": True},
            format="json",
        )
        self.assertEqual(doctor_marked.status_code, status.HTTP_200_OK)
        self.assertEqual(
            doctor_marked.data["updated_count"],
            VisitReport.objects.filter(doctor=self.doctor).count(),
        )
        self.assertTrue(
            VisitReportUserState.objects.filter(
                report__doctor=self.doctor,
                user=self.manager_user,
                is_read=True,
            ).count()
            == VisitReport.objects.filter(doctor=self.doctor).count()
        )

        pharmacy_preview = self.client.get(
            reverse("report-bulk-state-preview"),
            {"pharmacy_id": self.pharmacy.id},
        )
        self.assertEqual(pharmacy_preview.data["unread_count"], 2)
        pharmacy_marked = self.client.post(
            f"{reverse('report-bulk-state')}?pharmacy_id={self.pharmacy.id}",
            {"scope": "matching", "is_read": True},
            format="json",
        )
        self.assertEqual(pharmacy_marked.status_code, status.HTTP_200_OK)
        self.assertEqual(pharmacy_marked.data["updated_count"], 2)
        self.assertTrue(
            VisitReportUserState.objects.get(
                report=pharmacy_reports[0], user=self.manager_user
            ).is_bookmarked
        )
        self.assertEqual(
            VisitReportUserState.objects.filter(
                report__pharmacy=self.pharmacy,
                user=self.manager_user,
                is_read=True,
            ).count(),
            3,
        )

        self.authenticate(self.other_manager_user)
        outside_scope = self.client.post(
            f"{reverse('report-bulk-state')}?doctor_id={self.doctor.id}",
            {"scope": "matching", "is_read": True},
            format="json",
        )
        self.assertEqual(outside_scope.status_code, status.HTTP_200_OK)
        self.assertEqual(outside_scope.data["updated_count"], 0)

        self.authenticate(self.rep_user)
        self.assertEqual(
            self.client.get(
                reverse("report-bulk-state-preview"),
                {"doctor_id": self.doctor.id},
            ).status_code,
            status.HTTP_403_FORBIDDEN,
        )
        self.assertEqual(
            self.client.post(
                f"{reverse('report-bulk-state')}?pharmacy_id={self.pharmacy.id}",
                {"scope": "matching", "is_read": True},
                format="json",
            ).status_code,
            status.HTTP_403_FORBIDDEN,
        )

    def test_report_state_controls_are_not_granted_to_other_roles(self):
        report_monitor_user = User.objects.create_user(
            "report-state-report-monitor", password=self.password
        )
        Manager.objects.create(
            user=report_monitor_user,
            role=Manager.ROLE_REPORT_MONITOR,
        )
        product_manager_user = User.objects.create_user(
            "report-state-product-manager", password=self.password
        )
        ProductManager.objects.create(user=product_manager_user)

        for user in (self.rep_user, report_monitor_user, product_manager_user):
            self.authenticate(user)
            response = self.client.post(
                reverse("report-bulk-state"),
                {"report_ids": [self.matching_reports[0].id], "is_read": True},
                format="json",
            )
            self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

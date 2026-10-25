from datetime import date, timedelta
from types import SimpleNamespace
from unittest.mock import patch

from django.contrib.auth.models import User
from django.db import IntegrityError, transaction
from django.test import SimpleTestCase
from django.utils import timezone
from django.urls import reverse
from rest_framework import status
from rest_framework.authtoken.models import Token
from rest_framework.test import APITestCase

from .models import (
    Area,
    CustomerEvent,
    Doctor,
    Gift,
    Manager,
    ManagerGovernorateScope,
    Notification,
    Pharmacy,
    ProductManager,
    ProductQuestion,
    Representative,
    RepresentativeLeave,
    VisitReport,
    VisitReportUserState,
)
from .services import generate_due_notifications
from .serializers import GiftSerializer, VisitReportSerializer
from .permissions import NotificationAccessPermission


class SchemaCompatibilityTests(SimpleTestCase):
    def test_area_name_supports_cutover_values(self):
        self.assertEqual(Area._meta.get_field("name").max_length, 255)
        self.assertTrue(Area._meta.get_field("governorate").null)


class CRMAPITestCase(APITestCase):
    password = "safe-test-password"

    @classmethod
    def setUpTestData(cls):
        cls.area = Area.objects.create(name="Central")
        cls.other_area = Area.objects.create(name="North")

        cls.general_user = User.objects.create_user(
            "general", password=cls.password
        )
        cls.general_manager = Manager.objects.create(
            user=cls.general_user,
            role=Manager.ROLE_GENERAL_MANAGER,
        )
        cls.manager_user = User.objects.create_user(
            "manager-one", password=cls.password
        )
        cls.manager = Manager.objects.create(user=cls.manager_user)
        cls.other_manager_user = User.objects.create_user(
            "manager-two", password=cls.password
        )
        cls.other_manager = Manager.objects.create(user=cls.other_manager_user)

        cls.rep_user = User.objects.create_user("rep-one", password=cls.password)
        cls.rep = Representative.objects.create(
            user=cls.rep_user, manager=cls.manager, area=cls.area
        )
        cls.other_rep_user = User.objects.create_user(
            "rep-two", password=cls.password
        )
        cls.other_rep = Representative.objects.create(
            user=cls.other_rep_user,
            manager=cls.other_manager,
            area=cls.other_area,
        )

        cls.doctor = Doctor.objects.create(
            representative=cls.rep,
            area=cls.area,
            name="Doctor One",
            is_supportive=True,
        )
        cls.other_doctor = Doctor.objects.create(
            representative=cls.other_rep,
            area=cls.other_area,
            name="Doctor Two",
            is_supportive=True,
        )
        cls.pharmacy = Pharmacy.objects.create(
            representative=cls.rep,
            area=cls.area,
            name="Pharmacy One",
            is_supportive=True,
        )
        cls.other_pharmacy = Pharmacy.objects.create(
            representative=cls.other_rep,
            area=cls.other_area,
            name="Pharmacy Two",
            is_supportive=True,
        )

    def authenticate(self, user):
        self.client.force_authenticate(user=user)


class SubmittedReportAndManagerCustomerTests(CRMAPITestCase):
    def test_representative_can_edit_submitted_report_and_resets_manager_reads(self):
        report = VisitReport.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            visit_date=date(2026, 10, 1),
            report="Original submitted text",
        )
        product_manager_user = User.objects.create_user(
            "report-edit-pm", password=self.password
        )
        product_manager = ProductManager.objects.create(user=product_manager_user)
        question = ProductQuestion.objects.create(
            report=report,
            asking_representative=self.rep,
            assigned_product_manager=product_manager,
            question_text="Keep this question",
            answer_text="Keep this answer",
            status=ProductQuestion.STATUS_ANSWERED,
            answered_at=timezone.now(),
        )
        manager_state = VisitReportUserState.objects.create(
            report=report,
            user=self.manager_user,
            is_read=True,
            is_bookmarked=True,
        )
        general_manager_state = VisitReportUserState.objects.create(
            report=report,
            user=self.general_user,
            is_read=True,
        )

        self.authenticate(self.rep_user)
        response = self.client.patch(
            reverse("report-detail", args=[report.pk]),
            {"visit_date": "2026-10-05", "report": "Edited submitted text"},
            format="json",
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        report.refresh_from_db()
        self.assertFalse(report.is_draft)
        self.assertEqual(report.visit_date, date(2026, 10, 5))
        self.assertEqual(report.report, "Edited submitted text")
        manager_state.refresh_from_db()
        general_manager_state.refresh_from_db()
        self.assertFalse(manager_state.is_read)
        self.assertTrue(manager_state.is_bookmarked)
        self.assertFalse(general_manager_state.is_read)
        question.refresh_from_db()
        self.assertEqual(question.answer_text, "Keep this answer")
        self.assertEqual(question.status, ProductQuestion.STATUS_ANSWERED)

        self.authenticate(self.other_rep_user)
        denied = self.client.patch(
            reverse("report-detail", args=[report.pk]),
            {"report": "Cross-owner edit"},
            format="json",
        )
        self.assertEqual(denied.status_code, status.HTTP_404_NOT_FOUND)

    def test_manager_can_edit_and_delete_in_scope_customers_only(self):
        self.authenticate(self.manager_user)

        doctor_update = self.client.patch(
            reverse("doctor-detail", args=[self.doctor.pk]),
            {"name": "Updated Doctor"},
            format="json",
        )
        self.assertEqual(doctor_update.status_code, status.HTTP_200_OK)
        self.doctor.refresh_from_db()
        self.assertEqual(self.doctor.name, "Updated Doctor")
        self.assertEqual(self.doctor.representative_id, self.rep.pk)

        pharmacy_update = self.client.patch(
            reverse("pharmacy-detail", args=[self.pharmacy.pk]),
            {"name": "Updated Pharmacy"},
            format="json",
        )
        self.assertEqual(pharmacy_update.status_code, status.HTTP_200_OK)
        self.pharmacy.refresh_from_db()
        self.assertEqual(self.pharmacy.name, "Updated Pharmacy")
        self.assertEqual(self.pharmacy.representative_id, self.rep.pk)

        outside_doctor_update = self.client.patch(
            reverse("doctor-detail", args=[self.other_doctor.pk]),
            {"name": "Must Stay Private"},
            format="json",
        )
        outside_pharmacy_update = self.client.patch(
            reverse("pharmacy-detail", args=[self.other_pharmacy.pk]),
            {"name": "Must Stay Private"},
            format="json",
        )
        self.assertEqual(outside_doctor_update.status_code, status.HTTP_404_NOT_FOUND)
        self.assertEqual(outside_pharmacy_update.status_code, status.HTTP_404_NOT_FOUND)

        self.assertEqual(
            self.client.delete(reverse("doctor-detail", args=[self.doctor.pk])).status_code,
            status.HTTP_204_NO_CONTENT,
        )
        self.assertEqual(
            self.client.delete(reverse("pharmacy-detail", args=[self.pharmacy.pk])).status_code,
            status.HTTP_204_NO_CONTENT,
        )
        self.assertEqual(
            self.client.delete(reverse("doctor-detail", args=[self.other_doctor.pk])).status_code,
            status.HTTP_404_NOT_FOUND,
        )
        self.assertEqual(
            self.client.delete(reverse("pharmacy-detail", args=[self.other_pharmacy.pk])).status_code,
            status.HTTP_404_NOT_FOUND,
        )


class ManagerGovernorateScopeTests(CRMAPITestCase):
    @classmethod
    def setUpTestData(cls):
        super().setUpTestData()
        cls.kiara_user = User.objects.create_user(
            "kiara", first_name="Kiara", last_name="Elias", password=cls.password
        )
        cls.kiara = Manager.objects.create(user=cls.kiara_user)
        ManagerGovernorateScope.objects.bulk_create(
            [
                ManagerGovernorateScope(manager=cls.kiara, governorate=governorate)
                for governorate in ("Homs", "Aleppo", "Latakia", "Tartus")
            ]
        )
        cls.scoped_representatives = []
        for index, governorate in enumerate(("Homs", "Aleppo", "Latakia", "Tartus", "Damascus")):
            rep_user = User.objects.create_user(
                f"scoped-rep-{index}", password=cls.password
            )
            representative = Representative.objects.create(
                user=rep_user,
                manager=cls.other_manager,
                area=cls.other_area,
                governorate=governorate,
            )
            Doctor.objects.create(
                representative=representative,
                area=cls.other_area,
                name=f"Scoped Doctor {governorate}",
            )
            Pharmacy.objects.create(
                representative=representative,
                area=cls.other_area,
                name=f"Scoped Pharmacy {governorate}",
            )
            VisitReport.objects.create(
                doctor=representative.doctors.first(),
                representative=representative,
                visit_date=timezone.localdate(),
                report=f"Scoped report {governorate}",
            )
            cls.scoped_representatives.append(representative)

    def test_kiara_scope_covers_four_governorates_across_manager_views(self):
        self.authenticate(self.kiara_user)

        representatives = self.client.get(reverse("representative-list-create"))
        self.assertEqual(
            {row["id"] for row in representatives.data},
            {rep.id for rep in self.scoped_representatives[:4]},
        )
        self.assertNotIn(self.scoped_representatives[4].id, {row["id"] for row in representatives.data})

        doctors = self.client.get(reverse("doctor-list-create"))
        pharmacies = self.client.get(reverse("pharmacy-list-create"))
        reports = self.client.get(reverse("report-list-create"), {"view": "all"})
        self.assertEqual(doctors.status_code, status.HTTP_200_OK)
        self.assertEqual(pharmacies.status_code, status.HTTP_200_OK)
        self.assertEqual(len(doctors.data), 4)
        self.assertEqual(len(pharmacies.data), 4)
        self.assertEqual(len(reports.data), 4)

        metadata = self.client.get(reverse("report-metadata"))
        self.assertEqual(
            [row["name"] for row in metadata.data["governorates"]],
            ["Aleppo", "Homs", "Latakia", "Tartus"],
        )
        dashboard = self.client.get(reverse("dashboard-summary"))
        self.assertEqual(dashboard.data["representatives_count"], 4)
        self.assertEqual(dashboard.data["doctors_count"], 4)
        self.assertEqual(dashboard.data["pharmacies_count"], 4)

    def test_opt_in_customer_pagination_preserves_scope_without_duplicates(self):
        self.authenticate(self.kiara_user)
        doctor_page = self.client.get(
            reverse("doctor-list-create"), {"page": 1, "page_size": 2}
        )
        pharmacy_page = self.client.get(
            reverse("pharmacy-list-create"), {"page": 1, "page_size": 2}
        )
        self.assertEqual(doctor_page.data["count"], 4)
        self.assertEqual(pharmacy_page.data["count"], 4)
        self.assertEqual(len(doctor_page.data["results"]), 2)
        self.assertEqual(len(pharmacy_page.data["results"]), 2)
        self.assertEqual(
            len({row["id"] for row in doctor_page.data["results"]}), 2
        )
        self.assertEqual(
            len({row["id"] for row in pharmacy_page.data["results"]}), 2
        )

        scoped_doctor = self.scoped_representatives[0].doctors.first()
        self.assertEqual(
            self.client.patch(
                reverse("doctor-detail", args=[scoped_doctor.id]),
                {"name": "Updated scoped doctor"},
            ).status_code,
            status.HTTP_200_OK,
        )
        scoped_report = self.scoped_representatives[0].visit_reports.first()
        self.assertEqual(
            self.client.delete(
                reverse("report-detail", args=[scoped_report.id])
            ).status_code,
            status.HTTP_204_NO_CONTENT,
        )

    def test_scope_denies_damascus_detail_and_does_not_change_assignments(self):
        damascus = self.scoped_representatives[4]
        assignments_before = dict(
            Representative.objects.filter(
                pk__in=[rep.pk for rep in self.scoped_representatives]
            ).values_list("pk", "manager_id")
        )
        self.authenticate(self.kiara_user)
        response = self.client.get(
            reverse("representative-detail", args=[damascus.id])
        )
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)
        report = damascus.visit_reports.first()
        self.assertEqual(
            self.client.get(reverse("report-detail", args=[report.id])).status_code,
            status.HTTP_404_NOT_FOUND,
        )
        self.assertEqual(
            dict(
                Representative.objects.filter(
                    pk__in=assignments_before
                ).values_list("pk", "manager_id")
            ),
            assignments_before,
        )

    def test_other_manager_access_is_unchanged(self):
        self.authenticate(self.other_manager_user)
        representatives = self.client.get(reverse("representative-list-create"))
        ids = {row["id"] for row in representatives.data}
        self.assertIn(self.other_rep.id, ids)
        self.assertNotIn(self.rep.id, ids)
        self.assertEqual(
            len(ids),
            Representative.objects.filter(manager=self.other_manager).count(),
        )


class ReportManagementTests(CRMAPITestCase):
    @classmethod
    def setUpTestData(cls):
        super().setUpTestData()
        cls.rep.governorate = "Damascus"
        cls.rep.save(update_fields=["governorate"])
        today = timezone.localdate()
        cls.recent_report = VisitReport.objects.create(
            doctor=cls.doctor, representative=cls.rep, visit_date=today, report="Recent report"
        )
        cls.old_report = VisitReport.objects.create(
            doctor=cls.doctor, representative=cls.rep, visit_date=today - timedelta(days=7), report="Older report"
        )
        VisitReport.objects.create(
            doctor=cls.other_doctor, representative=cls.other_rep, visit_date=today, report="Other manager report"
        )

    def test_recent_and_all_reports_are_scoped_and_ordered(self):
        self.authenticate(self.manager_user)
        recent = self.client.get(reverse("report-list-create"), {"view": "recent"})
        self.assertEqual(recent.status_code, status.HTTP_200_OK)
        self.assertEqual([row["id"] for row in recent.data], [self.recent_report.id])
        all_reports = self.client.get(reverse("report-list-create"), {"view": "all"})
        self.assertEqual([row["id"] for row in all_reports.data], [self.recent_report.id, self.old_report.id])

    def test_opt_in_report_pagination_is_stable_and_scoped(self):
        self.authenticate(self.manager_user)
        VisitReportUserState.objects.create(
            report=self.recent_report,
            user=self.manager_user,
            is_read=True,
            is_bookmarked=True,
        )
        first = self.client.get(
            reverse("report-list-create"),
            {"view": "all", "page": 1, "page_size": 1},
        )
        second = self.client.get(
            reverse("report-list-create"),
            {"view": "all", "page": 2, "page_size": 1},
        )
        self.assertEqual(first.status_code, status.HTTP_200_OK)
        self.assertEqual(second.status_code, status.HTTP_200_OK)
        self.assertEqual(first.data["count"], 2)
        first_ids = [row["id"] for row in first.data["results"]]
        second_ids = [row["id"] for row in second.data["results"]]
        self.assertEqual(len(first_ids), 1)
        self.assertEqual(len(second_ids), 1)
        self.assertEqual(set(first_ids).intersection(second_ids), set())
        self.assertEqual(set(first_ids + second_ids), {self.recent_report.id, self.old_report.id})
        rows = first.data["results"] + second.data["results"]
        by_id = {row["id"]: row for row in rows}
        self.assertIs(by_id[self.recent_report.id]["is_read"], True)
        self.assertIs(by_id[self.recent_report.id]["is_bookmarked"], True)
        self.assertIs(by_id[self.old_report.id]["is_read"], False)
        self.assertIs(by_id[self.old_report.id]["is_bookmarked"], False)

        self.authenticate(self.other_manager_user)
        other_page = self.client.get(
            reverse("report-list-create"),
            {"view": "all", "page": 1, "page_size": 1},
        )
        self.assertEqual(other_page.data["count"], 1)
        self.assertEqual(other_page.data["results"][0]["id"], VisitReport.objects.get(representative=self.other_rep).id)

    def test_report_serializer_includes_current_customer_rating_without_extra_queries(self):
        self.doctor.rating = "A+"
        self.doctor.save(update_fields=["rating"])
        with self.assertNumQueries(1):
            data = VisitReportSerializer(
                VisitReport.objects.select_related(
                    "doctor",
                    "doctor__area",
                    "pharmacy",
                    "pharmacy__area",
                    "representative__user",
                ).get(pk=self.recent_report.pk),
            ).data
        self.assertEqual(data["customer_rating"], "A+")

        pharmacy_report = VisitReport.objects.create(
            pharmacy=self.pharmacy,
            representative=self.rep,
            visit_date=timezone.localdate(),
            report="Pharmacy report",
        )
        pharmacy_report.pharmacy.rating = "A"
        pharmacy_report.pharmacy.save(update_fields=["rating"])
        pharmacy_data = VisitReportSerializer(
            VisitReport.objects.select_related("pharmacy").get(pk=pharmacy_report.pk),
        ).data
        self.assertEqual(pharmacy_data["customer_rating"], "A")

    def test_report_serializer_includes_area_for_doctors_and_pharmacies_and_omits_empty(self):
        doctor_data = VisitReportSerializer(
            VisitReport.objects.select_related("doctor__area").get(pk=self.recent_report.pk),
        ).data
        self.assertEqual(doctor_data["customer_area_name"], self.area.name)
        pharmacy_report = VisitReport.objects.create(
            pharmacy=self.pharmacy,
            representative=self.rep,
            visit_date=timezone.localdate(),
            report="Pharmacy area report",
        )
        pharmacy_data = VisitReportSerializer(
            VisitReport.objects.select_related("pharmacy__area").get(pk=pharmacy_report.pk),
        ).data
        self.assertEqual(pharmacy_data["customer_area_name"], self.area.name)
        self.doctor.area = None
        self.doctor.save(update_fields=["area"])
        empty_data = VisitReportSerializer(
            VisitReport.objects.select_related("doctor__area").get(pk=self.recent_report.pk),
        ).data
        self.assertIsNone(empty_data["customer_area_name"])

    def test_general_manager_bulk_read_is_private_and_scope_checked(self):
        other_report = VisitReport.objects.get(report="Other manager report")
        VisitReportUserState.objects.create(
            report=self.recent_report,
            user=self.general_user,
            is_bookmarked=True,
        )
        VisitReportUserState.objects.create(
            report=other_report,
            user=self.other_manager_user,
            is_read=False,
            is_bookmarked=True,
        )
        self.authenticate(self.general_user)
        response = self.client.post(
            reverse("report-bulk-read"),
            {"report_ids": [self.recent_report.id, self.old_report.id, other_report.id]},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["updated_count"], 3)
        self.assertEqual(
            set(response.data["updated_ids"]),
            {self.recent_report.id, self.old_report.id, other_report.id},
        )
        self.assertTrue(
            VisitReportUserState.objects.get(
                report=self.recent_report, user=self.general_user
            ).is_bookmarked
        )
        self.assertFalse(
            VisitReportUserState.objects.get(
                report=other_report, user=self.other_manager_user
            ).is_read
        )
        second = self.client.post(
            reverse("report-bulk-read"),
            {"report_ids": [self.recent_report.id, self.old_report.id]},
            format="json",
        )
        self.assertEqual(second.data["updated_count"], 0)

    def test_state_is_private_and_opening_does_not_mark_read(self):
        self.authenticate(self.manager_user)
        detail = self.client.get(reverse("report-detail", args=[self.recent_report.id]))
        self.assertFalse(detail.data["is_read"])
        self.assertFalse(detail.data["is_bookmarked"])
        state = self.client.patch(
            reverse("report-state", args=[self.recent_report.id]),
            {"is_read": True, "is_bookmarked": True}, format="json"
        )
        self.assertEqual(state.status_code, status.HTTP_200_OK)
        bookmarked = self.client.get(reverse("report-list-create"), {"view": "bookmarked"})
        self.assertEqual(bookmarked.data[0]["id"], self.recent_report.id)
        self.authenticate(self.general_user)
        other_user_view = self.client.get(reverse("report-detail", args=[self.recent_report.id]))
        self.assertFalse(other_user_view.data["is_read"])
        self.assertFalse(other_user_view.data["is_bookmarked"])

    def test_representative_unread_counts_are_personal_and_cross_tab(self):
        self.authenticate(self.manager_user)
        representatives = self.client.get(reverse("representative-list-create"))
        self.assertEqual(representatives.status_code, status.HTTP_200_OK)
        self.assertEqual(representatives.data[0]["unread_report_count"], 2)

        self.client.patch(
            reverse("report-state", args=[self.recent_report.id]),
            {"is_read": True},
            format="json",
        )
        representatives = self.client.get(reverse("representative-list-create"))
        self.assertEqual(representatives.data[0]["unread_report_count"], 1)

        self.authenticate(self.general_user)
        representatives = self.client.get(reverse("representative-list-create"))
        manager_rep = next(
            row for row in representatives.data if row["id"] == self.rep.id
        )
        self.assertEqual(manager_rep["unread_report_count"], 2)

    def test_metadata_reports_governorate_unread_counts(self):
        self.authenticate(self.manager_user)
        response = self.client.get(reverse("report-metadata"))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["governorates"], [{"name": "Damascus", "unread_count": 2}])

        by_representative = self.client.get(
            reverse("report-list-create"),
            {"view": "recent", "governorate": "Damascus"},
        )
        self.assertEqual([row["id"] for row in by_representative.data], [self.recent_report.id])
        area_governorate_must_not_leak = self.client.get(
            reverse("report-list-create"),
            {"view": "recent", "governorate": "Homs"},
        )
        self.assertEqual(area_governorate_must_not_leak.data, [])

        self.authenticate(self.general_user)
        general_metadata = self.client.get(reverse("report-metadata"))
        self.assertEqual(
            general_metadata.data["governorates"],
            [
                {"name": "Damascus", "unread_count": 2},
                {"name": "Aleppo", "unread_count": 0},
                {"name": "Homs", "unread_count": 0},
                {"name": "Latakia", "unread_count": 0},
                {"name": "Tartus", "unread_count": 0},
            ],
        )

    def test_tartus_one_representative_counts_and_bulk_state_are_viewer_private(self):
        tartus_user = User.objects.create_user("tartus-rep", password=self.password)
        tartus_rep = Representative.objects.create(
            user=tartus_user,
            manager=self.manager,
            governorate="Tartus",
        )
        reports = [
            VisitReport.objects.create(
                doctor=self.doctor,
                representative=tartus_rep,
                visit_date=date(2026, 10, 19),
                report=f"Tartus report {index}",
            )
            for index in range(7)
        ]
        VisitReportUserState.objects.create(
            report=reports[0], user=self.general_user, is_read=True
        )
        VisitReportUserState.objects.create(
            report=reports[1], user=self.manager_user, is_read=True
        )

        self.authenticate(self.manager_user)
        metadata = self.client.get(reverse("report-metadata"))
        tartus = next(row for row in metadata.data["governorates"] if row["name"] == "Tartus")
        self.assertEqual(tartus["unread_count"], 6)
        representatives = self.client.get(reverse("representative-list-create"))
        tartus_row = next(row for row in representatives.data if row["id"] == tartus_rep.id)
        self.assertEqual(tartus_row["unread_report_count"], 6)

        first_page = self.client.get(
            reverse("report-list-create"),
            {"view": "all", "governorate": "Tartus", "representative": tartus_rep.id, "page": 1, "page_size": 3},
        )
        second_page = self.client.get(
            reverse("report-list-create"),
            {"view": "all", "governorate": "Tartus", "representative": tartus_rep.id, "page": 2, "page_size": 3},
        )
        page_ids = [row["id"] for row in first_page.data["results"] + second_page.data["results"]]
        self.assertEqual(first_page.data["count"], 7)
        self.assertEqual(len(set(page_ids)), 6)

        marked = self.client.post(
            reverse("report-bulk-read"), {"report_ids": [report.id for report in reports]}, format="json"
        )
        self.assertEqual(marked.data["updated_count"], 6)
        self.assertEqual(
            {state["report_id"] for state in marked.data["states"]},
            {reports[0].id, *[report.id for report in reports[2:]]},
        )
        self.assertTrue(
            VisitReportUserState.objects.get(report=reports[0], user=self.general_user).is_read
        )
        self.assertEqual(
            next(row for row in self.client.get(reverse("report-metadata")).data["governorates"] if row["name"] == "Tartus")["unread_count"],
            0,
        )

        unread = self.client.patch(
            reverse("report-state", args=[reports[2].id]), {"is_read": False}, format="json"
        )
        self.assertEqual(unread.data, {"is_read": False, "is_bookmarked": False})
        detail = self.client.get(reverse("report-detail", args=[reports[2].id]))
        self.assertFalse(detail.data["is_read"])
        self.assertEqual(
            next(row for row in self.client.get(reverse("report-metadata")).data["governorates"] if row["name"] == "Tartus")["unread_count"],
            1,
        )

    def test_tartus_filtered_counts_match_and_explain_historical_owner(self):
        current_user = User.objects.create_user(
            "tartus-current", password=self.password
        )
        current_rep = Representative.objects.create(
            user=current_user,
            manager=self.manager,
            governorate="Tartus",
        )
        historical_user = User.objects.create_user(
            "tartus-history", password=self.password
        )
        historical_rep = Representative.objects.create(
            user=historical_user,
            manager=self.manager,
            governorate="Tartus",
            is_active=False,
        )
        customer = Doctor.objects.create(
            representative=current_rep,
            area=self.area,
            name="Tartus ownerless customer",
        )
        current = VisitReport.objects.create(
            doctor=customer,
            representative=current_rep,
            visit_date=date(2026, 10, 20),
            report="Current owner report",
        )
        fallback = VisitReport.objects.create(
            doctor=customer,
            representative=None,
            visit_date=date(2026, 10, 20),
            report="Ownerless fallback report",
        )
        historical = VisitReport.objects.create(
            doctor=customer,
            representative=historical_rep,
            visit_date=date(2026, 10, 20),
            report="Historical owner report",
        )
        VisitReportUserState.objects.create(
            report=historical,
            user=self.manager_user,
            is_read=True,
        )

        self.authenticate(self.manager_user)
        selected_params = {
            "view": "all",
            "governorate": "Tartus",
            "representative": current_rep.id,
            "page": 1,
            "page_size": 10,
        }
        selected_list = self.client.get(
            reverse("report-list-create"), selected_params
        )
        selected_metadata = self.client.get(
            reverse("report-metadata"), selected_params
        )
        self.assertEqual(selected_list.data["count"], 2)
        self.assertEqual(
            {row["id"] for row in selected_list.data["results"]},
            {current.id, fallback.id},
        )
        self.assertEqual(selected_metadata.data["total_count"], 2)
        self.assertEqual(selected_metadata.data["unread_count"], 2)

        governorate_params = {
            "view": "all",
            "governorate": "Tartus",
            "page": 1,
            "page_size": 10,
        }
        governorate_list = self.client.get(
            reverse("report-list-create"), governorate_params
        )
        governorate_metadata = self.client.get(
            reverse("report-metadata"), governorate_params
        )
        self.assertEqual(governorate_list.data["count"], 3)
        self.assertEqual(governorate_metadata.data["total_count"], 3)
        self.assertEqual(governorate_metadata.data["unread_count"], 2)
        self.assertEqual(
            {
                row["id"] for row in governorate_list.data["results"]
            } - {current.id, fallback.id},
            {historical.id},
        )
        representatives = self.client.get(
            reverse("representative-list-create"), selected_params
        )
        current_row = next(
            row for row in representatives.data if row["id"] == current_rep.id
        )
        self.assertEqual(current_row["unread_report_count"], 2)

    def test_manager_can_delete_team_report_and_cascade_private_state(self):
        state = VisitReportUserState.objects.create(
            report=self.recent_report,
            user=self.manager_user,
            is_read=True,
            is_bookmarked=True,
        )
        self.authenticate(self.manager_user)
        response = self.client.delete(
            reverse("report-detail", args=[self.recent_report.id])
        )
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)
        self.assertFalse(VisitReport.objects.filter(pk=self.recent_report.id).exists())
        self.assertFalse(VisitReportUserState.objects.filter(pk=state.pk).exists())

    def test_general_manager_can_delete_any_report(self):
        self.authenticate(self.general_user)
        response = self.client.delete(
            reverse("report-detail", args=[self.recent_report.id])
        )
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)

    def test_manager_cannot_delete_other_team_report(self):
        other = VisitReport.objects.get(report="Other manager report")
        self.authenticate(self.manager_user)
        response = self.client.delete(reverse("report-detail", args=[other.id]))
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)
        self.assertTrue(VisitReport.objects.filter(pk=other.id).exists())

    def test_representative_cannot_delete_submitted_report(self):
        self.authenticate(self.rep_user)
        response = self.client.delete(
            reverse("report-detail", args=[self.recent_report.id])
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)
        self.assertTrue(VisitReport.objects.filter(pk=self.recent_report.id).exists())

    def test_representative_can_delete_own_draft(self):
        draft = VisitReport.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            visit_date=timezone.localdate(),
            report="Draft report",
            is_draft=True,
        )
        self.authenticate(self.rep_user)
        response = self.client.delete(reverse("report-detail", args=[draft.id]))
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)
        self.assertFalse(VisitReport.objects.filter(pk=draft.id).exists())

    def test_representative_cannot_delete_another_representatives_draft(self):
        other = VisitReport.objects.create(
            doctor=self.other_doctor,
            representative=self.other_rep,
            visit_date=timezone.localdate(),
            report="Other draft",
            is_draft=True,
        )
        self.authenticate(self.rep_user)
        response = self.client.delete(reverse("report-detail", args=[other.id]))
        self.assertEqual(response.status_code, status.HTTP_404_NOT_FOUND)
        self.assertTrue(VisitReport.objects.filter(pk=other.id).exists())


class AuthenticationTests(CRMAPITestCase):
    def test_login_returns_token_and_role(self):
        response = self.client.post(
            reverse("login"),
            {"username": self.rep_user.username, "password": self.password},
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertTrue(response.data["success"])
        self.assertEqual(response.data["user"]["role"], "representative")
        self.assertTrue(Token.objects.filter(user=self.rep_user).exists())

    def test_login_rejects_missing_invalid_and_roleless_credentials(self):
        missing = self.client.post(reverse("login"), {})
        invalid = self.client.post(
            reverse("login"), {"username": self.rep_user.username, "password": "bad"}
        )
        roleless = User.objects.create_user("roleless", password=self.password)
        no_role = self.client.post(
            reverse("login"), {"username": roleless.username, "password": self.password}
        )
        self.assertEqual(missing.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(invalid.status_code, status.HTTP_401_UNAUTHORIZED)
        self.assertEqual(no_role.status_code, status.HTTP_403_FORBIDDEN)

    def test_login_rejects_disabled_profile(self):
        self.rep.is_active = False
        self.rep.save(update_fields=["is_active"])
        response = self.client.post(
            reverse("login"),
            {"username": self.rep_user.username, "password": self.password},
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_me_requires_authentication_and_returns_current_user(self):
        self.assertEqual(
            self.client.get(reverse("current-user")).status_code,
            status.HTTP_401_UNAUTHORIZED,
        )
        self.authenticate(self.manager_user)
        response = self.client.get(reverse("current-user"))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["user"]["role"], "manager")

    def test_logout_deletes_token(self):
        token = Token.objects.create(user=self.rep_user)
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {token.key}")
        response = self.client.post(reverse("logout"))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertFalse(Token.objects.filter(user=self.rep_user).exists())


class RolePermissionTests(CRMAPITestCase):
    def test_operational_status_defaults_is_visible_filterable_and_scoped(self):
        self.assertEqual(self.doctor.operational_status, "ACTIVE")
        self.assertEqual(self.pharmacy.operational_status, "ACTIVE")

        self.authenticate(self.rep_user)
        doctor_update = self.client.patch(
            reverse("doctor-detail", args=[self.doctor.id]),
            {"operational_status": "CLOSED", "operational_status_note": "مغلق مؤقتا", "rating": "B"},
            format="json",
        )
        pharmacy_update = self.client.patch(
            reverse("pharmacy-detail", args=[self.pharmacy.id]),
            {"operational_status": "INACTIVE_TRAVELLED", "operational_status_note": "سافر"},
            format="json",
        )
        self.assertEqual(doctor_update.status_code, status.HTTP_200_OK)
        self.assertEqual(pharmacy_update.status_code, status.HTTP_200_OK)
        self.assertEqual(doctor_update.data["operational_status"], "CLOSED")
        self.assertEqual(pharmacy_update.data["operational_status"], "INACTIVE_TRAVELLED")
        self.assertEqual(doctor_update.data["rating"], "B")

        detail = self.client.get(reverse("doctor-detail", args=[self.doctor.id]))
        self.assertEqual(detail.data["operational_status_note"], "مغلق مؤقتا")
        filtered = self.client.get(reverse("doctor-list-create"), {"operational_status": "CLOSED"})
        self.assertEqual([row["id"] for row in filtered.data], [self.doctor.id])

        forbidden = self.client.patch(
            reverse("doctor-detail", args=[self.other_doctor.id]),
            {"operational_status": "DECEASED"},
            format="json",
        )
        self.assertEqual(forbidden.status_code, status.HTTP_404_NOT_FOUND)

    def test_general_manager_can_manage_managers_representatives_and_areas(self):
        self.authenticate(self.general_user)
        manager_response = self.client.post(
            reverse("manager-list-create"),
            {"username": "new-manager", "password": self.password, "role": "manager"},
        )
        representative_response = self.client.post(
            reverse("representative-list-create"),
            {"username": "new-rep", "password": self.password, "manager": self.manager.id},
        )
        area_response = self.client.post(reverse("area-list-create"), {"name": "West"})
        self.assertEqual(manager_response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(representative_response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(area_response.status_code, status.HTTP_201_CREATED)

    def test_manager_cannot_manage_accounts_or_areas(self):
        self.authenticate(self.manager_user)
        self.assertEqual(
            self.client.get(reverse("manager-list-create")).status_code,
            status.HTTP_403_FORBIDDEN,
        )
        self.assertEqual(
            self.client.post(reverse("representative-list-create"), {}).status_code,
            status.HTTP_403_FORBIDDEN,
        )
        self.assertEqual(
            self.client.post(reverse("area-list-create"), {"name": "West"}).status_code,
            status.HTTP_403_FORBIDDEN,
        )

    def test_manager_lists_only_own_team_and_can_manage_own_doctor(self):
        self.authenticate(self.manager_user)
        representatives = self.client.get(reverse("representative-list-create"))
        doctors = self.client.get(reverse("doctor-list-create"))
        update = self.client.patch(
            reverse("doctor-detail", args=[self.doctor.id]), {"name": "Updated"}
        )
        self.assertEqual([item["id"] for item in representatives.data], [self.rep.id])
        self.assertEqual([item["id"] for item in doctors.data], [self.doctor.id])
        self.assertEqual(update.status_code, status.HTTP_200_OK)

    def test_representative_has_restricted_customer_patch_and_sees_only_own(self):
        self.authenticate(self.rep_user)
        doctors = self.client.get(reverse("doctor-list-create"))
        update = self.client.patch(
            reverse("doctor-detail", args=[self.doctor.id]), {"name": "Forbidden"}
        )
        create = self.client.post(
            reverse("pharmacy-list-create"), {"name": "Forbidden"}
        )
        self.assertEqual([item["id"] for item in doctors.data], [self.doctor.id])
        self.assertEqual(update.status_code, status.HTTP_400_BAD_REQUEST)
        allowed = self.client.patch(
            reverse("doctor-detail", args=[self.doctor.id]), {"phone": "123"}
        )
        self.assertEqual(allowed.status_code, status.HTTP_200_OK)
        self.assertEqual(create.status_code, status.HTTP_403_FORBIDDEN)

    def test_cross_manager_detail_access_is_hidden(self):
        self.authenticate(self.manager_user)
        for route, object_id in [
            ("representative-detail", self.other_rep.id),
            ("doctor-detail", self.other_doctor.id),
            ("pharmacy-detail", self.other_pharmacy.id),
        ]:
            self.assertEqual(
                self.client.get(reverse(route, args=[object_id])).status_code,
                status.HTTP_404_NOT_FOUND,
            )


class RepresentativeAreaTests(CRMAPITestCase):
    def test_representative_area_name_is_trimmed_and_reused_case_insensitively(self):
        self.authenticate(self.general_user)

        created = self.client.post(
            reverse("representative-list-create"),
            {
                "username": "area-name-rep",
                "password": self.password,
                "first_name": "Area",
                "last_name": "Name",
                "phone": "0500000000",
                "area_name": "  Kafr Sousa  ",
            },
        )
        self.assertEqual(created.status_code, status.HTTP_201_CREATED)
        self.assertEqual(created.data["area_name"], "Kafr Sousa")
        area = Area.objects.get(name="Kafr Sousa")

        reused = self.client.post(
            reverse("representative-list-create"),
            {
                "username": "area-name-rep-two",
                "password": self.password,
                "first_name": "Area",
                "last_name": "Name Two",
                "phone": "0500000001",
                "area_name": "  kAfR sOuSa  ",
            },
        )
        self.assertEqual(reused.status_code, status.HTTP_201_CREATED)
        self.assertEqual(reused.data["area"], area.id)
        self.assertEqual(Area.objects.filter(name__iexact="Kafr Sousa").count(), 1)

        updated = self.client.patch(
            reverse("representative-detail", args=[self.rep.id]),
            {"area_name": "  central  "},
        )
        self.assertEqual(updated.status_code, status.HTTP_200_OK)
        self.assertEqual(updated.data["area"], self.area.id)
        self.assertEqual(
            Representative.objects.get(pk=self.rep.pk).area_id,
            self.area.id,
        )


class StaffLifecycleTests(CRMAPITestCase):
    def test_disabling_staff_preserves_business_history(self):
        gift = Gift.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            gift_type="Sample",
            gift_date=date.today(),
        )
        visit = VisitReport.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            visit_date=date.today(),
            report="Historical visit",
        )
        event = CustomerEvent.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            event_type=CustomerEvent.EVENT_BIRTHDAY,
            title="Historical event",
            event_date=date.today(),
        )
        leave = RepresentativeLeave.objects.create(
            representative=self.rep,
            start_date=date.today(),
            end_date=date.today(),
            reason="Historical leave",
        )
        rep_notification = Notification.objects.create(
            representative=self.rep,
            title="Historical representative notification",
            message="Keep me",
        )
        manager_notification = Notification.objects.create(
            manager=self.manager,
            title="Historical manager notification",
            message="Keep me",
        )

        self.authenticate(self.general_user)
        rep_response = self.client.patch(
            reverse("representative-detail", args=[self.rep.id]),
            {"is_active": False},
        )
        manager_response = self.client.patch(
            reverse("manager-detail", args=[self.manager.id]),
            {"is_active": False},
        )

        self.assertEqual(rep_response.status_code, status.HTTP_200_OK)
        self.assertEqual(manager_response.status_code, status.HTTP_200_OK)
        self.rep.refresh_from_db()
        self.manager.refresh_from_db()
        self.rep_user.refresh_from_db()
        self.manager_user.refresh_from_db()
        self.assertFalse(self.rep.is_active)
        self.assertFalse(self.manager.is_active)
        self.assertFalse(self.rep_user.is_active)
        self.assertFalse(self.manager_user.is_active)
        self.assertEqual(self.rep.manager_id, self.manager.id)
        self.assertTrue(Gift.objects.filter(pk=gift.pk).exists())
        self.assertTrue(VisitReport.objects.filter(pk=visit.pk).exists())
        self.assertTrue(CustomerEvent.objects.filter(pk=event.pk).exists())
        self.assertTrue(RepresentativeLeave.objects.filter(pk=leave.pk).exists())
        self.assertTrue(Notification.objects.filter(pk=rep_notification.pk).exists())
        self.assertTrue(Notification.objects.filter(pk=manager_notification.pk).exists())
        self.assertTrue(Doctor.objects.filter(pk=self.doctor.pk).exists())
        self.assertTrue(Pharmacy.objects.filter(pk=self.pharmacy.pk).exists())

    def test_deleting_representative_with_history_returns_conflict_and_preserves_data(self):
        gift = Gift.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            gift_type="Sample",
            gift_date=date.today(),
        )
        leave = RepresentativeLeave.objects.create(
            representative=self.rep,
            start_date=date.today(),
            end_date=date.today(),
        )
        notification = Notification.objects.create(
            representative=self.rep,
            title="Keep me",
            message="Historical notification",
        )

        self.authenticate(self.general_user)
        response = self.client.delete(
            reverse("representative-detail", args=[self.rep.id])
        )

        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
        self.assertIn("Disable", response.data["detail"])
        self.assertTrue(User.objects.filter(pk=self.rep_user.pk).exists())
        self.assertTrue(Representative.objects.filter(pk=self.rep.pk).exists())
        self.assertTrue(Doctor.objects.filter(pk=self.doctor.pk).exists())
        self.assertTrue(Pharmacy.objects.filter(pk=self.pharmacy.pk).exists())
        self.assertTrue(Gift.objects.filter(pk=gift.pk).exists())
        self.assertTrue(RepresentativeLeave.objects.filter(pk=leave.pk).exists())
        self.assertTrue(Notification.objects.filter(pk=notification.pk).exists())

    def test_deleting_manager_with_assignments_returns_conflict_and_preserves_data(self):
        self.authenticate(self.general_user)
        response = self.client.delete(
            reverse("manager-detail", args=[self.manager.id])
        )

        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
        self.assertIn("disable", response.data["detail"].lower())
        self.assertTrue(User.objects.filter(pk=self.manager_user.pk).exists())
        self.assertTrue(Manager.objects.filter(pk=self.manager.pk).exists())
        self.assertEqual(
            Representative.objects.get(pk=self.rep.pk).manager_id,
            self.manager.id,
        )

    def test_unused_staff_accounts_can_be_deleted(self):
        manager_user = User.objects.create_user("unused-manager", password=self.password)
        manager = Manager.objects.create(user=manager_user)
        rep_user = User.objects.create_user("unused-rep", password=self.password)
        rep = Representative.objects.create(user=rep_user)

        self.authenticate(self.general_user)
        manager_response = self.client.delete(
            reverse("manager-detail", args=[manager.id])
        )
        rep_response = self.client.delete(
            reverse("representative-detail", args=[rep.id])
        )

        self.assertEqual(manager_response.status_code, status.HTTP_204_NO_CONTENT)
        self.assertEqual(rep_response.status_code, status.HTTP_204_NO_CONTENT)
        self.assertFalse(User.objects.filter(pk=manager_user.pk).exists())
        self.assertFalse(Manager.objects.filter(pk=manager.pk).exists())
        self.assertFalse(User.objects.filter(pk=rep_user.pk).exists())
        self.assertFalse(Representative.objects.filter(pk=rep.pk).exists())

    def test_unassigned_representative_can_be_created_and_edited(self):
        self.authenticate(self.general_user)
        created = self.client.post(
            reverse("representative-list-create"),
            {
                "username": "unassigned-rep",
                "password": self.password,
                "area": self.area.id,
                "manager": None,
            },
            format="json",
        )
        self.assertEqual(created.status_code, status.HTTP_201_CREATED)
        representative_id = created.data["id"]
        self.assertIsNone(created.data["manager"])

        updated = self.client.patch(
            reverse("representative-detail", args=[representative_id]),
            {"manager": None},
            format="json",
        )
        self.assertEqual(updated.status_code, status.HTTP_200_OK)
        self.assertIsNone(updated.data["manager"])

    def test_manager_cannot_access_another_managers_representative_mutations(self):
        self.authenticate(self.manager_user)
        update = self.client.patch(
            reverse("representative-detail", args=[self.other_rep.id]),
            {"phone": "blocked"},
        )
        delete = self.client.delete(
            reverse("representative-detail", args=[self.other_rep.id])
        )
        self.assertEqual(update.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(delete.status_code, status.HTTP_403_FORBIDDEN)


class RolePermissionCustomerTests(CRMAPITestCase):

    def test_manager_customer_update_allowed_but_create_delete_forbidden(self):
        self.authenticate(self.manager_user)

        for list_route, detail_route, customer in [
            ("doctor-list-create", "doctor-detail", self.doctor),
            ("pharmacy-list-create", "pharmacy-detail", self.pharmacy),
        ]:
            self.assertEqual(
                self.client.post(
                    reverse(list_route),
                    {"name": "No"},
                ).status_code,
                status.HTTP_403_FORBIDDEN,
            )

            self.assertEqual(
                self.client.patch(
                    reverse(detail_route, args=[customer.id]),
                    {"phone": "555"},
                ).status_code,
                status.HTTP_200_OK,
            )

            self.assertEqual(
                self.client.delete(
                    reverse(detail_route, args=[customer.id]),
                ).status_code,
                status.HTTP_403_FORBIDDEN,
            )

    def test_representative_customer_admin_fields_are_blocked(self):
        self.authenticate(self.rep_user)

        for route, customer in [
            ("doctor-detail", self.doctor),
            ("pharmacy-detail", self.pharmacy),
        ]:
            response = self.client.patch(
                reverse(route, args=[customer.id]),
                {
                    "area": self.other_area.id,
                    "representative": self.other_rep.id,
                },
            )

            self.assertEqual(
                response.status_code,
                status.HTTP_400_BAD_REQUEST,
            )

            customer.refresh_from_db()

            self.assertEqual(customer.area, self.area)
            self.assertEqual(
                customer.representative,
                self.rep,
            )

    def test_general_manager_retains_customer_crud(self):
        self.authenticate(self.general_user)

        created = self.client.post(
            reverse("doctor-list-create"),
            {
                "name": "Admin Doctor",
                "representative": self.rep.id,
                "area": self.area.id,
                "is_supportive": True,
            },
        )

        self.assertEqual(
            created.status_code,
            status.HTTP_201_CREATED,
        )

        detail = reverse(
            "doctor-detail",
            args=[created.data["id"]],
        )

        self.assertEqual(
            self.client.patch(
                detail,
                {"phone": "999"},
            ).status_code,
            status.HTTP_200_OK,
        )

        self.assertEqual(
            self.client.delete(detail).status_code,
            status.HTTP_204_NO_CONTENT,
        )


class CustomerValidationTests(CRMAPITestCase):
    def test_doctor_requires_reason_when_not_supportive(self):
        self.authenticate(self.general_user)
        response = self.client.post(
            reverse("doctor-list-create"),
            {"name": "Unsupported", "representative": self.rep.id, "is_supportive": False},
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("not_supportive_reason", response.data)

    def test_pharmacy_clears_reason_when_supportive(self):
        self.authenticate(self.general_user)
        response = self.client.post(
            reverse("pharmacy-list-create"),
            {
                "name": "Supportive Pharmacy",
                "representative": self.rep.id,
                "is_supportive": True,
                "not_supportive_reason": "obsolete",
            },
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertIsNone(response.data["not_supportive_reason"])

    def test_omitted_support_status_is_not_specified_for_both_customers(self):
        self.authenticate(self.general_user)

        doctor = self.client.post(
            reverse("doctor-list-create"),
            {
                "name": "Unspecified Doctor",
                "representative": self.rep.id,
                "area": self.area.id,
            },
        )
        pharmacy = self.client.post(
            reverse("pharmacy-list-create"),
            {
                "name": "Unspecified Pharmacy",
                "representative": self.rep.id,
                "area": self.area.id,
            },
        )

        self.assertEqual(doctor.status_code, status.HTTP_201_CREATED)
        self.assertEqual(pharmacy.status_code, status.HTTP_201_CREATED)
        self.assertIsNone(doctor.data["is_supportive"])
        self.assertIsNone(pharmacy.data["is_supportive"])

    def test_manager_cannot_create_customer_for_another_team(self):
        self.authenticate(self.manager_user)
        response = self.client.post(
            reverse("doctor-list-create"),
            {
                "name": "Cross Team",
                "representative": self.other_rep.id,
                "is_supportive": True,
            },
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)


class ReportTests(CRMAPITestCase):
    def report_payload(self, **overrides):
        payload = {
            "doctor": self.doctor.id,
            "visit_date": "2026-08-15",
            "report": "Visit report",
        }
        payload.update(overrides)
        return {key: value for key, value in payload.items() if value is not None}

    def test_general_manager_doctor_report_derives_representative(self):
        self.authenticate(self.general_user)
        response = self.client.post(
            reverse("report-list-create"),
            self.report_payload(),
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        report = VisitReport.objects.get(id=response.data["id"])
        self.assertEqual(report.representative, self.doctor.representative)

    def test_general_manager_pharmacy_report_derives_representative(self):
        self.authenticate(self.general_user)
        response = self.client.post(
            reverse("report-list-create"),
            self.report_payload(doctor=None, pharmacy=self.pharmacy.id),
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        report = VisitReport.objects.get(id=response.data["id"])
        self.assertEqual(report.representative, self.pharmacy.representative)

    def test_general_manager_rejects_mismatched_doctor_representative(self):
        self.authenticate(self.general_user)
        response = self.client.post(
            reverse("report-list-create"),
            self.report_payload(representative=self.other_rep.id),
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_general_manager_rejects_mismatched_pharmacy_representative(self):
        self.authenticate(self.general_user)
        response = self.client.post(
            reverse("report-list-create"),
            self.report_payload(
                doctor=None,
                pharmacy=self.pharmacy.id,
                representative=self.other_rep.id,
            ),
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_patch_customer_derives_new_representative(self):
        report = VisitReport.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            visit_date=date(2026, 8, 15),
            report="Original",
        )
        self.authenticate(self.general_user)
        response = self.client.patch(
            reverse("report-detail", args=[report.id]),
            {"doctor": self.other_doctor.id},
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        report.refresh_from_db()
        self.assertEqual(report.representative, self.other_rep)

    def test_patch_rejects_explicit_mismatched_representative(self):
        report = VisitReport.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            visit_date=date(2026, 8, 15),
            report="Original",
        )
        self.authenticate(self.general_user)
        response = self.client.patch(
            reverse("report-detail", args=[report.id]),
            {"representative": self.other_rep.id},
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_report_api_rejects_customer_without_representative(self):
        unassigned_doctor = Doctor.objects.create(
            name="Unassigned Doctor",
            area=self.area,
            is_supportive=True,
        )
        self.authenticate(self.general_user)
        response = self.client.post(
            reverse("report-list-create"),
            self.report_payload(doctor=unassigned_doctor.id),
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertFalse(
            VisitReport.objects.filter(doctor=unassigned_doctor).exists()
        )

    def test_representative_creation_forces_ownership_and_draft_is_listed(self):
        self.authenticate(self.rep_user)
        response = self.client.post(
            reverse("report-list-create"),
            {
                "doctor": self.doctor.id,
                "representative": self.other_rep.id,
                "visit_date": "2026-08-15",
                "report": "Draft report",
                "is_draft": True,
            },
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        report = VisitReport.objects.get(id=response.data["id"])
        self.assertEqual(report.representative, self.rep)
        drafts = self.client.get(reverse("draft-report-list"))
        self.assertEqual([item["id"] for item in drafts.data], [report.id])

    def test_report_rejects_cross_owner_customer(self):
        self.authenticate(self.rep_user)
        response = self.client.post(
            reverse("report-list-create"),
            {
                "doctor": self.other_doctor.id,
                "visit_date": "2026-08-15",
                "report": "Forbidden",
            },
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_manager_cannot_access_other_team_report(self):
        report = VisitReport.objects.create(
            doctor=self.other_doctor,
            representative=self.other_rep,
            visit_date=date(2026, 8, 15),
            report="Other team",
        )
        self.authenticate(self.manager_user)
        self.assertEqual(
            self.client.get(reverse("report-detail", args=[report.id])).status_code,
            status.HTTP_404_NOT_FOUND,
        )
    def test_report_api_does_not_require_or_expose_retired_fields(self):
        self.authenticate(self.rep_user)

        response = self.client.post(
            reverse("report-list-create"),
            {
                "doctor": self.doctor.id,
                "visit_date": "2026-08-15",
                "report": "Contract report",
            },
        )

        self.assertEqual(
            response.status_code,
            status.HTTP_201_CREATED,
        )

        self.assertNotIn(
            "visit_rating",
            response.data,
        )

        self.assertNotIn(
            "notes",
            response.data,
        )


class GiftRecurrenceTests(CRMAPITestCase):
    def _create_via_api(self, frequency, gift_date):
        self.authenticate(self.rep_user)
        response = self.client.post(
            reverse("gift-list-create"),
            {
                "doctor": self.doctor.id,
                "gift_type": "Sample",
                "gift_date": gift_date.isoformat(),
                "is_periodic": True,
                "recurrence_frequency": frequency,
            },
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        return Gift.objects.get(id=response.data["id"])

    def test_weekly_monthly_and_three_month_initial_recurrence(self):
        weekly = self._create_via_api(Gift.RECURRENCE_WEEKLY, date(2026, 1, 31))
        monthly = self._create_via_api(Gift.RECURRENCE_MONTHLY, date(2026, 1, 31))
        quarterly = self._create_via_api(
            Gift.RECURRENCE_EVERY_THREE_MONTHS, date(2026, 11, 30)
        )
        self.assertEqual(weekly.next_reminder_date, date(2026, 2, 7))
        self.assertEqual(monthly.next_reminder_date, date(2026, 2, 28))
        self.assertEqual(quarterly.next_reminder_date, date(2027, 2, 28))

    def test_four_six_and_yearly_recurrence_choices_generate_dates(self):
        four = self._create_via_api(Gift.RECURRENCE_EVERY_FOUR_MONTHS, date(2026, 1, 31))
        six = self._create_via_api(Gift.RECURRENCE_EVERY_SIX_MONTHS, date(2026, 1, 31))
        year = self._create_via_api(Gift.RECURRENCE_YEARLY, date(2026, 2, 28))
        self.assertEqual(four.next_reminder_date, date(2026, 5, 31))
        self.assertEqual(six.next_reminder_date, date(2026, 7, 31))
        self.assertEqual(year.next_reminder_date, date(2027, 2, 28))

    def test_delete_pending_gift_cancels_and_preserves_delivered_history(self):
        pending = Gift.objects.create(
            doctor=self.doctor, representative=self.rep, gift_type="Pending",
            gift_date=date(2026, 12, 1), delivered=False,
        )
        delivered = Gift.objects.create(
            doctor=self.doctor, representative=self.rep, gift_type="Delivered",
            gift_date=date(2026, 1, 1), delivered=True,
        )
        self.authenticate(self.rep_user)
        response = self.client.delete(reverse("gift-detail", args=[pending.id]))
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)
        pending.refresh_from_db()
        self.assertTrue(pending.cancelled)
        self.assertTrue(Gift.objects.filter(pk=delivered.pk, delivered=True).exists())

    def test_delete_recurring_cancels_future_instances_only(self):
        current = self._create_via_api(Gift.RECURRENCE_MONTHLY, date(2026, 12, 1))
        future = Gift.objects.create(
            doctor=self.doctor, representative=self.rep, gift_type="Sample",
            gift_date=date(2027, 1, 1), is_periodic=True,
            recurrence_frequency=Gift.RECURRENCE_MONTHLY,
            recurrence_series_id=current.recurrence_series_id,
        )
        delivered = Gift.objects.create(
            doctor=self.doctor, representative=self.rep, gift_type="Sample",
            gift_date=date(2026, 1, 1), is_periodic=True,
            recurrence_frequency=Gift.RECURRENCE_MONTHLY, delivered=True,
        )
        self.authenticate(self.rep_user)
        self.assertEqual(self.client.delete(reverse("gift-detail", args=[current.id])).status_code, 204)
        self.assertTrue(Gift.objects.get(pk=current.pk).cancelled)
        self.assertTrue(Gift.objects.get(pk=future.pk).cancelled)
        self.assertFalse(Gift.objects.get(pk=delivered.pk).cancelled)

    def test_same_frequency_series_cancel_independently(self):
        first = self._create_via_api(Gift.RECURRENCE_MONTHLY, date(2026, 12, 1))
        second = self._create_via_api(Gift.RECURRENCE_MONTHLY, date(2026, 12, 15))
        self.assertNotEqual(first.recurrence_series_id, second.recurrence_series_id)
        self.authenticate(self.rep_user)
        self.assertEqual(self.client.delete(reverse("gift-detail", args=[first.id])).status_code, 204)
        first.refresh_from_db()
        second.refresh_from_db()
        self.assertTrue(first.cancelled)
        self.assertFalse(second.cancelled)

    def test_generation_does_not_advance_occurrence_recurrence(self):
        today = date(2026, 8, 15)
        gifts = []
        for frequency in [
            Gift.RECURRENCE_WEEKLY,
            Gift.RECURRENCE_MONTHLY,
            Gift.RECURRENCE_EVERY_THREE_MONTHS,
        ]:
            gifts.append(
                Gift.objects.create(
                    doctor=self.doctor,
                    representative=self.rep,
                    gift_type=frequency,
                    gift_date=date(2025, 1, 15),
                    is_periodic=True,
                    recurrence_frequency=frequency,
                    next_reminder_date=today,
                )
            )
        with patch("crm.services.timezone.localdate", return_value=today):
            generate_due_notifications()
        for gift in gifts:
            gift.refresh_from_db()
            self.assertEqual(gift.next_reminder_date, today)

    def test_status_uses_current_occurrence_gift_date(self):
        today = date(2026, 8, 15)
        overdue = Gift(
            doctor=self.doctor, representative=self.rep, gift_type="Past",
            gift_date=date(2026, 8, 1), next_reminder_date=date(2026, 9, 1),
            is_periodic=True, delivered=False,
        )
        upcoming = Gift(
            doctor=self.doctor, representative=self.rep, gift_type="Future",
            gift_date=date(2026, 8, 16), delivered=False,
        )
        completed = Gift(
            doctor=self.doctor, representative=self.rep, gift_type="Done",
            gift_date=date(2025, 1, 1), delivered=True,
        )
        with patch("crm.serializers.timezone.localdate", return_value=today):
            self.assertEqual(GiftSerializer(overdue).data["status"], "overdue")
            self.assertEqual(GiftSerializer(upcoming).data["status"], "upcoming")
            self.assertEqual(GiftSerializer(completed).data["status"], "completed")

    def test_overdue_occurrence_notification_is_idempotent(self):
        today = date(2026, 8, 15)
        Gift.objects.create(
            doctor=self.doctor, representative=self.rep, gift_type="Yesterday",
            gift_date=today - timedelta(days=1), delivered=False,
        )
        with patch("crm.services.timezone.localdate", return_value=today):
            self.assertEqual(generate_due_notifications(), 2)
            self.assertEqual(generate_due_notifications(), 0)
        self.assertEqual(Notification.objects.filter(notification_type=Notification.TYPE_GIFT).count(), 2)

    def test_due_reminder_endpoint_uses_gift_date(self):
        today = date(2026, 8, 15)
        overdue = Gift.objects.create(
            doctor=self.doctor, representative=self.rep, gift_type="Overdue",
            gift_date=today - timedelta(days=1),
            next_reminder_date=date(2026, 9, 1), delivered=False,
        )
        Gift.objects.create(
            doctor=self.doctor, representative=self.rep, gift_type="Future",
            gift_date=today + timedelta(days=1), delivered=False,
        )
        self.authenticate(self.rep_user)
        with patch("crm.views.timezone.localdate", return_value=today):
            response = self.client.get(reverse("due-gift-reminder-list"))
        self.assertEqual([item["id"] for item in response.data], [overdue.id])

    def test_periodic_delivery_creates_one_future_occurrence(self):
        gift = self._create_via_api(Gift.RECURRENCE_MONTHLY, date(2026, 8, 31))
        url = reverse("gift-detail", args=[gift.id])
        first = self.client.patch(url, {"delivered": True})
        second = self.client.patch(url, {"delivered": True})
        self.assertEqual(first.status_code, status.HTTP_200_OK)
        self.assertEqual(second.status_code, status.HTTP_200_OK)
        gift.refresh_from_db()
        self.assertTrue(gift.delivered)
        future = Gift.objects.exclude(pk=gift.pk)
        self.assertEqual(future.count(), 1)
        self.assertEqual(future.get().gift_date, date(2026, 9, 30))
        self.assertFalse(future.get().delivered)
        self.assertEqual(future.get().generated_from, gift)

    def test_identical_manual_gifts_can_generate_independent_successors(self):
        gifts = [
            self._create_via_api(
                Gift.RECURRENCE_MONTHLY,
                date(2026, 8, 31),
            )
            for _ in range(2)
        ]

        for gift in gifts:
            response = self.client.patch(
                reverse("gift-detail", args=[gift.id]),
                {"delivered": True},
            )
            self.assertEqual(response.status_code, status.HTTP_200_OK)

        successors = Gift.objects.filter(generated_from__in=gifts)
        self.assertEqual(successors.count(), 2)
        self.assertEqual(
            set(successors.values_list("generated_from_id", flat=True)),
            {gift.id for gift in gifts},
        )

    def test_repeated_delivery_does_not_create_another_successor(self):
        gift = self._create_via_api(
            Gift.RECURRENCE_MONTHLY,
            date(2026, 8, 31),
        )
        url = reverse("gift-detail", args=[gift.id])

        self.assertEqual(
            self.client.patch(url, {"delivered": True}).status_code,
            status.HTTP_200_OK,
        )
        self.assertEqual(
            self.client.patch(url, {"delivered": True}).status_code,
            status.HTTP_200_OK,
        )
        self.assertEqual(Gift.objects.filter(generated_from=gift).count(), 1)

    def test_changing_periodic_gift_date_recalculates_reminder(self):
        gift = self._create_via_api(
            Gift.RECURRENCE_MONTHLY,
            date(2026, 1, 31),
        )

        response = self.client.patch(
            reverse("gift-detail", args=[gift.id]),
            {"gift_date": "2026-02-28"},
        )

        self.assertEqual(
            response.status_code,
            status.HTTP_200_OK,
        )

        gift.refresh_from_db()

        self.assertEqual(
            gift.next_reminder_date,
            date(2026, 3, 28),
        )

    def test_changing_recurrence_frequency_recalculates_reminder(self):
        gift = self._create_via_api(
            Gift.RECURRENCE_MONTHLY,
            date(2026, 2, 28),
        )

        response = self.client.patch(
            reverse("gift-detail", args=[gift.id]),
            {
                "recurrence_frequency":
                    Gift.RECURRENCE_WEEKLY,
            },
        )

        self.assertEqual(
            response.status_code,
            status.HTTP_200_OK,
        )

        gift.refresh_from_db()

        self.assertEqual(
            gift.next_reminder_date,
            date(2026, 3, 7),
        )

    def test_disabling_periodic_schedule_clears_recurrence(self):
        gift = self._create_via_api(
            Gift.RECURRENCE_MONTHLY,
            date(2026, 1, 31),
        )

        response = self.client.patch(
            reverse("gift-detail", args=[gift.id]),
            {"is_periodic": False},
        )

        self.assertEqual(
            response.status_code,
            status.HTTP_200_OK,
        )

        gift.refresh_from_db()

        self.assertEqual(
            gift.recurrence_frequency,
            Gift.RECURRENCE_NONE,
        )

        self.assertIsNone(
            gift.next_reminder_date,
        )
    def test_manager_gift_and_event_access_is_team_read_only(self):
        gift = Gift.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            gift_type="Team gift",
            gift_date=date(2026, 8, 15),
        )

        event = CustomerEvent.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            event_type=CustomerEvent.EVENT_BIRTHDAY,
            title="Team event",
            event_date=date(2026, 8, 15),
        )

        self.authenticate(self.manager_user)

        for list_route, detail_route, obj in [
            ("gift-list-create", "gift-detail", gift),
            (
                "customer-event-list-create",
                "customer-event-detail",
                event,
            ),
        ]:
            listing = self.client.get(
                reverse(list_route)
            )

            self.assertIn(
                obj.id,
                [item["id"] for item in listing.data],
            )

            self.assertEqual(
                self.client.post(
                    reverse(list_route),
                    {},
                ).status_code,
                status.HTTP_403_FORBIDDEN,
            )

            detail = reverse(
                detail_route,
                args=[obj.id],
            )

            self.assertEqual(
                self.client.patch(
                    detail,
                    {"notes": "No"},
                ).status_code,
                status.HTTP_403_FORBIDDEN,
            )

            self.assertEqual(
                self.client.delete(
                    detail
                ).status_code,
                status.HTTP_403_FORBIDDEN,
            )

    def test_general_manager_retains_gift_and_event_crud(self):
        self.authenticate(self.general_user)

        gift = self.client.post(
            reverse("gift-list-create"),
            {
                "doctor": self.doctor.id,
                "representative": self.rep.id,
                "gift_type": "Admin gift",
                "gift_date": "2026-08-15",
            },
        )

        event = self.client.post(
            reverse("customer-event-list-create"),
            {
                "doctor": self.doctor.id,
                "representative": self.rep.id,
                "event_type": "birthday",
                "title": "Admin event",
                "event_date": "2026-08-15",
            },
        )

        self.assertEqual(
            gift.status_code,
            status.HTTP_201_CREATED,
        )

        self.assertEqual(
            event.status_code,
            status.HTTP_201_CREATED,
        )

        for route, response in [
            ("gift-detail", gift),
            ("customer-event-detail", event),
        ]:
            detail = reverse(
                route,
                args=[response.data["id"]],
            )

            self.assertEqual(
                self.client.patch(
                    detail,
                    {"notes": "Updated"},
                ).status_code,
                status.HTTP_200_OK,
            )

            self.assertEqual(
                self.client.delete(
                    detail
                ).status_code,
                status.HTTP_204_NO_CONTENT,
            )

class CustomerEventTests(CRMAPITestCase):
    def test_representative_event_ownership_and_cross_customer_validation(self):
        self.authenticate(self.rep_user)
        valid = self.client.post(
            reverse("customer-event-list-create"),
            {
                "doctor": self.doctor.id,
                "title": "Birthday",
                "event_type": "birthday",
                "event_date": "2020-08-15",
                "repeats_annually": True,
            },
        )
        invalid = self.client.post(
            reverse("customer-event-list-create"),
            {
                "doctor": self.other_doctor.id,
                "title": "Other",
                "event_date": "2026-08-15",
            },
        )
        self.assertEqual(valid.status_code, status.HTTP_201_CREATED)
        self.assertEqual(valid.data["representative"], self.rep.id)
        self.assertEqual(invalid.status_code, status.HTTP_400_BAD_REQUEST)

    def test_today_endpoint_includes_annual_event_from_prior_year(self):
        CustomerEvent.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            title="Annual",
            event_date=date(2020, 8, 15),
            repeats_annually=True,
        )
        self.authenticate(self.rep_user)
        with patch("crm.views.timezone.localdate", return_value=date(2026, 8, 15)):
            response = self.client.get(reverse("today-customer-events"))
        self.assertEqual(len(response.data), 1)

    def test_upcoming_and_dashboard_include_annual_event_across_year_boundary(self):
        event = CustomerEvent.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            title="January anniversary",
            event_date=date(2020, 1, 5),
            repeats_annually=True,
        )
        self.authenticate(self.rep_user)
        with patch("crm.views.timezone.localdate", return_value=date(2026, 12, 20)):
            upcoming = self.client.get(reverse("upcoming-customer-events"))
            dashboard = self.client.get(reverse("dashboard-summary"))
        self.assertEqual([item["id"] for item in upcoming.data], [event.id])
        self.assertEqual(dashboard.data["upcoming_events_count"], 1)


class LeaveTests(CRMAPITestCase):
    def test_representative_can_create_only_own_leave(self):
        self.authenticate(self.rep_user)
        response = self.client.post(
            reverse("representative-leave-list-create"),
            {
                "representative": self.other_rep.id,
                "start_date": "2026-09-01",
                "end_date": "2026-09-02",
            },
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        leave = RepresentativeLeave.objects.get(id=response.data["id"])
        self.assertEqual(leave.representative, self.rep)
        self.assertEqual(leave.representative, self.rep)

    def test_manager_leave_access_is_read_only_and_scoped(self):
        own = RepresentativeLeave.objects.create(
            representative=self.rep,
            start_date=date(2026, 9, 1),
            end_date=date(2026, 9, 2),
        )
        other = RepresentativeLeave.objects.create(
            representative=self.other_rep,
            start_date=date(2026, 9, 1),
            end_date=date(2026, 9, 2),
        )
        self.authenticate(self.manager_user)
        accepted = self.client.patch(
            reverse("representative-leave-detail", args=[own.id]),
            {"reason": "Changed"},
        )
        denied = self.client.patch(
            reverse("representative-leave-detail", args=[other.id]),
            {"reason": "Changed"},
        )
        self.assertEqual(accepted.status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(denied.status_code, status.HTTP_403_FORBIDDEN)

    def test_representative_can_edit_own_leave(self):
        leave = RepresentativeLeave.objects.create(
            representative=self.rep,
            start_date=date(2026, 9, 1),
            end_date=date(2026, 9, 2),
        )
        self.authenticate(self.rep_user)
        response = self.client.patch(
            reverse("representative-leave-detail", args=[leave.id]),
            {"reason": "Personal"},
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
    def test_leave_api_does_not_require_or_expose_retired_workflow_fields(self):
        self.authenticate(self.rep_user)

        response = self.client.post(
            reverse(
                "representative-leave-list-create"
            ),
            {
                "start_date": "2026-09-01",
                "end_date": "2026-09-02",
            },
        )

        self.assertEqual(
            response.status_code,
            status.HTTP_201_CREATED,
        )

        self.assertNotIn(
            "status",
            response.data,
        )

        self.assertNotIn(
            "manager_notes",
            response.data,
        )


class NotificationTests(CRMAPITestCase):
    def setUp(self):
        self.own = Notification.objects.create(
            representative=self.rep,
            notification_type=Notification.TYPE_OTHER,
            title="Own",
            message="Own notification",
        )
        self.other = Notification.objects.create(
            representative=self.other_rep,
            notification_type=Notification.TYPE_OTHER,
            title="Other",
            message="Other notification",
        )
        self.manager_notification = Notification.objects.create(
            manager=self.manager,
            notification_type=Notification.TYPE_OTHER,
            title="Manager",
            message="Manager notification",
        )
        self.other_manager_notification = Notification.objects.create(
            manager=self.other_manager,
            notification_type=Notification.TYPE_OTHER,
            title="Other manager",
            message="Other manager notification",
        )
        self.general_notification = Notification.objects.create(
            manager=self.general_manager,
            notification_type=Notification.TYPE_OTHER,
            title="General manager",
            message="General manager notification",
        )
        self.profileless_superuser = User.objects.create_superuser(
            "profileless-superuser",
            password=self.password,
        )

    def test_general_manager_list_is_scoped_to_explicit_recipient(self):
        self.authenticate(self.general_user)
        response = self.client.get(reverse("notification-list"))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(
            {notification["id"] for notification in response.data},
            {self.general_notification.id},
        )

    def test_general_manager_unread_count_and_mark_all_are_scoped(self):
        self.authenticate(self.general_user)
        count = self.client.get(reverse("notification-unread-count"))
        marked = self.client.patch(reverse("notification-mark-all-read"))
        self.general_notification.refresh_from_db()
        self.own.refresh_from_db()
        self.manager_notification.refresh_from_db()
        self.other_manager_notification.refresh_from_db()
        self.assertEqual(count.data["unread_count"], 1)
        self.assertEqual(marked.data["updated_count"], 1)
        self.assertTrue(self.general_notification.is_read)
        self.assertFalse(self.own.is_read)
        self.assertFalse(self.manager_notification.is_read)
        self.assertFalse(self.other_manager_notification.is_read)

    def test_general_manager_mark_one_and_detail_are_scoped(self):
        self.authenticate(self.general_user)
        own_detail = self.client.get(
            reverse("notification-detail", args=[self.general_notification.id])
        )
        unrelated_detail = self.client.get(
            reverse("notification-detail", args=[self.manager_notification.id])
        )
        own_read = self.client.patch(
            reverse("notification-mark-read", args=[self.general_notification.id])
        )
        unrelated_read = self.client.patch(
            reverse("notification-mark-read", args=[self.other.id])
        )
        self.assertEqual(own_detail.status_code, status.HTTP_200_OK)
        self.assertEqual(unrelated_detail.status_code, status.HTTP_404_NOT_FOUND)
        self.assertEqual(own_read.status_code, status.HTTP_200_OK)
        self.assertEqual(unrelated_read.status_code, status.HTTP_404_NOT_FOUND)

    def test_profileless_superuser_has_no_notification_access(self):
        self.authenticate(self.profileless_superuser)
        listed = self.client.get(reverse("notification-list"))
        count = self.client.get(reverse("notification-unread-count"))
        marked_all = self.client.patch(reverse("notification-mark-all-read"))
        detail = self.client.get(
            reverse("notification-detail", args=[self.general_notification.id])
        )
        marked_one = self.client.patch(
            reverse("notification-mark-read", args=[self.general_notification.id])
        )
        self.assertEqual(listed.status_code, status.HTTP_200_OK)
        self.assertEqual(listed.data, [])
        self.assertEqual(count.data["unread_count"], 0)
        self.assertEqual(marked_all.data["updated_count"], 0)
        self.assertEqual(detail.status_code, status.HTTP_404_NOT_FOUND)
        self.assertEqual(marked_one.status_code, status.HTTP_404_NOT_FOUND)

    def test_notification_object_permission_is_recipient_scoped(self):
        permission = NotificationAccessPermission()
        gm_request = SimpleNamespace(user=self.general_user)
        superuser_request = SimpleNamespace(user=self.profileless_superuser)
        self.assertTrue(
            permission.has_object_permission(
                gm_request, None, self.general_notification
            )
        )
        self.assertFalse(
            permission.has_object_permission(
                gm_request, None, self.manager_notification
            )
        )
        self.assertFalse(
            permission.has_object_permission(
                superuser_request, None, self.general_notification
            )
        )

    def test_manager_list_remains_scoped_to_own_notifications(self):
        self.authenticate(self.manager_user)
        response = self.client.get(reverse("notification-list"))
        self.assertEqual(
            {notification["id"] for notification in response.data},
            {self.manager_notification.id},
        )

    def test_leave_creation_creates_visible_general_manager_notification(self):
        self.authenticate(self.rep_user)
        created = self.client.post(
            reverse("representative-leave-list-create"),
            {
                "start_date": "2026-09-10",
                "end_date": "2026-09-11",
                "reason": "Leave recipient test",
            },
        )
        self.assertEqual(created.status_code, status.HTTP_201_CREATED)
        self.authenticate(self.general_user)
        response = self.client.get(
            reverse("notification-list"),
            {"type": Notification.TYPE_LEAVE},
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(len(response.data), 1)
        self.assertEqual(response.data[0]["manager"], self.general_manager.id)

    def test_representative_read_unread_operations_are_scoped(self):
        self.authenticate(self.rep_user)
        count = self.client.get(reverse("notification-unread-count"))
        marked = self.client.patch(reverse("notification-mark-read", args=[self.own.id]))
        denied = self.client.patch(reverse("notification-mark-read", args=[self.other.id]))
        self.assertEqual(count.data["unread_count"], 1)
        self.assertEqual(marked.status_code, status.HTTP_200_OK)
        self.assertEqual(denied.status_code, status.HTTP_404_NOT_FOUND)

    def test_mark_all_read_does_not_change_other_team(self):
        self.authenticate(self.rep_user)
        response = self.client.patch(reverse("notification-mark-all-read"))
        self.own.refresh_from_db()
        self.other.refresh_from_db()
        self.assertEqual(response.data["updated_count"], 1)
        self.assertTrue(self.own.is_read)
        self.assertFalse(self.other.is_read)

    def test_representative_cannot_generate_global_notifications(self):
        self.authenticate(self.rep_user)
        response = self.client.post(reverse("generate-due-notifications"))
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_manager_cannot_generate_global_notifications(self):
        self.authenticate(self.manager_user)
        response = self.client.post(reverse("generate-due-notifications"))
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_general_manager_can_generate_global_notifications(self):
        self.authenticate(self.general_user)
        response = self.client.post(reverse("generate-due-notifications"))
        self.assertEqual(response.status_code, status.HTTP_200_OK)

    def test_generation_is_idempotent_for_events(self):
        today = date(2026, 8, 15)
        CustomerEvent.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            event_type=CustomerEvent.EVENT_BIRTHDAY,
            title="Birthday",
            event_date=today,
        )
        with patch("crm.services.timezone.localdate", return_value=today):
            first = generate_due_notifications()
            second = generate_due_notifications()
        self.assertEqual(first, 2)
        self.assertEqual(second, 0)

    def test_identical_gift_sources_create_separate_notifications(self):
        today = date(2026, 8, 15)
        gifts = [
            Gift.objects.create(
                doctor=self.doctor,
                representative=self.rep,
                gift_type="Identical",
                gift_date=today,
            )
            for _ in range(2)
        ]
        with patch("crm.services.timezone.localdate", return_value=today):
            self.assertEqual(generate_due_notifications(), 4)
            self.assertEqual(generate_due_notifications(), 0)
        for gift in gifts:
            source_key = f"gift:{gift.id}:gift:{today.isoformat()}"
            self.assertEqual(
                Notification.objects.filter(source_key=source_key).count(),
                2,
            )

    def test_identical_event_sources_create_separate_notifications(self):
        today = date(2026, 8, 15)
        events = [
            CustomerEvent.objects.create(
                doctor=self.doctor,
                representative=self.rep,
                event_type=CustomerEvent.EVENT_BIRTHDAY,
                title="Identical birthday",
                event_date=today,
            )
            for _ in range(2)
        ]
        with patch("crm.services.timezone.localdate", return_value=today):
            self.assertEqual(generate_due_notifications(), 4)
            self.assertEqual(generate_due_notifications(), 0)
        for event in events:
            source_key = f"event:{event.id}:birthday:{today.isoformat()}"
            self.assertEqual(
                Notification.objects.filter(source_key=source_key).count(),
                2,
            )

    def test_leave_notifications_keep_manager_and_active_gm_recipients(self):
        self.authenticate(self.rep_user)
        response = self.client.post(
            reverse("representative-leave-list-create"),
            {
                "start_date": "2026-09-01",
                "end_date": "2026-09-02",
                "reason": "Leave",
            },
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        source_key = (
            f"leave:{response.data['id']}:leave:2026-09-01"
        )
        notifications = Notification.objects.filter(source_key=source_key)
        self.assertEqual(
            set(notifications.values_list("manager_id", flat=True)),
            {self.manager.id, self.general_manager.id},
        )


class RepresentativeSelfServiceTests(CRMAPITestCase):
    def test_representative_can_edit_completed_report_and_cannot_edit_other_owner(self):
        own = VisitReport.objects.create(
            doctor=self.doctor, representative=self.rep, visit_date=date(2026, 1, 1), report="Before"
        )
        other = VisitReport.objects.create(
            doctor=self.other_doctor, representative=self.other_rep, visit_date=date(2026, 1, 1), report="Other"
        )
        self.authenticate(self.rep_user)
        response = self.client.patch(
            reverse("report-detail", args=[own.id]),
            {"report": "After", "visit_date": "2026-02-02", "pharmacy": self.pharmacy.id},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        own.refresh_from_db()
        self.assertEqual(own.report, "After")
        self.assertEqual(own.visit_date, date(2026, 2, 2))
        self.assertEqual(
            self.client.patch(reverse("report-detail", args=[other.id]), {"report": "Nope"}).status_code,
            status.HTTP_404_NOT_FOUND,
        )

    def test_representative_customer_delete_is_blocked_when_history_exists(self):
        VisitReport.objects.create(
            doctor=self.doctor, representative=self.rep, visit_date=date.today(), report="History"
        )
        self.authenticate(self.rep_user)
        response = self.client.delete(reverse("doctor-detail", args=[self.doctor.id]))
        self.assertEqual(response.status_code, status.HTTP_409_CONFLICT)
        self.assertTrue(Doctor.objects.filter(pk=self.doctor.id).exists())

    def test_customer_links_are_scoped_and_returned_as_related_cards(self):
        self.authenticate(self.rep_user)
        linked = self.client.patch(
            reverse("doctor-detail", args=[self.doctor.id]),
            {"related_pharmacy_ids": [self.pharmacy.id]},
            format="json",
        )
        self.assertEqual(linked.status_code, status.HTTP_200_OK)
        self.assertEqual(linked.data["related_pharmacies"][0]["id"], self.pharmacy.id)
        forbidden = self.client.patch(
            reverse("doctor-detail", args=[self.doctor.id]),
            {"related_pharmacy_ids": [self.other_pharmacy.id]},
            format="json",
        )
        self.assertEqual(forbidden.status_code, status.HTTP_400_BAD_REQUEST)

    def test_representative_can_add_multiple_nearest_pharmacies_without_duplicates(self):
        second = Pharmacy.objects.create(
            representative=self.rep,
            area=self.area,
            name="Pharmacy Two For Doctor",
            is_supportive=True,
        )
        self.authenticate(self.rep_user)

        first = self.client.patch(
            reverse("doctor-detail", args=[self.doctor.id]),
            {"related_pharmacy_ids": [self.pharmacy.id]},
            format="json",
        )
        self.assertEqual(first.status_code, status.HTTP_200_OK)
        second_link = self.client.patch(
            reverse("doctor-detail", args=[self.doctor.id]),
            {"related_pharmacy_ids": [self.pharmacy.id, second.id]},
            format="json",
        )
        self.assertEqual(second_link.status_code, status.HTTP_200_OK)
        self.assertEqual(
            [row["id"] for row in second_link.data["related_pharmacies"]],
            [self.pharmacy.id, second.id],
        )

        duplicate = self.client.patch(
            reverse("doctor-detail", args=[self.doctor.id]),
            {"related_pharmacy_ids": [self.pharmacy.id, second.id, second.id]},
            format="json",
        )
        self.assertEqual(duplicate.status_code, status.HTTP_200_OK)
        self.assertEqual(
            self.doctor.related_pharmacies.count(),
            2,
        )
        self.assertEqual(
            {row["id"] for row in duplicate.data["related_pharmacies"]},
            {self.pharmacy.id, second.id},
        )

    def test_representative_can_remove_one_nearest_pharmacy_link_only(self):
        second = Pharmacy.objects.create(
            representative=self.rep,
            area=self.area,
            name="Pharmacy To Remove",
            is_supportive=True,
        )
        self.doctor.related_pharmacies.set([self.pharmacy, second])
        self.authenticate(self.rep_user)

        response = self.client.patch(
            reverse("doctor-detail", args=[self.doctor.id]),
            {"related_pharmacy_ids": [second.id]},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(list(self.doctor.related_pharmacies.values_list("id", flat=True)), [second.id])
        self.assertTrue(Pharmacy.objects.filter(pk=self.pharmacy.id).exists())
        self.assertTrue(Pharmacy.objects.filter(pk=second.id).exists())

    def test_representative_cannot_link_pharmacy_owned_by_another_representative(self):
        self.authenticate(self.rep_user)
        response = self.client.patch(
            reverse("doctor-detail", args=[self.doctor.id]),
            {"related_pharmacy_ids": [self.other_pharmacy.id]},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertFalse(self.doctor.related_pharmacies.filter(pk=self.other_pharmacy.id).exists())

    def test_representative_area_name_creation_is_bound_to_own_governorate(self):
        self.rep.governorate = "Damascus"
        self.rep.save(update_fields=["governorate"])
        self.authenticate(self.rep_user)
        response = self.client.post(
            reverse("doctor-list-create"),
            {"name": "New Scoped Doctor", "area_name": "  New Area  "},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(Area.objects.get(name="New Area").governorate, "Damascus")

    def test_homs_representative_can_create_pharmacy_using_legacy_area(self):
        self.rep.governorate = "Homs"
        self.rep.save(update_fields=["governorate"])
        legacy = Area.objects.create(name="Legacy Homs Area")
        self.authenticate(self.rep_user)

        response = self.client.post(
            reverse("pharmacy-list-create"),
            {"name": "Homs Legacy Pharmacy", "area": legacy.id, "is_supportive": True},
            format="json",
        )

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        pharmacy = Pharmacy.objects.get(pk=response.data["id"])
        self.assertEqual(pharmacy.area_id, legacy.id)
        self.assertEqual(pharmacy.representative_id, self.rep.id)

    def test_representative_can_create_pharmacy_by_typing_new_area(self):
        self.rep.governorate = "Homs"
        self.rep.save(update_fields=["governorate"])
        self.authenticate(self.rep_user)

        response = self.client.post(
            reverse("pharmacy-list-create"),
            {"name": "Homs New Pharmacy", "area_name": "  New Homs Area  ", "is_supportive": True},
            format="json",
        )

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        pharmacy = Pharmacy.objects.get(pk=response.data["id"])
        self.assertEqual(pharmacy.representative_id, self.rep.id)
        self.assertEqual(pharmacy.area.name, "New Homs Area")
        self.assertEqual(pharmacy.area.governorate, "Homs")

    def test_representative_can_type_and_reuse_legacy_area(self):
        self.rep.governorate = "Homs"
        self.rep.save(update_fields=["governorate"])
        legacy = Area.objects.create(name="Typed Legacy Homs Area")
        self.authenticate(self.rep_user)

        response = self.client.post(
            reverse("pharmacy-list-create"),
            {"name": "Typed Legacy Pharmacy", "area_name": legacy.name, "is_supportive": True},
            format="json",
        )

        self.assertEqual(response.status_code, status.HTTP_201_CREATED, response.data)
        pharmacy = Pharmacy.objects.get(pk=response.data["id"])
        self.assertEqual(pharmacy.area_id, legacy.id)

    def test_representative_cannot_use_different_governorate_area_name(self):
        self.rep.governorate = "Homs"
        self.rep.save(update_fields=["governorate"])
        other = Area.objects.create(name="Aleppo Named Area", governorate="Aleppo")
        self.authenticate(self.rep_user)

        response = self.client.post(
            reverse("pharmacy-list-create"),
            {"name": "Wrong Governorate Pharmacy", "area_name": other.name, "is_supportive": True},
            format="json",
        )

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("another governorate", str(response.data).lower())
        self.assertFalse(Pharmacy.objects.filter(name="Wrong Governorate Pharmacy").exists())
    def test_representative_can_create_and_edit_own_customers_without_assignment_input(self):
        self.authenticate(self.rep_user)
        for route, model, name in [
            ("doctor-list-create", Doctor, "Self-service doctor"),
            ("pharmacy-list-create", Pharmacy, "Self-service pharmacy"),
        ]:
            response = self.client.post(
                reverse(route),
                {"name": name, "area": self.area.id, "phone": "555", "rating": "A"},
                format="json",
            )
            self.assertEqual(response.status_code, status.HTTP_201_CREATED)
            customer = model.objects.get(id=response.data["id"])
            self.assertEqual(customer.representative_id, self.rep.id)
            detail = route.replace("list-create", "detail")
            updated = self.client.patch(
                reverse(detail, args=[customer.id]),
                {"name": f"Updated {name}", "address": "New address", "area": self.other_area.id},
                format="json",
            )
            self.assertEqual(updated.status_code, status.HTTP_200_OK)
            customer.refresh_from_db()
            self.assertEqual(customer.name, f"Updated {name}")
            self.assertEqual(customer.representative_id, self.rep.id)

    def test_representative_cannot_read_or_modify_another_representatives_customer(self):
        self.authenticate(self.rep_user)
        for route, detail, customer in [
            ("doctor-list-create", "doctor-detail", self.other_doctor),
            ("pharmacy-list-create", "pharmacy-detail", self.other_pharmacy),
        ]:
            listed = self.client.get(reverse(route))
            self.assertEqual(listed.status_code, status.HTTP_200_OK)
            self.assertNotIn(customer.id, [row["id"] for row in listed.data])
            self.assertEqual(self.client.get(reverse(detail, args=[customer.id])).status_code, 404)
            self.assertEqual(
                self.client.patch(reverse(detail, args=[customer.id]), {"name": "Nope"}).status_code,
                status.HTTP_404_NOT_FOUND,
            )
            self.assertIn(
                self.client.delete(reverse(detail, args=[customer.id])).status_code,
                {status.HTTP_403_FORBIDDEN, status.HTTP_404_NOT_FOUND},
            )

    def test_representative_dashboard_reports_last_seven_days_is_personal_and_excludes_drafts(self):
        today = date(2026, 10, 4)
        VisitReport.objects.create(
            doctor=self.doctor, representative=self.rep,
            visit_date=today, report="today",
        )
        VisitReport.objects.create(
            doctor=self.doctor, representative=self.rep,
            visit_date=today - timedelta(days=6), report="boundary",
        )
        VisitReport.objects.create(
            doctor=self.doctor, representative=self.rep,
            visit_date=today - timedelta(days=7), report="old",
        )
        VisitReport.objects.create(
            doctor=self.doctor, representative=self.rep,
            visit_date=today, report="draft", is_draft=True,
        )
        VisitReport.objects.create(
            doctor=self.other_doctor, representative=self.other_rep,
            visit_date=today, report="other",
        )
        self.authenticate(self.rep_user)
        with patch("crm.views.timezone.localdate", return_value=today):
            response = self.client.get(reverse("dashboard-summary"))
        self.assertEqual(response.data["reports_last_7_days_count"], 2)


class DashboardTests(CRMAPITestCase):
    def test_due_recurring_gift_count_uses_occurrence_gift_date(self):
        today = date(2026, 8, 15)
        Gift.objects.create(
            doctor=self.doctor, representative=self.rep, gift_type="Overdue",
            gift_date=date(2026, 8, 1), next_reminder_date=date(2026, 9, 1),
            is_periodic=True, recurrence_frequency=Gift.RECURRENCE_MONTHLY,
            delivered=False,
        )
        Gift.objects.create(
            doctor=self.doctor, representative=self.rep, gift_type="Future",
            gift_date=date(2026, 8, 16), is_periodic=True,
            recurrence_frequency=Gift.RECURRENCE_MONTHLY, delivered=False,
        )
        self.authenticate(self.rep_user)
        with patch("crm.views.timezone.localdate", return_value=today):
            response = self.client.get(reverse("dashboard-summary"))
        self.assertEqual(response.data["due_recurring_gifts_count"], 1)

    def test_dashboard_is_scoped_for_each_role(self):
        self.authenticate(self.rep_user)
        representative = self.client.get(reverse("dashboard-summary"))
        self.authenticate(self.manager_user)
        manager = self.client.get(reverse("dashboard-summary"))
        self.authenticate(self.general_user)
        general = self.client.get(reverse("dashboard-summary"))
        self.assertEqual(representative.data["doctors_count"], 1)
        self.assertEqual(manager.data["doctors_count"], 1)
        self.assertEqual(general.data["doctors_count"], 2)
        self.assertEqual(representative.data["role"], "representative")
        self.assertEqual(manager.data["role"], "manager")
        self.assertEqual(general.data["role"], "general_manager")
    def test_dashboard_uses_active_or_upcoming_leave_count(self):
        today = date(2026, 8, 15)

        RepresentativeLeave.objects.create(
            representative=self.rep,
            start_date=today - timedelta(days=2),
            end_date=today,
        )

        RepresentativeLeave.objects.create(
            representative=self.rep,
            start_date=today + timedelta(days=1),
            end_date=today + timedelta(days=2),
        )

        RepresentativeLeave.objects.create(
            representative=self.rep,
            start_date=today - timedelta(days=3),
            end_date=today - timedelta(days=1),
        )

        self.authenticate(self.rep_user)

        with patch(
            "crm.views.timezone.localdate",
            return_value=today,
        ):
            response = self.client.get(
                reverse("dashboard-summary")
            )

        self.assertEqual(
            response.data[
                "active_or_upcoming_leaves_count"
            ],
            2,
        )

        self.assertNotIn(
            "pending_leave_requests_count",
            response.data,
        )


class DatabaseConstraintTests(CRMAPITestCase):
    def assert_integrity_error(self, callback):
        with self.assertRaises(IntegrityError), transaction.atomic():
            callback()

    def test_visit_report_requires_exactly_one_customer(self):
        self.assert_integrity_error(
            lambda: VisitReport.objects.create(
                representative=self.rep,
                visit_date=date(2026, 8, 15),
                report="Invalid",
            )
        )

    def test_gift_requires_exactly_one_customer(self):
        self.assert_integrity_error(
            lambda: Gift.objects.create(
                doctor=self.doctor,
                pharmacy=self.pharmacy,
                representative=self.rep,
                gift_type="Invalid",
                gift_date=date(2026, 8, 15),
            )
        )

    def test_gift_generated_from_is_unique(self):
        source = Gift.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            gift_type="Source",
            gift_date=date(2026, 8, 15),
            is_periodic=True,
            recurrence_frequency=Gift.RECURRENCE_MONTHLY,
            delivered=True,
        )
        Gift.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            gift_type="Successor",
            gift_date=date(2026, 9, 15),
            generated_from=source,
        )
        self.assert_integrity_error(
            lambda: Gift.objects.create(
                doctor=self.doctor,
                representative=self.rep,
                gift_type="Duplicate successor",
                gift_date=date(2026, 9, 16),
                generated_from=source,
            )
        )

    def test_identical_manual_gifts_remain_allowed(self):
        values = {
            "doctor": self.doctor,
            "representative": self.rep,
            "gift_type": "Separate gifts",
            "gift_date": date(2026, 8, 15),
        }
        Gift.objects.create(**values)
        Gift.objects.create(**values)
        self.assertEqual(Gift.objects.filter(**values).count(), 2)

    def test_representative_notification_source_is_unique(self):
        values = {
            "representative": self.rep,
            "source_key": "gift:1:gift:2026-08-15",
            "title": "Gift",
            "message": "Gift message",
        }
        Notification.objects.create(**values)
        self.assert_integrity_error(
            lambda: Notification.objects.create(**values)
        )

    def test_manager_notification_source_is_unique(self):
        values = {
            "manager": self.manager,
            "source_key": "gift:1:gift:2026-08-15",
            "title": "Gift",
            "message": "Gift message",
        }
        Notification.objects.create(**values)
        self.assert_integrity_error(
            lambda: Notification.objects.create(**values)
        )

    def test_notification_source_uniqueness_preserves_distinct_dimensions(self):
        common = {
            "title": "Notification",
            "message": "Same rendered content",
        }
        Notification.objects.create(
            representative=self.rep,
            source_key="gift:1:gift:2026-08-15",
            **common,
        )
        Notification.objects.create(
            manager=self.manager,
            source_key="gift:1:gift:2026-08-15",
            **common,
        )
        Notification.objects.create(
            manager=self.other_manager,
            source_key="gift:1:gift:2026-08-15",
            **common,
        )
        for source_key in [
            "gift:2:gift:2026-08-15",
            "gift:1:gift:2026-08-16",
            "gift:1:recurring_gift:2026-08-15",
        ]:
            Notification.objects.create(
                representative=self.rep,
                source_key=source_key,
                **common,
            )

        self.assertEqual(
            Notification.objects.filter(title="Notification").count(),
            6,
        )

    def test_customer_event_requires_exactly_one_customer(self):
        self.assert_integrity_error(
            lambda: CustomerEvent.objects.create(
                representative=self.rep,
                title="Invalid",
                event_date=date(2026, 8, 15),
            )
        )

    def test_leave_end_must_not_precede_start(self):
        self.assert_integrity_error(
            lambda: RepresentativeLeave.objects.create(
                representative=self.rep,
                start_date=date(2026, 8, 16),
                end_date=date(2026, 8, 15),
            )
        )

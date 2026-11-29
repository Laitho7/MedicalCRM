from urllib.parse import urlencode

from django.db.models import Q
from django.urls import reverse
from django.utils import timezone
from rest_framework import status

from .models import Doctor, Pharmacy, VisitReport, VisitReportUserState
from .report_scope import report_customer_classification_q
from .tests import CRMAPITestCase


class ReportClassificationFilterTests(CRMAPITestCase):
    def setUp(self):
        super().setUp()
        self.rep.governorate = "Damascus"
        self.rep.save(update_fields=["governorate"])
        today = timezone.localdate()
        self.doctor_reports = []
        self.pharmacy_reports = []
        for index, classification in enumerate(("A+", "A", "B", "C", "UNRATED")):
            doctor = Doctor.objects.create(
                representative=self.rep,
                area=self.area,
                name=f"Classification Doctor {index}",
                rating=classification,
            )
            self.doctor_reports.append(
                VisitReport.objects.create(
                    doctor=doctor,
                    representative=self.rep,
                    visit_date=today,
                    report=f"Doctor classification {classification}",
                )
            )
            pharmacy = Pharmacy.objects.create(
                representative=self.rep,
                area=self.area,
                name=f"Classification Pharmacy {index}",
                rating=classification,
            )
            self.pharmacy_reports.append(
                VisitReport.objects.create(
                    pharmacy=pharmacy,
                    representative=self.rep,
                    visit_date=today,
                    report=f"Pharmacy classification {classification}",
                )
            )
        self.authenticate(self.manager_user)

    def test_each_canonical_classification_filters_doctors_and_pharmacies(self):
        for classification in ("A+", "A", "B", "C", "UNRATED"):
            response = self.client.get(
                reverse("report-list-create"),
                {
                    "view": "all",
                    "classification": classification,
                    "page": 1,
                    "page_size": 1,
                },
            )

            self.assertEqual(response.status_code, status.HTTP_200_OK)
            self.assertEqual(response.data["filtered_total"], 2)
            self.assertEqual(response.data["viewer_unread_count"], 2)
            self.assertEqual(
                {row["customer_rating"] for row in response.data["results"]},
                {classification},
            )

    def test_unrated_includes_blank_legacy_customer_ratings_for_doctors_and_pharmacies(self):
        blank_doctor = Doctor.objects.create(
            representative=self.rep,
            area=self.area,
            name="Blank classification doctor",
            rating="",
        )
        blank_pharmacy = Pharmacy.objects.create(
            representative=self.rep,
            area=self.area,
            name="Blank classification pharmacy",
            rating="",
        )
        doctor_report = VisitReport.objects.create(
            doctor=blank_doctor,
            representative=self.rep,
            visit_date=timezone.localdate(),
            report="Blank doctor classification",
        )
        pharmacy_report = VisitReport.objects.create(
            pharmacy=blank_pharmacy,
            representative=self.rep,
            visit_date=timezone.localdate(),
            report="Blank pharmacy classification",
        )

        response = self.client.get(
            reverse("report-list-create"),
            {"view": "all", "classification": "UNRATED", "page": 1, "page_size": 100},
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["filtered_total"], 4)
        self.assertEqual(
            {row["id"] for row in response.data["results"]},
            {
                self.doctor_reports[-1].id,
                self.pharmacy_reports[-1].id,
                doctor_report.id,
                pharmacy_report.id,
            },
        )

    def test_unrated_filter_requires_a_linked_customer(self):
        self.assertEqual(
            VisitReport.objects.filter(
                doctor__isnull=True,
                pharmacy__isnull=True,
            ).filter(report_customer_classification_q("UNRATED")).count(),
            0,
        )

    def test_unrated_legacy_null_predicates_are_scoped_to_linked_customers(self):
        def lookups(node):
            if isinstance(node, Q):
                for child in node.children:
                    yield from lookups(child)
            elif isinstance(node, tuple):
                yield node

        self.assertIn(
            ("doctor__rating__isnull", True),
            list(lookups(report_customer_classification_q("UNRATED"))),
        )
        self.assertIn(
            ("pharmacy__rating__isnull", True),
            list(lookups(report_customer_classification_q("UNRATED"))),
        )

    def test_combined_filters_and_counters_use_current_classification(self):
        self.doctor.rating = "A+"
        self.doctor.save(update_fields=["rating"])
        self.pharmacy.rating = "A+"
        self.pharmacy.save(update_fields=["rating"])
        matching = VisitReport.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            visit_date=timezone.localdate(),
            report="Combined classification target",
        )
        VisitReportUserState.objects.create(
            report=matching,
            user=self.manager_user,
            is_read=True,
            is_bookmarked=True,
        )
        self.other_doctor.rating = "C"
        self.other_doctor.save(update_fields=["rating"])
        VisitReport.objects.create(
            doctor=self.other_doctor,
            representative=self.rep,
            visit_date=timezone.localdate(),
            report="Combined classification other rating",
        )
        self.doctor.rating = "A+"
        self.doctor.save(update_fields=["rating"])

        filters = {
            "view": "all",
            "governorate": "Damascus",
            "representative": self.rep.id,
            "customer_type": "doctor",
            "classification": "A+",
            "search": "Combined classification",
            "read_status": "read",
        }
        response = self.client.get(
            reverse("report-list-create"),
            {**filters, "page": 1, "page_size": 1},
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["filtered_total"], 1)
        self.assertEqual(response.data["viewer_unread_count"], 0)
        self.assertEqual(response.data["bookmarked_count"], 1)
        self.assertEqual(response.data["results"][0]["id"], matching.id)

        metadata = self.client.get(reverse("report-metadata"), filters)
        self.assertEqual(metadata.status_code, status.HTTP_200_OK)
        self.assertEqual(metadata.data["total_count"], 1)
        self.assertEqual(metadata.data["unread_count"], 0)

        representatives = self.client.get(
            reverse("representative-list-create"),
            {key: value for key, value in filters.items() if key != "search"},
        )
        self.assertEqual(representatives.status_code, status.HTTP_200_OK)
        self.assertEqual(representatives.data[0]["unread_report_count"], 0)

    def test_matching_classification_is_filtered_across_pages(self):
        self.doctor.rating = "A+"
        self.doctor.save(update_fields=["rating"])
        for index in range(5):
            VisitReport.objects.create(
                doctor=self.doctor,
                representative=self.rep,
                visit_date=timezone.localdate(),
                report=f"Paged A+ {index}",
            )
        self.pharmacy.rating = "C"
        self.pharmacy.save(update_fields=["rating"])
        VisitReport.objects.create(
            pharmacy=self.pharmacy,
            representative=self.rep,
            visit_date=timezone.localdate(),
            report="Paged other classification",
        )

        first = self.client.get(
            reverse("report-list-create"),
            {"view": "all", "classification": "A+", "page": 1, "page_size": 2},
        )
        second = self.client.get(
            reverse("report-list-create"),
            {"view": "all", "classification": "A+", "page": 2, "page_size": 2},
        )
        self.assertEqual(first.data["filtered_total"], 7)
        self.assertEqual(second.data["filtered_total"], 7)
        self.assertEqual(len(first.data["results"]), 2)
        self.assertEqual(len(second.data["results"]), 2)
        self.assertTrue(
            all(row["customer_rating"] == "A+" for row in first.data["results"] + second.data["results"])
        )

    def test_filtered_bulk_read_marks_only_matching_classification(self):
        self.authenticate(self.general_user)
        self.doctor.rating = "A+"
        self.doctor.save(update_fields=["rating"])
        matching = [
            VisitReport.objects.create(
                doctor=self.doctor,
                representative=self.rep,
                visit_date=timezone.localdate(),
                report=f"Bulk classification {index}",
            )
            for index in range(3)
        ]
        self.pharmacy.rating = "C"
        self.pharmacy.save(update_fields=["rating"])
        other = VisitReport.objects.create(
            pharmacy=self.pharmacy,
            representative=self.rep,
            visit_date=timezone.localdate(),
            report="Bulk other classification",
        )
        filters = {
            "view": "all",
            "classification": "A+",
            "search": "Bulk classification",
        }
        preview = self.client.get(reverse("report-bulk-state-preview"), filters)
        self.assertEqual(preview.data, {"matching_count": 3, "unread_count": 3})

        marked = self.client.post(
            f"{reverse('report-bulk-state')}?{urlencode(filters)}",
            {"scope": "matching", "is_read": True},
            format="json",
        )
        self.assertEqual(marked.status_code, status.HTTP_200_OK)
        self.assertEqual(marked.data["updated_count"], 3)
        self.assertEqual(set(marked.data["updated_ids"]), {row.id for row in matching})
        self.assertFalse(
            VisitReportUserState.objects.filter(
                report=other,
                user=self.general_user,
            ).exists()
        )

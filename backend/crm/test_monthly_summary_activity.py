from datetime import date
from unittest.mock import patch

from django.urls import reverse
from django.db import connection
from django.test import TransactionTestCase
from django.test.utils import CaptureQueriesContext
from rest_framework import status

from .models import Doctor, Gift, Pharmacy, VisitReport
from .report_scope import report_customer_classification_q
from .tests import CRMAPITestCase


class MonthlySummaryActivityTests(CRMAPITestCase):
    def setUp(self):
        self.authenticate(self.manager_user)
        self.a_plus_doctor = Doctor.objects.create(
            id=100000,
            representative=self.rep,
            area=self.area,
            name="A Plus Doctor",
            rating="A+",
        )
        self.a_plus_pharmacy = Pharmacy.objects.create(
            # PostgreSQL sequences are not rolled back between TestCase tests.
            # Make the cross-type ID collision explicit rather than incidental.
            id=self.a_plus_doctor.pk,
            representative=self.rep,
            area=self.area,
            name="A Plus Pharmacy",
            rating="A+",
        )
        self.old_doctor = Doctor.objects.create(
            representative=self.rep,
            area=self.area,
            name="Old Visit Doctor",
            rating="A+",
        )
        self.never_doctor = Doctor.objects.create(
            representative=self.rep,
            area=self.area,
            name="Never Visited Doctor",
            rating="UNRATED",
        )
        self.closed_pharmacy = Pharmacy.objects.create(
            representative=self.rep,
            area=self.area,
            name="Closed Pharmacy",
            rating="A+",
            operational_status="CLOSED",
        )
        self.never_pharmacy = Pharmacy.objects.create(
            representative=self.rep,
            area=self.area,
            name="Never Visited Pharmacy",
            rating="UNRATED",
        )
        VisitReport.objects.create(
            doctor=self.a_plus_doctor,
            representative=self.rep,
            visit_date=date(2026, 11, 2),
            report="first visit",
        )
        VisitReport.objects.create(
            doctor=self.a_plus_doctor,
            representative=self.rep,
            visit_date=date(2026, 11, 3),
            report="second visit",
        )
        VisitReport.objects.create(
            doctor=self.a_plus_doctor,
            representative=self.rep,
            visit_date=date(2026, 11, 3),
            report="third visit",
        )
        VisitReport.objects.create(
            pharmacy=self.a_plus_pharmacy,
            representative=self.rep,
            visit_date=date(2026, 11, 4),
            report="pharmacy visit",
        )
        VisitReport.objects.create(
            doctor=self.old_doctor,
            representative=self.rep,
            visit_date=date(2026, 10, 31),
            report="outside selected period",
        )
        VisitReport.objects.create(
            doctor=self.never_doctor,
            representative=self.rep,
            visit_date=date(2026, 11, 3),
            report="draft does not qualify",
            is_draft=True,
        )

    def summary(self, query=""):
        return self.client.get(
            f"{reverse('monthly-report-summary')}?range=custom&start_date=2026-11-02&end_date=2026-11-04&reference_date=2026-11-10{query}"
        )

    def test_overview_defers_details_but_keeps_complete_coverage_totals(self):
        overview = self.summary("&include_coverage_details=0").data
        detail = self.summary("&include_coverage_details=1").data
        self.assertFalse(overview["coverage"]["details_loaded"])
        self.assertEqual(overview["coverage"]["results"], [])
        for key in ("eligible", "reported_in_period", "not_recorded_in_period", "no_recorded_reports", "no_recorded_for_days"):
            self.assertEqual(overview["coverage"][key], detail["coverage"][key])
        self.assertEqual(overview["metrics"], detail["metrics"])
        self.assertNotEqual(overview["snapshot_id"], detail["snapshot_id"])

    def test_loaded_empty_coverage_page_has_numeric_zero_count(self):
        data = self.summary("&representative=999999&include_coverage_details=1").data
        self.assertTrue(data["coverage"]["details_loaded"])
        self.assertEqual(data["coverage"]["count"], 0)
        self.assertEqual(data["coverage"]["results"], [])
        self.assertEqual(data["submitted_visit_count"], 0)

    def test_empty_visit_queryset_returns_zero_projection(self):
        from .monthly_summary import _deduplicated_visit_queryset, _visit_rollup
        self.assertEqual(_visit_rollup(_deduplicated_visit_queryset(VisitReport.objects.none())), [])

    def test_each_coverage_view_has_consistent_server_count_and_scope(self):
        for view in ("reported_in_period", "not_recorded_in_period", "no_recorded_reports", "no_recorded_for_days"):
            data = self.summary(f"&coverage_view={view}&coverage_page_size=1").data
            coverage = data["coverage"]
            self.assertEqual(coverage["count"], coverage[view])
            self.assertEqual(coverage["eligible"], coverage["reported_in_period"] + coverage["not_recorded_in_period"])
            self.assertLessEqual(len(coverage["results"]), 1)
            self.assertTrue(data["filter_signature"])

    def test_authorized_reference_names_include_username_for_disambiguation(self):
        data = self.summary().data
        ids = {row["representative_id"] for row in data["results"]}
        self.assertIn(self.rep.pk, ids)
        self.assertNotIn(self.other_rep.pk, ids)
        row = next(row for row in data["results"] if row["representative_id"] == self.rep.pk)
        self.assertEqual(row["representative_username"], self.rep_user.username)

    def test_query_count_does_not_grow_per_day(self):
        from .monthly_summary import build_summary
        params = {"range": "custom", "start_date": "2026-11-01", "end_date": "2026-11-03", "include_coverage_details": "0"}
        # Warm request-local role relations before measuring the query shape.
        build_summary(self.manager_user, params)
        with CaptureQueriesContext(connection) as short:
            build_summary(self.manager_user, params)
        params["end_date"] = "2026-11-30"
        with CaptureQueriesContext(connection) as long:
            build_summary(self.manager_user, params)
        self.assertEqual(len(short), len(long))
        self.assertLess(len(long), 25)

    def test_compact_response_preserves_all_metrics_and_coverage(self):
        full = self.summary().data
        compact = self.summary("&compact=1").data
        self.assertEqual(full["metrics"], compact["metrics"])
        self.assertEqual(full["coverage"], compact["coverage"])
        self.assertNotIn("daily_report_counts", compact)

    def test_activity_counts_repeated_visits_distinct_customers_and_zero_days(self):
        Gift.objects.create(
            doctor=self.a_plus_doctor,
            representative=self.rep,
            gift_type="Administrative gift",
            gift_date=date(2026, 11, 3),
        )
        response = self.summary()

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["total_reports"], 4)
        self.assertEqual(response.data["doctor_submitted_report_count"], 3)
        self.assertEqual(response.data["pharmacy_submitted_report_count"], 1)
        self.assertEqual(response.data["submitted_visit_count"], 3)
        self.assertEqual(response.data["doctor_visit_count"], 2)
        self.assertEqual(response.data["pharmacy_visit_count"], 1)
        self.assertEqual(response.data["distinct_doctors_with_submitted_reports"], 1)
        self.assertEqual(response.data["distinct_pharmacies_with_submitted_reports"], 1)
        self.assertEqual(
            response.data["daily_report_counts"],
            [
                {"date": "2026-11-02", "count": 1},
                {"date": "2026-11-03", "count": 2},
                {"date": "2026-11-04", "count": 1},
            ],
        )
        self.assertEqual(response.data["weekly_report_counts"][0]["count"], 4)
        self.assertEqual(
            response.data["daily_visit_counts"],
            [
                {"date": "2026-11-02", "count": 1},
                {"date": "2026-11-03", "count": 1},
                {"date": "2026-11-04", "count": 1},
            ],
        )
        self.assertEqual(response.data["weekly_visit_counts"][0]["count"], 3)
        self.assertIn("not independently verified", response.data["visit_limitation"])
        self.assertIn("same visit date", response.data["visit_definition"])

    def test_visit_deduplication_keeps_owner_date_type_and_customer_boundaries(self):
        self.assertEqual(self.a_plus_doctor.pk, self.a_plus_pharmacy.pk)
        VisitReport.objects.create(
            doctor=self.a_plus_doctor,
            representative=self.other_rep,
            visit_date=date(2026, 11, 3),
            report="same customer same date other representative",
        )
        VisitReport.objects.create(
            doctor=self.old_doctor,
            representative=self.rep,
            visit_date=date(2026, 11, 3),
            report="different customer same date",
        )
        VisitReport.objects.create(
            pharmacy=self.a_plus_pharmacy,
            representative=self.rep,
            visit_date=date(2026, 11, 3),
            report="doctor pharmacy id collision",
        )
        VisitReport.objects.create(
            doctor=self.a_plus_doctor,
            representative=self.rep,
            visit_date=date(2026, 11, 4),
            report="same customer different date",
        )

        self.authenticate(self.general_user)
        response = self.summary()
        self.assertEqual(response.data["submitted_report_count"], 8)
        self.assertEqual(response.data["submitted_visit_count"], 7)
        self.assertEqual(response.data["doctor_visit_count"], 5)
        self.assertEqual(response.data["pharmacy_visit_count"], 2)
        self.assertEqual(response.data["distinct_doctors_visited"], 2)
        self.assertEqual(response.data["distinct_pharmacies_visited"], 1)
        self.assertEqual(
            [row["count"] for row in response.data["daily_visit_counts"]],
            [1, 4, 2],
        )
        self.assertEqual(response.data["weekly_visit_counts"][0]["count"], 7)

        same_owner = self.summary(f"&representative={self.rep.pk}")
        self.assertEqual(same_owner.data["submitted_report_count"], 7)
        self.assertEqual(same_owner.data["submitted_visit_count"], 6)
        other_owner = self.summary(f"&representative={self.other_rep.pk}")
        self.assertEqual(other_owner.data["submitted_report_count"], 1)
        self.assertEqual(other_owner.data["submitted_visit_count"], 1)

    def test_raw_reports_keep_records_without_effective_owner_out_of_visits(self):
        unassigned = Doctor.objects.create(
            representative=None,
            area=self.area,
            name="Unassigned Doctor",
            rating="A+",
        )
        VisitReport.objects.create(
            doctor=unassigned,
            representative=None,
            visit_date=date(2026, 11, 3),
            report="no effective owner",
        )
        self.authenticate(self.general_user)
        response = self.summary()
        self.assertEqual(response.data["submitted_report_count"], 5)
        self.assertEqual(response.data["submitted_visit_count"], 3)

    @patch("crm.monthly_summary.timezone.localdate", return_value=date(2026, 11, 4))
    def test_week_uses_business_local_date_and_monday_boundary(self, _localdate):
        response = self.client.get(
            f"{reverse('monthly-report-summary')}?range=week&reference_date=2026-11-04"
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["start_date"], date(2026, 11, 2))
        self.assertEqual(response.data["end_date"], date(2026, 11, 4))
        self.assertEqual(len(response.data["daily_report_counts"]), 3)
        self.assertEqual(response.data["total_reports"], 4)

        filtered = self.client.get(
            f"{reverse('monthly-report-summary')}?range=week&classification=A%2B&customer_type=doctor&reference_date=2026-11-04"
        )
        self.assertEqual(filtered.data["distinct_doctors_with_submitted_reports"], 1)
        self.assertEqual(filtered.data["submitted_report_count"], 3)
        self.assertEqual(filtered.data["submitted_visit_count"], 2)
        self.assertEqual(filtered.data["weekly_visit_counts"][0]["count"], 2)

    def test_legacy_blank_and_null_customer_ratings_are_unrated(self):
        blank = Doctor.objects.create(
            representative=self.rep,
            area=self.area,
            name="Legacy Blank Rating",
            rating="",
        )
        VisitReport.objects.create(
            doctor=blank,
            representative=self.rep,
            visit_date=date(2026, 11, 3),
            report="legacy unclassified visit",
        )

        response = self.summary("&classification=UNRATED&customer_type=doctor")

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["total_reports"], 1)
        self.assertEqual(response.data["distinct_doctors_with_submitted_reports"], 1)
        # The current schema is NOT NULL, but the canonical predicate keeps
        # legacy/null imports covered if an older database still contains one.
        self.assertIn(
            "IS NULL",
            str(VisitReport.objects.filter(report_customer_classification_q("UNRATED")).query),
        )

    def test_classification_type_and_representative_filters_apply_to_activity_and_coverage(self):
        response = self.summary(f"&classification=A%2B&customer_type=doctor&representative={self.rep.pk}")

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["doctor_submitted_report_count"], 3)
        self.assertEqual(response.data["pharmacy_submitted_report_count"], 0)
        self.assertEqual(response.data["distinct_doctors_with_submitted_reports"], 1)
        self.assertEqual(response.data["submitted_visit_count"], 2)
        self.assertEqual(
            response.data["daily_visit_counts"],
            [
                {"date": "2026-11-02", "count": 1},
                {"date": "2026-11-03", "count": 1},
                {"date": "2026-11-04", "count": 0},
            ],
        )
        self.assertEqual(response.data["coverage"]["doctors"]["eligible"], 2)
        self.assertEqual(response.data["coverage"]["pharmacies"]["eligible"], 0)

    def test_every_canonical_classification_filters_doctors_and_pharmacies(self):
        for index, classification in enumerate(("A+", "A", "B", "C"), start=1):
            doctor = Doctor.objects.create(
                representative=self.rep,
                area=self.area,
                name=f"Classification Doctor {index}",
                rating=classification,
            )
            pharmacy = Pharmacy.objects.create(
                representative=self.rep,
                area=self.area,
                name=f"Classification Pharmacy {index}",
                rating=classification,
            )
            VisitReport.objects.create(
                doctor=doctor,
                representative=self.rep,
                visit_date=date(2026, 11, 4),
                report="classification doctor visit",
            )
            VisitReport.objects.create(
                pharmacy=pharmacy,
                representative=self.rep,
                visit_date=date(2026, 11, 4),
                report="classification pharmacy visit",
            )

            encoded = "A%2B" if classification == "A+" else classification
            doctor_response = self.summary(f"&classification={encoded}&customer_type=doctor")
            pharmacy_response = self.summary(f"&classification={encoded}&customer_type=pharmacy")
            self.assertEqual(doctor_response.status_code, status.HTTP_200_OK)
            self.assertEqual(pharmacy_response.status_code, status.HTTP_200_OK)
            expected_doctors = 4 if classification == "A+" else 1
            expected_pharmacies = 2 if classification == "A+" else 1
            self.assertEqual(doctor_response.data["doctor_submitted_report_count"], expected_doctors)
            self.assertEqual(pharmacy_response.data["pharmacy_submitted_report_count"], expected_pharmacies)

    def test_breakdowns_include_zero_activity_days(self):
        response = self.client.get(
            f"{reverse('monthly-report-summary')}?range=custom&start_date=2026-11-02&end_date=2026-11-15&reference_date=2026-11-15"
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["daily_report_counts"][-1], {"date": "2026-11-15", "count": 0})
        self.assertEqual(response.data["weekly_report_counts"][-1]["count"], 0)

    def test_adjustable_no_recorded_report_age_uses_complete_current_roster(self):
        response = self.summary(
            "&coverage_view=no_recorded_for_days&not_visited_days=7&coverage_page_size=100"
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["coverage"]["not_visited_days"], 7)
        names = {row["customer_name"] for row in response.data["coverage"]["results"]}
        self.assertIn("Old Visit Doctor", names)
        self.assertIn("Never Visited Doctor", names)
        self.assertNotIn("A Plus Pharmacy", names)

    def test_coverage_uses_current_roster_and_history_reference_date(self):
        response = self.summary("&classification=A%2B&coverage_view=all")

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["coverage"]["reference_date"], "2026-11-10")
        self.assertEqual(response.data["coverage"]["doctors"]["reported_in_period"], 1)
        self.assertEqual(response.data["coverage"]["doctors"]["no_recorded_reports"], 0)
        names = {row["customer_name"] for row in response.data["coverage"]["results"]}
        self.assertIn("Old Visit Doctor", names)

        never = self.summary("&coverage_view=no_recorded_reports&classification=UNRATED")
        self.assertEqual(never.status_code, status.HTTP_200_OK)
        self.assertTrue(all(row["no_recorded_reports"] for row in never.data["coverage"]["results"]))
        self.assertTrue(all(row["last_qualifying_report_date"] is None for row in never.data["coverage"]["results"]))

    def test_operational_status_and_server_pagination(self):
        active = self.summary("&coverage_view=all&coverage_page_size=1")
        self.assertEqual(active.status_code, status.HTTP_200_OK)
        self.assertEqual(active.data["coverage"]["included_operational_statuses"], ["ACTIVE"])
        self.assertEqual(active.data["coverage"]["page_size"], 1)
        self.assertEqual(len(active.data["coverage"]["results"]), 1)
        self.assertGreater(active.data["coverage"]["num_pages"], 1)

        all_statuses = self.summary("&coverage_view=all&operational_status=all")
        self.assertEqual(all_statuses.status_code, status.HTTP_200_OK)
        self.assertEqual(
            all_statuses.data["coverage"]["included_operational_statuses"],
            ["ACTIVE", "CLOSED", "INACTIVE_TRAVELLED", "AWAITING_NEW_LOCATION", "DECEASED"],
        )
        self.assertGreater(
            all_statuses.data["coverage"]["eligible"],
            active.data["coverage"]["eligible"],
        )

    def test_coverage_history_keeps_prior_report_after_customer_reassignment(self):
        reassigned = Doctor.objects.create(
            representative=self.rep,
            area=self.area,
            name="Reassigned Doctor",
            rating="A+",
        )
        VisitReport.objects.create(
            doctor=reassigned,
            representative=self.other_rep,
            visit_date=date(2026, 11, 1),
            report="prior representative report",
        )

        response = self.summary(
            "&classification=A%2B&coverage_view=not_recorded_in_period"
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        row = next(
            row
            for row in response.data["coverage"]["results"]
            if row["customer_name"] == "Reassigned Doctor"
        )
        self.assertFalse(row["has_report_in_selected_period"])
        self.assertEqual(row["last_qualifying_report_date"], "2026-11-01")
        self.assertFalse(row["no_recorded_reports"])

    def test_visit_date_is_required_for_report_breakdowns(self):
        self.assertFalse(VisitReport._meta.get_field("visit_date").null)

    def test_manager_scope_excludes_other_manager_activity_and_roster(self):
        VisitReport.objects.create(
            doctor=self.other_doctor,
            representative=self.other_rep,
            visit_date=date(2026, 11, 3),
            report="outside manager scope",
        )
        response = self.summary()

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["total_reports"], 4)
        self.assertNotIn("Doctor Two", {row["customer_name"] for row in response.data["coverage"]["results"]})


class SummarySnapshotTransactionTests(TransactionTestCase):
    def test_postgres_summary_uses_read_only_repeatable_read(self):
        if connection.vendor != "postgresql":
            self.skipTest("PostgreSQL MVCC contract")
        from .monthly_summary import build_summary

        def inspect_snapshot(user, params):
            with connection.cursor() as cursor:
                cursor.execute("SHOW transaction_isolation")
                self.assertEqual(cursor.fetchone()[0], "repeatable read")
                cursor.execute("SHOW transaction_read_only")
                self.assertEqual(cursor.fetchone()[0], "on")
            return {}

        with patch("crm.monthly_summary._build_summary", side_effect=inspect_snapshot):
            data = build_summary(None, {})
        self.assertTrue(data["snapshot_id"])
        self.assertTrue(data["filter_signature"])

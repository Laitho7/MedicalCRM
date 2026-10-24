import json
from pathlib import Path

from django.contrib.auth.models import User
from django.core.management import call_command
from django.test import TestCase

from .duplicate_merge import build_merge_plan, source_links
from .models import Area, Doctor, Pharmacy, Representative, VisitReport, VisitReportUserState, ProductManager, ProductQuestion


class DuplicateMergePlanTests(TestCase):
    def setUp(self):
        area = Area.objects.create(name="Central")
        rep_user = User.objects.create_user("merge-rep")
        self.rep = Representative.objects.create(user=rep_user, area=area)
        self.area = area

    def test_plan_has_exactly_five_targets_and_preserves_report_dependents(self):
        canonical = Doctor.objects.create(pk=187, name="Enam", address="Renew", area=self.area, representative=self.rep, rating="B")
        duplicate = Doctor.objects.create(pk=455, name="Enam", address="Renew", area=self.area, representative=self.rep, rating="A")
        report = VisitReport.objects.create(doctor=duplicate, representative=self.rep, visit_date="2026-01-01", report="keep")
        VisitReportUserState.objects.create(report=report, user=self.rep.user, is_read=True)
        product_manager = ProductManager.objects.create(user=User.objects.create_user("merge-product-manager"))
        question = ProductQuestion.objects.create(
            report=report,
            asking_representative=self.rep,
            assigned_product_manager=product_manager,
            question_text="keep this question",
        )
        plan = build_merge_plan()
        self.assertEqual(plan["target_count"], 5)
        row = next(item for item in plan["rows"] if item["duplicate_id"] == 455)
        self.assertEqual(row["source_links"]["visit_reports"], [report.pk])
        self.assertEqual(row["source_links"]["report_user_states"], [report.user_states.first().pk])
        self.assertEqual(row["source_links"]["product_questions"], [question.pk])
        self.assertEqual(row["preserved_in_place"]["report_user_states"], [report.user_states.first().pk])
        self.assertEqual(canonical.pk, 187)

    def test_pharmacy_link_snapshot_includes_nearest_and_m2m(self):
        duplicate = Pharmacy.objects.create(pk=909, name="Ishraqat", area=self.area, representative=self.rep)
        doctor = Doctor.objects.create(pk=187, name="Doctor", area=self.area, representative=self.rep, rating="B", nearest_pharmacy=duplicate)
        doctor.related_pharmacies.add(duplicate)
        links = source_links("pharmacy", duplicate.pk)
        self.assertEqual(links["nearby_doctors"], [doctor.pk])
        self.assertEqual(links["related_doctors"], [doctor.pk])

    def test_preflight_command_is_postgresql_only(self):
        with self.assertRaises(Exception):
            call_command("preflight_duplicate_merge", output=Path("preflight.json"))

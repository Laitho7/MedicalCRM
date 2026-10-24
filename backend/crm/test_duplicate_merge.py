import hashlib
import json
from pathlib import Path

from django.contrib.auth.models import User
from django.core.management import call_command
from django.test import TestCase
from unittest.mock import patch

from .duplicate_merge import _verify_backup, apply_attempt_status, build_merge_plan, build_post_attempt_verification, build_read_only_merge_plan, direct_delete_blockers, doctor_187_invariant_diagnostic, source_links, write_merge_xlsx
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

    def test_empty_2501_is_not_rejected_by_the_direct_delete_guard(self):
        Pharmacy.objects.create(pk=2501, name="Ghfarji", area=self.area, representative=self.rep)
        plan = build_merge_plan()
        row = next(item for item in plan["rows"] if item["duplicate_id"] == 2501)
        self.assertEqual(row["source_link_total"], 0)
        self.assertTrue(row["safe_direct_delete"])
        self.assertEqual(direct_delete_blockers("pharmacy", 2501), [])
        self.assertTrue(all(item["included_in_deletion_guard"] for item in row["relation_coverage"]))

    def test_doctor_187_location_diagnostic_accepts_approved_arabic_area_variant(self):
        area = Area.objects.create(name="ابو رمانة")
        doctor = Doctor.objects.create(pk=187, name="Enam", address="  مركز   Renew ", area=area, representative=self.rep, rating="B")
        diagnostic = doctor_187_invariant_diagnostic(doctor)
        self.assertTrue(diagnostic["passed"])
        self.assertEqual(diagnostic["actual"], {"rating": "B", "area_id": area.pk, "area_name": "ابو رمانة", "address": "مركز renew"})
        self.assertEqual(diagnostic["expected"]["address_contains"], "renew")

    def test_doctor_187_location_diagnostic_reports_exact_mismatch(self):
        area = Area.objects.create(name="Shabandar")
        doctor = Doctor.objects.create(pk=187, name="Enam", address="Renew", area=area, representative=self.rep, rating="A")
        diagnostic = doctor_187_invariant_diagnostic(doctor)
        self.assertFalse(diagnostic["passed"])
        self.assertEqual(diagnostic["actual"]["rating"], "A")
        self.assertEqual(diagnostic["actual"]["area_name"], "shabandar")
        self.assertFalse(diagnostic["checks"]["rating_is_B"])
        self.assertFalse(diagnostic["checks"]["area_is_Abu_Rummaneh"])

    def test_preflight_command_is_postgresql_only(self):
        with self.assertRaises(Exception):
            call_command("preflight_duplicate_merge", output=Path("preflight.json"))

    def test_read_only_plan_wraps_unexpected_django_failure_without_traceback(self):
        with patch("crm.duplicate_merge.build_merge_plan", side_effect=RuntimeError("missing column crm_doctor.doctor_profile_id")):
            with self.assertRaisesMessage(Exception, "Read-only duplicate-merge linked-data inspection failed: RuntimeError: missing column crm_doctor.doctor_profile_id"):
                build_read_only_merge_plan()

    def test_xlsx_serializes_nested_relation_coverage_as_compact_json(self):
        relation_coverage = [{"relation": "visit_reports", "count": 1, "ids": [603], "included_in_deletion_guard": True}]
        plan = {
            "rows": [{
                "source_links": {"visit_reports": [603]},
                "canonical_links_before": {"visit_reports": []},
                "relation_coverage": relation_coverage,
                "nested": {"ids": [603, 1371]},
            }]
        }
        test_root = Path.cwd() / "reconciliation" / "test-duplicate-merge-xlsx"
        test_root.mkdir(parents=True, exist_ok=True)
        output = test_root / "merge.xlsx"
        try:
            write_merge_xlsx(output, plan)
            from openpyxl import load_workbook
            workbook = load_workbook(output, read_only=True, data_only=True)
            sheet = workbook["Merge plan"]
            headers = [cell.value for cell in next(sheet.iter_rows(min_row=1, max_row=1))]
            values = [cell.value for cell in next(sheet.iter_rows(min_row=2, max_row=2))]
            row = dict(zip(headers, values))
            self.assertEqual(row["relation_coverage"], json.dumps(relation_coverage, ensure_ascii=False, separators=(",", ":"), sort_keys=True))
            self.assertEqual(row["nested"], '{"ids":[603,1371]}')
            self.assertEqual(plan["rows"][0]["relation_coverage"], relation_coverage)
            workbook.close()
        finally:
            output.unlink(missing_ok=True)
            test_root.rmdir()

    def test_post_attempt_verifier_reports_only_approved_state_fields(self):
        canonical_doctor = Doctor.objects.create(pk=187, name="Enam", address="Renew", area=self.area, representative=self.rep, rating="B")
        canonical_pharmacy = Pharmacy.objects.create(pk=872, name="Ishraqat", area=self.area, representative=self.rep, rating="A")
        report_doctor = VisitReport.objects.create(pk=603, doctor=canonical_doctor, representative=self.rep, visit_date="2026-01-01", report="keep")
        report_pharmacy = VisitReport.objects.create(pk=1371, pharmacy=canonical_pharmacy, representative=self.rep, visit_date="2026-01-02", report="keep")
        doctor_232 = Doctor.objects.create(pk=232, name="Link", area=self.area, representative=self.rep, rating="B")
        doctor_232.related_pharmacies.add(canonical_pharmacy)
        result = build_post_attempt_verification()
        self.assertFalse(result["production_writes"])
        self.assertTrue(result["canonical_existence"]["187"])
        self.assertFalse(result["duplicate_existence"]["455"])
        self.assertEqual(result["reports"]["603"]["doctor_id"], 187)
        self.assertEqual(result["reports"]["1371"]["pharmacy_id"], 872)
        self.assertEqual(result["doctor_187"]["rating"], "B")
        self.assertEqual(result["pharmacy_872"]["rating"], "A")
        self.assertEqual(result["doctor_232_pharmacy_872"]["link_count"], 1)

    def test_apply_failure_status_distinguishes_rollback_from_post_commit_reporting(self):
        self.assertEqual(apply_attempt_status(False), "rolled_back_or_not_started")
        self.assertEqual(apply_attempt_status(True, reporting_failed=True), "committed_reporting_failed")

    def test_local_backup_manifest_fixture_accepts_utf8_bom_and_absolute_paths(self):
        fixture = Path(__file__).resolve().parents[2] / "ops" / "test-fixtures" / "MedicalCRM-20261024-173831.dump.json"
        fixture_payload = json.loads(fixture.read_text(encoding="utf-8-sig"))
        test_root = Path.cwd() / "reconciliation" / "test-duplicate-merge-manifest"
        test_root.mkdir(parents=True, exist_ok=True)
        archive = test_root / fixture_payload["filename"]
        manifest = test_root / fixture.name
        archive_bytes = b"representative local backup archive"
        archive.write_bytes(archive_bytes)
        fixture_payload["filename"] = archive.name
        fixture_payload["size_bytes"] = len(archive_bytes)
        fixture_payload["sha256"] = hashlib.sha256(archive_bytes).hexdigest()
        manifest.write_text("\ufeff" + json.dumps(fixture_payload), encoding="utf-8")
        try:
            verified = _verify_backup(archive.resolve(), manifest.resolve(), max_age_minutes=60)
            self.assertEqual(verified["filename"], archive.name)
            self.assertEqual(verified["size_bytes"], len(archive_bytes))
        finally:
            archive.unlink(missing_ok=True)
            manifest.unlink(missing_ok=True)
            test_root.rmdir()

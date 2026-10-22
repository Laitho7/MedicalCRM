import json
import unittest
from pathlib import Path

from openpyxl import Workbook, load_workbook

from ops.audit_customer_status_updates import audit, status_candidates


class CustomerStatusAuditRegressionTests(unittest.TestCase):
    def _workbook(self, path: Path) -> None:
        workbook = Workbook()
        doctors = workbook.active
        doctors.title = "\u0627\u0637\u0628\u0627\u0621"
        doctors.append(["\u0627\u0644\u0627\u0633\u0645", "\u0627\u0644\u0645\u0646\u0637\u0642\u0629", "\u0627\u0644\u062a\u0635\u0646\u064a\u0641", "\u062d\u0642\u0644 \u0625\u0636\u0627\u0641\u064a", "\u0645\u0644\u0627\u062d\u0638\u0627\u062a \u063a\u064a\u0631 \u0645\u062a\u0648\u0642\u0639\u0629"])
        doctors.append(["Nizar Al-Daqqar", "Tartus", "A", "", "\u0645\u0627\u062a"])
        doctors.append(["Majd Zaazou", "Tartus", "A", "\u0633\u0643\u0631 \u0627\u0644\u0645\u0631\u0643\u0632", ""])
        doctors.append(["Nebras Malhem", "Tartus", "B", "", "\u062a\u0631\u0643 \u0627\u0644\u0645\u0631\u0643\u0632"])
        doctors.append(["Samer Closed", "Tartus", "C", "\u0633\u0643\u0631\u062a\u064a\u0631\u0629 \u0645\u0645\u062a\u0627\u0632\u0629", "\u0633\u0627\u0641\u0631"])
        doctors.append(["Traveler", "Tartus", "A+", "\u0633\u0627\u0641\u0631\u062a", ""])
        pharmacies = workbook.create_sheet("\u0635\u064a\u062f\u0644\u064a\u0627\u062a")
        pharmacies.append(["\u0627\u0633\u0645 \u0627\u0644\u0635\u064a\u062f\u0644\u064a\u0629", "\u0627\u0644\u0645\u0646\u0637\u0642\u0629", "\u0627\u0644\u062a\u0635\u0646\u064a\u0641", "\u0628\u064a\u0627\u0646\u0627\u062a \u0625\u0636\u0627\u0641\u064a\u0629"])
        pharmacies.append(["Pharmacy X", "Tartus", "X", "X"])
        workbook.create_sheet("Sheet1").append(["\u0645\u063a\u0644\u0642", "\u0633\u0627\u0641\u0631", "X"])
        workbook.save(path)

    def _baseline(self, path: Path) -> None:
        workbook = Workbook()
        doctors = workbook.active
        doctors.title = "Doctors"
        doctors.append(["customer_type", "id", "name", "area", "governorate", "representative_name", "clinic_hours"])
        for index, name in enumerate(("Nizar Al-Daqqar", "Majd Zaazou", "Nebras Malhem", "Samer Closed", "Traveler"), 1):
            doctors.append(["doctor", index, name, "Tartus", "Tartus", "Rama Kabbani", ""])
        pharmacies = workbook.create_sheet("Pharmacies")
        pharmacies.append(["customer_type", "id", "name", "area", "governorate", "representative_name", "clinic_hours"])
        pharmacies.append(["pharmacy", 10, "Pharmacy X", "Tartus", "Tartus", "Rama Kabbani", ""])
        workbook.save(path)

    def test_rama_rows_scan_all_cells_and_preserve_phrase_column(self):
        root = Path.cwd() / "reconciliation" / "status-audit" / "test-fixtures"
        root.mkdir(parents=True, exist_ok=True)
        baseline = root / "baseline.xlsx"
        update = root / "Rama 2026-8.xlsx"
        self._baseline(baseline)
        self._workbook(update)
        result = audit(baseline, [update], root / "output")

        self.assertEqual(result["explicit_status_proposals"], 5)
        self.assertEqual(result["proposals_by_status"]["DECEASED"], 1)
        self.assertEqual(result["proposals_by_status"]["CLOSED"], 1)
        self.assertEqual(result["proposals_by_status"]["INACTIVE_TRAVELLED"], 2)
        self.assertEqual(result["proposals_by_status"]["AWAITING_NEW_LOCATION"], 1)

        manifest = json.loads((root / "output" / "customer-status-audit.json").read_text(encoding="utf-8"))
        nizar = next(row for row in manifest["rows"] if row["name"] == "Nizar Al-Daqqar")
        self.assertEqual(nizar["proposed_status"], "DECEASED")
        self.assertEqual(nizar["matched_phrase"], "\u0645\u0627\u062a")
        self.assertEqual(nizar["source_column"], "\u0645\u0644\u0627\u062d\u0638\u0627\u062a \u063a\u064a\u0631 \u0645\u062a\u0648\u0642\u0639\u0629")
        self.assertIn("\u0645\u0627\u062a", nizar["original_row_context"])

        workbook = load_workbook(root / "output" / "customer-status-audit.xlsx", read_only=True)
        self.assertIn("Status Proposals", workbook.sheetnames)
        self.assertEqual(workbook["Status Proposals"].max_row, 6)

    def test_pharmacy_x_is_not_a_status_and_boundary_avoids_secretary(self):
        self.assertEqual(status_candidates("\u0633\u0643\u0631 \u0627\u0644\u0645\u0631\u0643\u0632"), ["CLOSED"])
        self.assertEqual(status_candidates("\u0633\u0643\u0631\u062a\u064a\u0631\u0629 \u0645\u0645\u062a\u0627\u0632\u0629"), [])
        self.assertEqual(status_candidates("X"), [])


if __name__ == "__main__":
    unittest.main()

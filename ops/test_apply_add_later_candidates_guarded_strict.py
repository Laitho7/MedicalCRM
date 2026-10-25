import copy
import importlib.util
import unittest
from pathlib import Path

MODULE_PATH = Path(__file__).with_name("apply_add_later_candidates_guarded_strict.py")
spec = importlib.util.spec_from_file_location("guarded_add_later", MODULE_PATH)
guarded = importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(guarded)


def row(i, customer_type="doctor"):
    return {
        "review_row_id": f"U{i:04d}",
        "source_file": "source.xlsx",
        "source_sheet": "Doctors" if customer_type == "doctor" else "Pharmacies",
        "source_row": i,
        "customer_type": customer_type,
        "source_name": f"Name {i}",
        "representative_name": "Representative",
        "source_area": "Area",
        "rating": "A",
    }


def approved_payload():
    doctors = [row(i, "doctor") for i in range(1, 42)]
    pharmacies = [row(i, "pharmacy") for i in range(42, 49)]
    for item in doctors + pharmacies:
        item["representative_id"] = 10
        item["area_id"] = 20
    excluded = [row(i, "pharmacy") for i in range(100, 116)]
    return {
        "counts": {
            "source_add_later": 64,
            "eligible": 48,
            "eligible_doctors": 41,
            "eligible_pharmacies": 7,
            "excluded_possible_existing": 16,
            "excluded_missing_required_fields": 0,
            "excluded_non_unique_reference": 0,
            "duplicate_groups": 0,
        },
        "eligible_new_doctors": doctors,
        "eligible_new_pharmacies": pharmacies,
        "excluded_possible_existing": excluded,
        "excluded_missing_required_fields": [],
        "duplicate_source_candidates": [],
    }


class PreflightScopeTests(unittest.TestCase):
    def test_expected_exclusions_do_not_block_apply_scope(self):
        eligible, excluded_ids = guarded.validate_preflight(approved_payload())
        self.assertEqual(len(eligible), 48)
        self.assertEqual(len(excluded_ids), 16)

    def test_unexpected_exclusion_count_blocks(self):
        payload = approved_payload()
        payload["counts"]["excluded_possible_existing"] = 15
        payload["excluded_possible_existing"] = payload["excluded_possible_existing"][:-1]
        with self.assertRaises(ValueError):
            guarded.validate_preflight(payload)

    def test_missing_required_fields_block(self):
        payload = approved_payload()
        payload["counts"]["excluded_missing_required_fields"] = 1
        payload["excluded_missing_required_fields"] = [{"review_row_id": "U9999"}]
        with self.assertRaises(ValueError):
            guarded.validate_preflight(payload)

    def test_excluded_row_cannot_enter_eligible_set(self):
        payload = approved_payload()
        payload["eligible_new_doctors"][0] = copy.deepcopy(payload["excluded_possible_existing"][0])
        with self.assertRaises(ValueError):
            guarded.validate_preflight(payload)

    def test_source_row_drift_blocks(self):
        payload = approved_payload()
        payload["eligible_new_doctors"][0]["source_row"] = payload["eligible_new_doctors"][1]["source_row"]
        with self.assertRaises(ValueError):
            guarded.validate_preflight(payload)

    def test_u0052_style_non_unique_reference_is_excluded_not_blocking(self):
        payload = approved_payload()
        moved = payload["eligible_new_doctors"].pop(0)
        payload["excluded_non_unique_reference"] = [moved]
        payload["counts"]["eligible"] = 47
        payload["counts"]["eligible_doctors"] = 40
        payload["counts"]["excluded_non_unique_reference"] = 1
        eligible, excluded_ids = guarded.validate_preflight(payload)
        self.assertEqual(len(eligible), 47)
        self.assertIn("U0001", excluded_ids)

    def test_valid_ratings_are_accepted(self):
        for rating in ("A+", "A", "B", "C"):
            payload = approved_payload()
            payload["eligible_new_doctors"][0]["rating"] = rating
            eligible, _ = guarded.validate_preflight(payload)
            self.assertEqual(eligible[0]["rating"], rating)

    def test_null_or_invalid_rating_blocks_eligible_row(self):
        for rating in (None, "", "X", "unknown"):
            payload = approved_payload()
            payload["eligible_new_doctors"][0]["rating"] = rating
            with self.assertRaises(ValueError):
                guarded.validate_preflight(payload)

    def test_atomic_rollback_guard_is_present(self):
        source = MODULE_PATH.read_text(encoding="utf-8")
        self.assertIn("conn.rollback()", source)
        self.assertIn("conn.commit()", source)


if __name__ == "__main__":
    unittest.main()

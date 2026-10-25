import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "backend"))

from crm.identity_matching import normalize, possible_match


class ConsolidatedIdentityUnificationTests(unittest.TestCase):
    def test_arabic_spelling_and_phone_are_shared_identity_evidence(self):
        source = {
            "source_name": "أحمد محمد",
            "source_phone": "+963 94 123 4567",
            "source_area": "يبرود",
            "source_address": "شارع البلدية",
        }
        live = {
            "name": "احمد محمد",
            "phone": "0941234567",
            "area__name": "يبرود",
            "address": "شارع البلدية",
        }
        self.assertEqual(normalize(source["source_name"]), normalize(live["name"]))
        self.assertTrue(possible_match(source, live))

    def test_unrelated_identity_does_not_pass_without_evidence(self):
        self.assertFalse(possible_match(
            {"source_name": "سارة علي", "source_phone": "", "source_area": "دمشق", "source_address": "سوق 1"},
            {"name": "ليلى حسن", "phone": "", "area__name": "حلب", "address": "شارع 2"},
        ))

    def test_preflight_and_apply_reference_the_same_module(self):
        preflight = (ROOT / "ops/consolidated_add_candidate_preflight.py").read_text(encoding="utf-8")
        apply_service = (ROOT / "backend/crm/consolidated_creation.py").read_text(encoding="utf-8")
        self.assertIn("from crm.identity_matching import", preflight)
        self.assertIn("from .identity_matching import", apply_service)
        self.assertIn("possible_match", preflight)
        self.assertIn("possible_match", apply_service)


if __name__ == "__main__":
    unittest.main()

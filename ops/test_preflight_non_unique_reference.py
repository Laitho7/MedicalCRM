import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
path = ROOT / "ops" / "preflight_add_later_candidates.py"
spec = importlib.util.spec_from_file_location("add_later_preflight", path)
preflight = importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(preflight)


class NonUniqueReferenceTests(unittest.TestCase):
    def test_u0052_style_representative_is_not_guessed(self):
        refs = [{"id": 10, "name": "Representative"}, {"id": 11, "name": "Representative"}]
        matches = preflight.unique_reference_matches("Representative", refs)
        self.assertEqual([r["id"] for r in matches], [10, 11])
        self.assertNotEqual(len(matches), 1)

    def test_area_missing_is_not_resolved(self):
        refs = [{"id": 20, "name": "Known Area"}]
        self.assertEqual(preflight.unique_reference_matches("Unknown Area", refs), [])

    def test_rating_normalization_accepts_only_explicit_values(self):
        self.assertEqual(preflight.normalize_rating("A+"), "A+")
        self.assertEqual(preflight.normalize_rating("a"), "A")
        self.assertEqual(preflight.normalize_rating("B"), "B")
        self.assertEqual(preflight.normalize_rating("C"), "C")
        self.assertIsNone(preflight.normalize_rating("X"))
        self.assertIsNone(preflight.normalize_rating("unknown"))
        self.assertIsNone(preflight.normalize_rating(None))


if __name__ == "__main__":
    unittest.main()

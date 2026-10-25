import unittest

def map_rating(raw):
    value = str(raw or "").strip().upper().replace(" ", "")
    if value == "B+": return "B"
    if value in {"A+", "A", "B", "C"}: return value
    if value in {"X", "UNKNOWN"}: return "UNRATED"
    return None

class RatingResolutionRulesTests(unittest.TestCase):
    def test_b_plus_maps_to_b(self): self.assertEqual(map_rating("B+"), "B")
    def test_x_and_unknown_map_to_unrated(self):
        self.assertEqual(map_rating("X"), "UNRATED")
        self.assertEqual(map_rating("unknown"), "UNRATED")
    def test_unrelated_values_do_not_become_ratings(self): self.assertIsNone(map_rating("cosmetics"))

if __name__ == "__main__": unittest.main()

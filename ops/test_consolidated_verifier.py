import unittest
from verify_consolidated_attempt_read_only import classify
from consolidated_contract import load_approved

class VerifierTests(unittest.TestCase):
    def test_no_baseline_is_uncertain_even_without_matches(self):
        self.assertEqual(classify({'hash': 'x'}, None, False), 'UNCERTAIN_REQUIRES_REVIEW')

    def test_comparison_requires_unchanged_baseline_and_no_matches(self):
        self.assertEqual(classify({'hash': 'x'}, {'hash': 'x'}, False), 'CONFIRMED_UNCHANGED')
        self.assertEqual(classify({'hash': 'y'}, {'hash': 'x'}, False), 'UNCERTAIN_REQUIRES_REVIEW')
        self.assertEqual(classify({'hash': 'x'}, {'hash': 'x'}, True), 'UNCERTAIN_REQUIRES_REVIEW')

    def test_exact_local_approved_scope(self):
        _, rows = load_approved()
        self.assertEqual(len(rows), 43)
        self.assertFalse({'U0217', 'U0244', 'U0226'} & {r['review_row_id'] for r in rows})

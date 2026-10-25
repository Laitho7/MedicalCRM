import json
import unittest
from pathlib import Path
from compare_consolidated_attempt_with_backup import conninfo, local_admin

class BackupComparisonWorkflowTests(unittest.TestCase):
    def test_only_localhost_admin_urls_are_accepted(self):
        parsed, database, user, password = local_admin('postgresql://test:secret@127.0.0.1:5432/postgres')
        self.assertEqual(database, 'postgres')
        self.assertEqual(conninfo(parsed, 'medicalcrm_compare_test'), 'host=127.0.0.1 port=5432 dbname=medicalcrm_compare_test user=test sslmode=disable')
        with self.assertRaises(ValueError):
            local_admin('postgresql://test:secret@example.com:5432/postgres')

    def test_verifier_is_uncertain_without_historical_baseline(self):
        verifier = json.loads((Path(__file__).resolve().parents[1] / 'reconciliation/consolidated-add-candidate-apply-verification/post-attempt-read-only.json').read_text(encoding='utf-8'))
        self.assertEqual(verifier['outcome'], 'UNCERTAIN_REQUIRES_REVIEW')
        self.assertFalse(verifier['baseline_available'])
        self.assertEqual(verifier['rows_checked'], 43)

if __name__ == '__main__':
    unittest.main()

import unittest
from pathlib import Path


class PostAttemptVerifierWrapperTests(unittest.TestCase):
    def setUp(self):
        self.script = (Path(__file__).resolve().parent / "run_duplicate_merge_post_attempt_verifier.ps1").read_text(encoding="utf-8")

    def test_wrapper_is_read_only_and_reports_only_state_verification(self):
        self.assertIn("verify_duplicate_merge_post_attempt", self.script)
        self.assertIn("Production writes: false", self.script)
        self.assertNotIn("apply_duplicate_merge", self.script)
        self.assertIn("post-attempt-verification.json", self.script)
        self.assertIn("post-attempt-verification.xlsx", self.script)
        self.assertIn("-RedirectStandardOutput $stdoutPath", self.script)
        self.assertIn("-RedirectStandardError $stderrPath", self.script)
        self.assertIn("Read-Host 'Production PostgreSQL DATABASE_URL (hidden)' -AsSecureString", self.script)
        self.assertGreaterEqual(self.script.count("Remove-Item Env:DATABASE_URL"), 2)


if __name__ == "__main__":
    unittest.main()

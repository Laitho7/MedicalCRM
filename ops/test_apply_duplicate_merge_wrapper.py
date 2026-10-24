import unittest
from pathlib import Path


class ApplyDuplicateMergeWrapperTests(unittest.TestCase):
    def setUp(self):
        self.script = (Path(__file__).resolve().parent / "apply_duplicate_merge.ps1").read_text(encoding="utf-8")

    def test_requires_matching_fresh_manifest_and_exact_confirmation(self):
        self.assertIn(".dump.json", self.script)
        self.assertIn("Get-FileHash", self.script)
        self.assertIn("AddMinutes(-60)", self.script)
        self.assertIn("APPLY_APPROVED_DUPLICATE_MERGES", self.script)
        self.assertLess(self.script.index("Assert-BackupManifest"), self.script.index("$typedConfirmation = Read-Host"))
        self.assertLess(self.script.index("Assert-BackupManifest"), self.script.index("$secureDatabaseUrl = Read-Host"))

    def test_invokes_only_guarded_apply_and_clears_secrets(self):
        self.assertIn("apply_duplicate_merge", self.script)
        self.assertNotIn("preflight_duplicate_merge", self.script)
        self.assertNotIn("dry_run_duplicate_merge", self.script)
        self.assertGreaterEqual(self.script.count("Remove-Item Env:DATABASE_URL"), 2)
        self.assertIn("post-apply-verification.json", self.script)
        self.assertIn("[REDACTED_DATABASE_URL]", self.script)
        self.assertIn("backup_manifest=options[\"backup_manifest\"].resolve()", (Path(__file__).resolve().parents[1] / "backend" / "crm" / "management" / "commands" / "apply_duplicate_merge.py").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()

import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class ReportMonitorMigrationWorkflowTests(unittest.TestCase):
    def test_exact_target_and_shared_guards_are_present(self):
        common = (ROOT / "backend/crm/management/commands/report_monitor_migration_common.py").read_text(encoding="utf-8")
        apply = (ROOT / "backend/crm/management/commands/migrate_report_monitor_0019_only.py").read_text(encoding="utf-8")
        self.assertIn('TARGET_MIGRATION = "0019_report_monitor_role"', common)
        self.assertIn('pending != expected', common)
        self.assertIn('plan_nodes != expected', common)
        self.assertIn('assert_account_counts_unchanged', apply)
        self.assertIn('transaction.atomic()', apply)

    def test_wrappers_use_hidden_database_url_and_exact_manifest(self):
        for filename in ("preflight_report_monitor_migration.ps1", "migrate_report_monitor_0019.ps1"):
            script = (ROOT / "ops" / filename).read_text(encoding="utf-8")
            self.assertIn("Read-Host 'Production PostgreSQL DATABASE_URL (hidden)' -AsSecureString", script)
            self.assertRegex(script, r"\$(?:a|archive)\.Name \+ '\.json'")
            self.assertIn("0xFEFF", script)
            self.assertIn("backend\\venv\\Scripts\\python.exe", script)
            self.assertIn("Remove-Item Env:DATABASE_URL", script)

    def test_apply_wrapper_requires_exact_report_monitor_phrase(self):
        script = (ROOT / "ops/migrate_report_monitor_0019.ps1").read_text(encoding="utf-8")
        self.assertIn("MIGRATE_CRM_0019_REPORT_MONITOR_ONLY", script)
        self.assertNotIn("create_report_monitor_account", script)


if __name__ == "__main__":
    unittest.main()

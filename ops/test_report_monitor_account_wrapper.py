import unittest
from pathlib import Path


class ReportMonitorAccountWrapperTests(unittest.TestCase):
    def test_wrapper_is_credential_gated_and_runs_create_then_verify(self):
        script = (Path(__file__).resolve().parent / "create_report_monitor_account.ps1").read_text(encoding="utf-8")
        self.assertIn("Read-Host 'Production PostgreSQL DATABASE_URL (hidden)' -AsSecureString", script)
        self.assertIn("create_report_monitor_account", script)
        self.assertIn("verify_report_monitor_account", script)
        command = (Path(__file__).resolve().parents[1] / "backend" / "crm" / "management" / "commands" / "create_report_monitor_account.py").read_text(encoding="utf-8")
        self.assertIn("getpass", command)
        self.assertIn("Password for", command)
        self.assertIn("CREATE_REPORT_MONITOR_ACCOUNT", script)
        self.assertIn("Remove-Item Env:DATABASE_URL", script)
        self.assertIn("PRODUCTION_ACCOUNT_OPERATION", script)

import unittest
from pathlib import Path


class DuplicateResolutionWrapperTests(unittest.TestCase):
    def setUp(self):
        self.script = (Path(__file__).resolve().parent / "run_duplicate_resolution_read_only.ps1").read_text(encoding="utf-8")

    def test_wrapper_is_read_only_and_never_invokes_apply(self):
        self.assertIn("preflight_duplicate_merge", self.script)
        self.assertIn("dry_run_duplicate_merge", self.script)
        self.assertNotIn("apply_duplicate_resolution", self.script)
        self.assertIn("Production apply command invoked: false", self.script)
        self.assertIn("$stagingDirectory", self.script)
        self.assertIn("Move-Item -LiteralPath $stalePath", self.script)
        self.assertIn("if ($result.ExitCode -ne 0)", self.script)
        self.assertNotIn("$captured | ForEach-Object { Write-Output $_ }", self.script)

    def test_failed_django_phase_has_separate_sanitized_diagnostic(self):
        """Regression contract for a Django traceback on a failed phase."""
        self.assertNotIn("2>&1", self.script)
        self.assertIn("Start-Process", self.script)
        self.assertIn("-RedirectStandardOutput $stdoutPath", self.script)
        self.assertIn("-RedirectStandardError $stderrPath", self.script)
        self.assertIn("'Stdout:'", self.script)
        self.assertIn("'Stderr:'", self.script)
        self.assertIn("Phase: {0}", self.script)
        self.assertIn("Sanitized diagnostic: $diagnosticPath", self.script)
        self.assertIn("Read-only phase '$($phase.Name)' failed with exit code", self.script)
        self.assertIn("Treat process-start and stream-read failures as phase failures too", self.script)
        self.assertIn("Stderr = $_.Exception.ToString()", self.script)
        self.assertNotIn("Write-Output $_", self.script)

    def test_wrapper_uses_secure_prompt_venv_and_clears_database_url(self):
        self.assertIn("Read-Host 'Production PostgreSQL DATABASE_URL (hidden)' -AsSecureString", self.script)
        self.assertIn("backendDirectory 'venv\\Scripts\\python.exe'", self.script)
        self.assertGreaterEqual(self.script.count("Remove-Item Env:DATABASE_URL"), 2)
        self.assertIn("[REDACTED_DATABASE_URL]", self.script)


if __name__ == "__main__":
    unittest.main()

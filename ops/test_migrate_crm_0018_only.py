import os
import sys
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "backend"))
os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings")

import django

django.setup()

from crm.management.commands.migrate_crm_0018_only import (  # noqa: E402
    CONFIRMATION_PHRASE,
    MODELS,
    TARGET_APP,
    TARGET_MIGRATION,
)


class CRM0018MigrationWorkflowTests(unittest.TestCase):
    def test_wrapper_uses_manifest_and_validates_before_prompts(self):
        script = (ROOT / "ops" / "migrate_crm_0018_only.ps1").read_text(encoding="utf-8")
        self.assertIn("$BackupManifest", script)
        self.assertNotIn("$BackupSha256", script)
        self.assertIn("ConvertFrom-Json", script)
        self.assertIn("$manifestSize -ne $archiveItem.Length", script)
        self.assertIn("$actualHash -cne $manifestHash.ToLowerInvariant()", script)
        self.assertLess(script.index("ConvertFrom-Json"), script.index("Read-Host 'DATABASE_URL (hidden)'"))

    def test_target_is_exactly_crm_0018(self):
        self.assertEqual(TARGET_APP, "crm")
        self.assertEqual(TARGET_MIGRATION, "0018_doctor_operational_status_and_more")

    def test_required_aggregate_models_are_all_covered(self):
        self.assertEqual(
            set(MODELS),
            {
                "Doctors",
                "Pharmacies",
                "Reports",
                "Gifts",
                "Events",
                "Notifications",
                "PushDevices",
                "DoctorProfiles",
                "ProductQuestions",
            },
        )

    def test_confirmation_phrase_is_exact(self):
        self.assertEqual(CONFIRMATION_PHRASE, "MIGRATE_CRM_0018_ONLY")


if __name__ == "__main__":
    unittest.main()

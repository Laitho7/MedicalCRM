import os
import sys
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "backend"))
os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings")

import django

django.setup()

from crm.management.commands.apply_approved_customer_statuses import (  # noqa: E402
    APPROVED_UPDATES,
    CONFIRMATION_PHRASE,
    EXPECTED_COUNT,
)


class ApprovedCustomerStatusWorkflowTests(unittest.TestCase):
    def test_wrapper_uses_manifest_and_validates_before_prompts(self):
        script = (ROOT / "ops" / "apply_approved_customer_statuses.ps1").read_text(encoding="utf-8")
        self.assertIn("$BackupManifest", script)
        self.assertNotIn("$BackupSha256", script)
        self.assertIn("ConvertFrom-Json", script)
        self.assertIn("$manifestSize -ne $archiveItem.Length", script)
        self.assertIn("$actualHash -cne $manifestHash.ToLowerInvariant()", script)
        self.assertLess(script.index("ConvertFrom-Json"), script.index("Read-Host 'DATABASE_URL (hidden)'"))

    def test_allowlist_is_exactly_the_seven_approved_doctors(self):
        self.assertEqual(set(APPROVED_UPDATES), {64, 69, 141, 145, 158, 168, 185})
        self.assertEqual(len(APPROVED_UPDATES), EXPECTED_COUNT)
        self.assertEqual(
            {doctor_id: update["status"] for doctor_id, update in APPROVED_UPDATES.items()},
            {
                64: "INACTIVE_TRAVELLED",
                69: "INACTIVE_TRAVELLED",
                141: "INACTIVE_TRAVELLED",
                145: "INACTIVE_TRAVELLED",
                158: "INACTIVE_TRAVELLED",
                168: "CLOSED",
                185: "AWAITING_NEW_LOCATION",
            },
        )

    def test_each_allowlist_entry_has_preflight_identity_and_note(self):
        for doctor_id, update in APPROVED_UPDATES.items():
            with self.subTest(doctor_id=doctor_id):
                self.assertTrue(update["name"])
                self.assertTrue(update["representative"])
                self.assertTrue(update["area"])
                self.assertTrue(update["status_note"])

    def test_confirmation_phrase_is_explicit(self):
        self.assertEqual(
            CONFIRMATION_PHRASE,
            "APPLY_EXACTLY_7_APPROVED_CUSTOMER_STATUSES",
        )


if __name__ == "__main__":
    unittest.main()

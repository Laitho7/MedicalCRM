import os
import json
import sys
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "backend"))
os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings")

import django

django.setup()

import crm.management.commands.migrate_crm_0018_only as migration_workflow  # noqa: E402
from crm.management.commands.migrate_crm_0018_only import (  # noqa: E402
    CONFIRMATION_PHRASE,
    Command,
    MODELS,
    TARGET_APP,
    TARGET_MIGRATION,
)


class CRM0018MigrationWorkflowTests(unittest.TestCase):
    def test_pending_plan_uses_target_tuple(self):
        target_node = (TARGET_APP, TARGET_MIGRATION)
        fake_executor = SimpleNamespace(
            loader=SimpleNamespace(
                applied_migrations=set(),
                graph=SimpleNamespace(nodes={target_node: object()}),
            ),
            migration_plan=lambda targets: [
                (SimpleNamespace(app_label=TARGET_APP, name=TARGET_MIGRATION), False)
            ],
        )
        with patch.object(migration_workflow, "MigrationExecutor", return_value=fake_executor), patch.object(
            fake_executor, "migration_plan", wraps=fake_executor.migration_plan
        ) as migration_plan:
            pending_crm, plan_nodes = migration_workflow._pending_migrations()

        self.assertEqual(pending_crm, {target_node})
        self.assertEqual(plan_nodes, [target_node])
        migration_plan.assert_called_once_with([target_node])

    def test_preflight_failure_writes_sanitized_diagnostics(self):
        diagnostics_dir = Path("requested-diagnostics")
        with patch.dict(
            os.environ,
            {
                "DATABASE_URL": "postgresql://secret-user:secret-password@example.invalid/db",
                "CRM_MIGRATION_CONFIRMATION": CONFIRMATION_PHRASE,
            },
            clear=False,
        ), patch.object(migration_workflow.connection, "vendor", "postgresql"), patch.object(
            migration_workflow,
            "_verify_backup",
            return_value={"filename": "backup.dump", "size_bytes": 1, "sha256": "a" * 64},
        ), patch.object(
            migration_workflow,
            "_assert_exact_migration_state",
            side_effect=migration_workflow.CommandError("Unexpected pending CRM migration(s); refusing to apply anything."),
        ), patch.object(migration_workflow, "_write_diagnostics") as write_diagnostics:
            with self.assertRaises(migration_workflow.CommandError):
                Command().handle(
                    backup_archive=Path("backup.dump"),
                    backup_sha256=Path("backup.sha256"),
                    diagnostics_dir=diagnostics_dir,
                )

        write_diagnostics.assert_called_once()
        self.assertEqual(write_diagnostics.call_args.args[0], diagnostics_dir)
        diagnostics = write_diagnostics.call_args.args[1]
        self.assertEqual(diagnostics["status"], "rolled_back_or_not_started")
        self.assertNotIn("secret-password", json.dumps(diagnostics))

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

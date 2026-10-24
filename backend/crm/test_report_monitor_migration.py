import hashlib
import json
from pathlib import Path

from django.test import SimpleTestCase

from .management.commands.report_monitor_migration_common import verify_backup


class ReportMonitorMigrationManifestTests(SimpleTestCase):
    def test_bom_prefixed_local_backup_manifest_is_verified(self):
        fixture = Path(__file__).resolve().parents[2] / "ops" / "test-fixtures" / "MedicalCRM-20261024-173831.dump.json"
        payload = json.loads(fixture.read_text(encoding="utf-8-sig"))
        archive_bytes = b"representative report-monitor migration backup"
        root = Path.cwd() / "reconciliation" / "test-report-monitor-migration-manifest"
        root.mkdir(parents=True, exist_ok=True)
        archive = root / payload["filename"]
        manifest = root / f"{archive.name}.json"
        try:
            archive.write_bytes(archive_bytes)
            payload.update({
                "filename": archive.name,
                "size_bytes": len(archive_bytes),
                "sha256": hashlib.sha256(archive_bytes).hexdigest(),
            })
            manifest.write_text("\ufeff" + json.dumps(payload), encoding="utf-8")
            verified = verify_backup(archive, manifest, max_age_minutes=60)
            self.assertEqual(verified["filename"], archive.name)
            self.assertEqual(verified["size_bytes"], len(archive_bytes))
        finally:
            archive.unlink(missing_ok=True)
            manifest.unlink(missing_ok=True)
            root.rmdir()

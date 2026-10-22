"""Gated, production-safe workflow for crm.0018 only.

This command is prepared for a human-run migration window. It never derives a
migration target, applies another app migration, or prints credentials.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
from datetime import date, datetime, timezone
from decimal import Decimal
from pathlib import Path

from django.core.management import call_command
from django.core.management.base import BaseCommand, CommandError
from django.db import connection, transaction
from django.db.migrations.executor import MigrationExecutor
from django.db.migrations.recorder import MigrationRecorder

from crm.models import (
    CustomerEvent,
    Doctor,
    DoctorProfile,
    Gift,
    Notification,
    Pharmacy,
    ProductQuestion,
    PushDevice,
    VisitReport,
)


TARGET_APP = "crm"
TARGET_MIGRATION = "0018_doctor_operational_status_and_more"
CONFIRMATION_PHRASE = "MIGRATE_CRM_0018_ONLY"
DEFAULT_DIAGNOSTICS_DIR = Path(__file__).resolve().parents[4] / "reconciliation" / "migration-0018"
MODELS = {
    "Doctors": Doctor,
    "Pharmacies": Pharmacy,
    "Reports": VisitReport,
    "Gifts": Gift,
    "Events": CustomerEvent,
    "Notifications": Notification,
    "PushDevices": PushDevice,
    "DoctorProfiles": DoctorProfile,
    "ProductQuestions": ProductQuestion,
}
STATUS_FIELDS = {"operational_status", "operational_status_note"}


def _backup_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _verify_backup(archive: Path, checksum_file: Path, max_age_minutes: int = 60) -> dict[str, object]:
    archive = archive.resolve()
    checksum_file = checksum_file.resolve()
    if not archive.is_file() or archive.stat().st_size <= 0:
        raise CommandError("The required local PostgreSQL backup archive is missing or empty.")
    if not checksum_file.is_file():
        raise CommandError("The required local backup checksum file is missing.")
    age_seconds = datetime.now(timezone.utc).timestamp() - archive.stat().st_mtime
    if age_seconds < 0 or age_seconds > max_age_minutes * 60:
        raise CommandError("The local backup archive is not fresh enough.")
    expected = checksum_file.read_text(encoding="ascii").strip().split()[0]
    if not re.fullmatch(r"[0-9a-fA-F]{64}", expected):
        raise CommandError("The local backup checksum file is invalid.")
    actual = _backup_sha256(archive)
    if actual.casefold() != expected.casefold():
        raise CommandError("The local backup checksum does not match the archive.")
    return {"filename": archive.name, "sha256": actual, "size_bytes": archive.stat().st_size}


def _safe_value(value: object) -> str:
    if isinstance(value, (datetime, date)):
        return value.isoformat()
    if isinstance(value, Decimal):
        return format(value, "f")
    if isinstance(value, bytes):
        return value.hex()
    return "" if value is None else str(value)


def _aggregate_model(model, *, exclude_fields: set[str] | None = None) -> dict[str, object]:
    excluded = exclude_fields or set()
    fields = [field for field in model._meta.concrete_fields if field.name not in excluded]
    digest = hashlib.sha256()
    count = 0
    id_sum = 0
    for row in model.objects.order_by("pk").values_list(*(field.attname for field in fields)):
        count += 1
        pk = row[0]
        if isinstance(pk, int):
            id_sum += pk
        digest.update("\x1f".join(_safe_value(value) for value in row).encode("utf-8"))
        digest.update(b"\n")
    return {"count": count, "id_sum": id_sum, "sha256": digest.hexdigest()}


def _aggregates() -> dict[str, dict[str, object]]:
    return {
        label: _aggregate_model(model, exclude_fields=STATUS_FIELDS if label in {"Doctors", "Pharmacies"} else None)
        for label, model in MODELS.items()
    }


def _pending_migrations() -> tuple[set[tuple[str, str]], list[tuple[str, str]]]:
    executor = MigrationExecutor(connection)
    loader = executor.loader
    applied = loader.applied_migrations
    pending_crm = {
        node for node in loader.graph.nodes
        if node[0] == TARGET_APP and node not in applied
    }
    target_node = (TARGET_APP, TARGET_MIGRATION)
    if target_node not in loader.graph.nodes:
        raise CommandError("crm.0018 is not present in the migration graph.")
    if target_node in applied:
        raise CommandError("crm.0018 is already applied; refusing to run again.")
    plan = executor.migration_plan([loader.graph.nodes[target_node]])
    plan_nodes = [(migration.app_label, migration.name) for migration, backwards in plan if not backwards]
    return pending_crm, plan_nodes


def _assert_exact_migration_state() -> None:
    pending_crm, plan_nodes = _pending_migrations()
    target_node = (TARGET_APP, TARGET_MIGRATION)
    if pending_crm != {target_node}:
        raise CommandError("Unexpected pending CRM migration(s); refusing to apply anything.")
    if plan_nodes != [target_node]:
        raise CommandError("The migration plan contains an unexpected dependency; refusing to apply anything.")


def _assert_columns_exist() -> None:
    table = Doctor._meta.db_table
    columns = {description.name for description in connection.introspection.get_table_description(connection.cursor(), table)}
    expected = {Doctor._meta.get_field(field).column for field in STATUS_FIELDS}
    if not expected.issubset(columns):
        raise CommandError("The Doctor operational-status columns were not created.")
    pharmacy_table = Pharmacy._meta.db_table
    pharmacy_columns = {description.name for description in connection.introspection.get_table_description(connection.cursor(), pharmacy_table)}
    expected_pharmacy = {Pharmacy._meta.get_field(field).column for field in STATUS_FIELDS}
    if not expected_pharmacy.issubset(pharmacy_columns):
        raise CommandError("The Pharmacy operational-status columns were not created.")


def _write_diagnostics(directory: Path, payload: dict[str, object]) -> None:
    directory.mkdir(parents=True, exist_ok=True)
    filename = datetime.now(timezone.utc).strftime("migration-0018-%Y%m%dT%H%M%SZ.json")
    (directory / filename).write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


class Command(BaseCommand):
    help = "Apply only crm.0018 after strict backup, migration, and aggregate checks."

    def add_arguments(self, parser):
        parser.add_argument("--backup-archive", type=Path, required=True)
        parser.add_argument("--backup-sha256", type=Path, required=True)
        parser.add_argument("--diagnostics-dir", type=Path, default=DEFAULT_DIAGNOSTICS_DIR)

    def handle(self, *args, **options):
        diagnostics = {
            "migration": f"{TARGET_APP}.{TARGET_MIGRATION}",
            "status": "not_started",
            "database_vendor_required": "postgresql",
        }
        try:
            if not os.getenv("DATABASE_URL", "").strip():
                raise CommandError("DATABASE_URL is required.")
            if connection.vendor != "postgresql":
                raise CommandError("The connected database is not PostgreSQL; no migration was attempted.")
            if os.getenv("CRM_MIGRATION_CONFIRMATION", "") != CONFIRMATION_PHRASE:
                raise CommandError("The exact confirmation phrase is required.")
            diagnostics["backup"] = _verify_backup(options["backup_archive"], options["backup_sha256"])
            _assert_exact_migration_state()

            with transaction.atomic():
                before = _aggregates()
                call_command("migrate", TARGET_APP, TARGET_MIGRATION, interactive=False, verbosity=0)
                _assert_columns_exist()
                after = _aggregates()
                for label in MODELS:
                    if before[label]["count"] != after[label]["count"] or before[label]["id_sum"] != after[label]["id_sum"]:
                        raise CommandError(f"Aggregate row identity changed for {label}; migration rolled back.")
                    if label not in {"Doctors", "Pharmacies"} and before[label]["sha256"] != after[label]["sha256"]:
                        raise CommandError(f"Unexpected data change detected for {label}; migration rolled back.")
                if Doctor.objects.exclude(operational_status="ACTIVE").exists():
                    raise CommandError("Not every Doctor has operational_status=ACTIVE; migration rolled back.")
                if Pharmacy.objects.exclude(operational_status="ACTIVE").exists():
                    raise CommandError("Not every Pharmacy has operational_status=ACTIVE; migration rolled back.")
                if not MigrationRecorder.Migration.objects.filter(app=TARGET_APP, name=TARGET_MIGRATION).exists():
                    raise CommandError("crm.0018 was not recorded as applied; migration rolled back.")
                diagnostics["before"] = before
                diagnostics["after"] = after

            diagnostics["status"] = "committed"
            _write_diagnostics(options["diagnostics_dir"], diagnostics)
            self.stdout.write(json.dumps({"status": "committed", "migration": f"{TARGET_APP}.{TARGET_MIGRATION}"}, sort_keys=True))
        except Exception:
            diagnostics["status"] = "rolled_back_or_not_started"
            try:
                _write_diagnostics(options["diagnostics_dir"], diagnostics)
            except OSError:
                pass
            raise

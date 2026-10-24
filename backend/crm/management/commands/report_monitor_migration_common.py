"""Shared read-only guards for the crm.0019 Report Monitor migration workflow."""

from __future__ import annotations

import hashlib
import json
from datetime import datetime, timezone
from pathlib import Path

from django.contrib.auth.models import User
from django.core.management.base import CommandError
from django.db import connection
from django.db.migrations.executor import MigrationExecutor

from crm.models import Manager


TARGET_APP = "crm"
TARGET_MIGRATION = "0019_report_monitor_role"
TARGET_NODE = (TARGET_APP, TARGET_MIGRATION)
CONFIRMATION_PHRASE = "MIGRATE_CRM_0019_REPORT_MONITOR_ONLY"


def verify_backup(archive_path: Path, manifest_path: Path, max_age_minutes: int = 60) -> dict[str, object]:
    archive = archive_path.resolve()
    manifest_file = manifest_path.resolve()
    if not archive.is_file() or archive.stat().st_size <= 0:
        raise CommandError("The required local PostgreSQL backup archive is missing or empty.")
    expected_manifest_name = f"{archive.name}.json"
    if manifest_file.name != expected_manifest_name:
        raise CommandError("The backup manifest must be the exact matching .dump.json file.")
    try:
        # The existing Windows local-backup workflow writes UTF-8 with BOM.
        manifest = json.loads(manifest_file.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        raise CommandError("The backup manifest is not valid JSON.")
    if not isinstance(manifest, dict):
        raise CommandError("The backup manifest must contain one JSON object.")
    for key in ("filename", "size_bytes", "sha256"):
        if key not in manifest:
            raise CommandError(f"The backup manifest is missing '{key}'.")
    if manifest["filename"] != archive.name:
        raise CommandError("The backup manifest filename does not match the archive.")
    try:
        size_bytes = int(manifest["size_bytes"])
    except (TypeError, ValueError):
        raise CommandError("The backup manifest size_bytes value is invalid.")
    if size_bytes <= 0 or size_bytes != archive.stat().st_size:
        raise CommandError("The backup archive size does not match its manifest.")
    expected_hash = str(manifest["sha256"]).strip().lower()
    if len(expected_hash) != 64 or any(character not in "0123456789abcdef" for character in expected_hash):
        raise CommandError("The backup manifest sha256 value is invalid.")
    digest = hashlib.sha256()
    with archive.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    actual_hash = digest.hexdigest()
    if actual_hash != expected_hash:
        raise CommandError("The backup archive SHA-256 does not match its manifest.")
    age_seconds = datetime.now(timezone.utc).timestamp() - archive.stat().st_mtime
    if age_seconds < 0 or age_seconds > max_age_minutes * 60:
        raise CommandError("The local backup archive is not fresh enough.")
    return {"filename": archive.name, "size_bytes": size_bytes, "sha256": actual_hash}


def assert_postgresql() -> None:
    if connection.vendor != "postgresql":
        raise CommandError("The connected database is not PostgreSQL; refusing to continue.")


def migration_state() -> dict[str, object]:
    executor = MigrationExecutor(connection)
    loader = executor.loader
    applied = loader.applied_migrations
    if TARGET_NODE not in loader.graph.nodes:
        raise CommandError("crm.0019_report_monitor_role is not present in the migration graph.")
    pending = sorted(f"{app}.{name}" for app, name in loader.graph.nodes if app == TARGET_APP and (app, name) not in applied)
    if TARGET_NODE in applied:
        raise CommandError("crm.0019_report_monitor_role is already applied; refusing to run again.")
    plan = executor.migration_plan([TARGET_NODE])
    plan_nodes = [f"{migration.app_label}.{migration.name}" for migration, backwards in plan if not backwards]
    expected = [f"{TARGET_APP}.{TARGET_MIGRATION}"]
    if pending != expected or plan_nodes != expected:
        raise CommandError("Unexpected pending CRM migrations; refusing to apply anything.")
    return {"pending_crm": pending, "plan": plan_nodes, "target_applied": False}


def assert_committed_migration_state() -> dict[str, object]:
    executor = MigrationExecutor(connection)
    loader = executor.loader
    if TARGET_NODE not in loader.applied_migrations:
        raise CommandError("crm.0019_report_monitor_role was not recorded as applied.")
    pending = sorted(f"{app}.{name}" for app, name in loader.graph.nodes if app == TARGET_APP and (app, name) not in loader.applied_migrations)
    if pending:
        raise CommandError("Unexpected pending CRM migration(s) remain after migration.")
    return {"pending_crm": pending, "target_applied": True}


def account_counts() -> dict[str, int]:
    return {
        "users": User.objects.count(),
        "active_users": User.objects.filter(is_active=True).count(),
        "staff_users": User.objects.filter(is_staff=True).count(),
        "superusers": User.objects.filter(is_superuser=True).count(),
        "managers": Manager.objects.count(),
        "active_managers": Manager.objects.filter(is_active=True).count(),
        "manager_role_manager": Manager.objects.filter(role=Manager.ROLE_MANAGER).count(),
        "manager_role_general_manager": Manager.objects.filter(role=Manager.ROLE_GENERAL_MANAGER).count(),
        "manager_role_report_monitor": Manager.objects.filter(role=Manager.ROLE_REPORT_MONITOR).count(),
    }


def assert_account_counts_unchanged(before: dict[str, int], after: dict[str, int]) -> None:
    if before != after:
        raise CommandError("Existing account or role counts changed; migration rolled back.")

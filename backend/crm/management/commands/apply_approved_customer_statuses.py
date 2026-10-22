"""Apply only the seven explicitly approved customer operational statuses.

This command is intentionally gated for a human-run production workflow. It
does not read update workbooks or derive any additional proposal.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
from datetime import datetime, timezone
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError
from django.db import connection, transaction

from crm.models import Doctor


CONFIRMATION_PHRASE = "APPLY_EXACTLY_7_APPROVED_CUSTOMER_STATUSES"
EXPECTED_COUNT = 7
ROOT = Path(__file__).resolve().parents[4]
DEFAULT_DIAGNOSTICS_DIR = ROOT / "reconciliation" / "status-apply"

# This is the complete, immutable approval allowlist. Do not expand it from a
# workbook, audit report, unmatched row, or review row at runtime.
APPROVED_UPDATES = {
    64: {
        "name": "لمى زهرالدين",
        "representative": "Lynn Ghanem",
        "area": "جرمانا",
        "status": "INACTIVE_TRAVELLED",
        "status_note": "سافر",
    },
    69: {
        "name": "غدير حوشان",
        "representative": "Lynn Ghanem",
        "area": "جرمانا",
        "status": "INACTIVE_TRAVELLED",
        "status_note": "سافر",
    },
    141: {
        "name": "منال الصباغ",
        "representative": "Rama Kabbani",
        "area": "روضة",
        "status": "INACTIVE_TRAVELLED",
        "status_note": "سافر",
    },
    145: {
        "name": "عبير عساف",
        "representative": "Rama Kabbani",
        "area": "مزة أوتوستراد",
        "status": "INACTIVE_TRAVELLED",
        "status_note": "سافر",
    },
    158: {
        "name": "ريم عمران",
        "representative": "Rama Kabbani",
        "area": "مزة شيخ سعد",
        "status": "INACTIVE_TRAVELLED",
        "status_note": "سافر",
    },
    168: {
        "name": "يارا الزعيم",
        "representative": "Rama Kabbani",
        "area": "عرنوس",
        "status": "CLOSED",
        "status_note": "سكر",
    },
    185: {
        "name": "مجد زعزوع",
        "representative": "Rama Kabbani",
        "area": "شهبندر",
        "status": "AWAITING_NEW_LOCATION",
        "status_note": "ترك المركز",
    },
}


def _normalized(value: object) -> str:
    text = "" if value is None else str(value).strip().casefold()
    text = "".join(char for char in text if not char.isspace() or char == " ")
    text = re.sub(r"\s+", " ", text)
    return text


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
        raise CommandError("The required local backup archive is missing or empty.")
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


def _representative_name(doctor: Doctor) -> str:
    if not doctor.representative or not doctor.representative.user:
        return ""
    return doctor.representative.user.get_full_name().strip()


def _lock_all_customer_statuses() -> dict[tuple[str, int], str]:
    snapshot = {}
    for doctor_id, status in Doctor.objects.select_for_update().values_list("id", "operational_status"):
        snapshot[("doctor", doctor_id)] = status
    from crm.models import Pharmacy

    for pharmacy_id, status in Pharmacy.objects.select_for_update().values_list("id", "operational_status"):
        snapshot[("pharmacy", pharmacy_id)] = status
    return snapshot


def _preflight(doctors: dict[int, Doctor]) -> None:
    if set(doctors) != set(APPROVED_UPDATES):
        raise CommandError("The preflight did not return exactly the seven approved Doctor IDs.")
    for doctor_id, expected in APPROVED_UPDATES.items():
        doctor = doctors[doctor_id]
        if doctor.operational_status != "ACTIVE":
            raise CommandError("A target Doctor is no longer ACTIVE; no write was attempted.")
        if _normalized(doctor.name) != _normalized(expected["name"]):
            raise CommandError("A target Doctor name no longer matches the approved allowlist.")
        if _normalized(_representative_name(doctor)) != _normalized(expected["representative"]):
            raise CommandError("A target Doctor representative no longer matches the approved allowlist.")
        if _normalized(doctor.area.name if doctor.area else "") != _normalized(expected["area"]):
            raise CommandError("A target Doctor area no longer matches the approved allowlist.")


def _write_diagnostics(directory: Path, payload: dict[str, object]) -> None:
    directory.mkdir(parents=True, exist_ok=True)
    filename = datetime.now(timezone.utc).strftime("status-apply-%Y%m%dT%H%M%SZ.json")
    (directory / filename).write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


class Command(BaseCommand):
    help = "Apply exactly seven approved operational statuses after strict preflight."

    def add_arguments(self, parser):
        parser.add_argument("--backup-archive", type=Path, required=True)
        parser.add_argument("--backup-sha256", type=Path, required=True)
        parser.add_argument("--diagnostics-dir", type=Path, default=DEFAULT_DIAGNOSTICS_DIR)

    def handle(self, *args, **options):
        diagnostics = {
            "target_count": EXPECTED_COUNT,
            "target_ids": sorted(APPROVED_UPDATES),
            "database_vendor_required": "postgresql",
            "status": "not_started",
        }
        try:
            if not os.getenv("DATABASE_URL", "").strip():
                raise CommandError("DATABASE_URL is required.")
            if connection.vendor != "postgresql":
                raise CommandError("The connected database is not PostgreSQL; no write was attempted.")
            if os.getenv("APPROVED_STATUS_CONFIRMATION", "") != CONFIRMATION_PHRASE:
                raise CommandError("The exact confirmation phrase is required.")
            diagnostics["backup"] = _verify_backup(options["backup_archive"], options["backup_sha256"])

            committed_snapshot = None
            with transaction.atomic():
                before = _lock_all_customer_statuses()
                doctors = {
                    doctor.id: doctor
                    for doctor in Doctor.objects.select_for_update(of=("self",)).select_related("area", "representative__user").filter(id__in=APPROVED_UPDATES)
                }
                _preflight(doctors)
                for doctor_id, expected in APPROVED_UPDATES.items():
                    doctor = doctors[doctor_id]
                    doctor.operational_status = expected["status"]
                    doctor.operational_status_note = expected["status_note"]
                    doctor.save(update_fields=["operational_status", "operational_status_note"])

                after = {
                    ("doctor", doctor_id): status
                    for doctor_id, status in Doctor.objects.values_list("id", "operational_status")
                }
                from crm.models import Pharmacy

                after.update({
                    ("pharmacy", pharmacy_id): status
                    for pharmacy_id, status in Pharmacy.objects.values_list("id", "operational_status")
                })
                changed = {key for key in before if before[key] != after.get(key)}
                if changed != {("doctor", doctor_id) for doctor_id in APPROVED_UPDATES}:
                    raise CommandError("The transaction changed a status outside the seven approved Doctor IDs.")
                if any(after[("doctor", doctor_id)] != expected["status"] for doctor_id, expected in APPROVED_UPDATES.items()):
                    raise CommandError("The transaction did not produce the exact approved statuses.")
                diagnostics["written_count"] = len(changed)
                committed_snapshot = after

            # Re-read immediately after commit to verify the exact committed
            # database state. The locked, pre-commit comparison above is the
            # rollback gate for every mutation.
            post_commit = {
                ("doctor", doctor_id): status
                for doctor_id, status in Doctor.objects.values_list("id", "operational_status")
            }
            from crm.models import Pharmacy

            post_commit.update({
                ("pharmacy", pharmacy_id): status
                for pharmacy_id, status in Pharmacy.objects.values_list("id", "operational_status")
            })
            if post_commit != committed_snapshot:
                raise CommandError("Post-commit verification found an unexpected operational-status change.")
            diagnostics["verified_exact_count"] = EXPECTED_COUNT

            diagnostics["status"] = "committed"
            _write_diagnostics(options["diagnostics_dir"], diagnostics)
            self.stdout.write(json.dumps({"status": "committed", "written_count": EXPECTED_COUNT}, sort_keys=True))
        except Exception:
            diagnostics["status"] = "rolled_back_or_not_started"
            try:
                _write_diagnostics(options["diagnostics_dir"], diagnostics)
            except OSError:
                pass
            raise

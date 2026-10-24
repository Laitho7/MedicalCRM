"""Explicitly gated, atomic application of the confirmed duplicate plan.

This command is intentionally not invoked by the audit or dry-run commands.
"""

import json
import os
from datetime import datetime, timezone
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError
from django.db import connection, transaction

from crm.duplicate_resolution import DECISIONS, linked_counts
from crm.models import Doctor, Pharmacy
from .apply_approved_customer_statuses import _verify_backup


CONFIRMATION = "APPLY_CONFIRMED_DUPLICATE_RESOLUTION"


class Command(BaseCommand):
    help = "Apply the reviewed duplicate plan only after explicit approval and fresh reports."

    def add_arguments(self, parser):
        parser.add_argument("--preflight", type=Path, required=True)
        parser.add_argument("--dry-run", type=Path, required=True)
        parser.add_argument("--backup-archive", type=Path, required=True)
        parser.add_argument("--backup-sha256", type=Path, required=True)
        parser.add_argument("--diagnostics", type=Path, required=True)

    def handle(self, *args, **options):
        if connection.vendor != "postgresql":
            raise CommandError("Production duplicate resolution requires PostgreSQL; no write attempted.")
        if os.getenv("DUPLICATE_RESOLUTION_CONFIRMATION") != CONFIRMATION:
            raise CommandError("Exact explicit confirmation is required; no write attempted.")
        for key in ("preflight", "dry_run"):
            if not options[key].is_file():
                raise CommandError(f"Missing {key} report; no write attempted.")

        diagnostics = {"status": "not_started", "started_at_utc": datetime.now(timezone.utc).isoformat()}
        try:
            diagnostics["backup"] = _verify_backup(options["backup_archive"], options["backup_sha256"])
            preflight = json.loads(options["preflight"].read_text(encoding="utf-8"))
            dry_run = json.loads(options["dry_run"].read_text(encoding="utf-8"))
            if preflight.get("audit_type") != "duplicate_resolution_read_only_preflight":
                raise CommandError("The supplied preflight report is not the duplicate-resolution audit.")
            if dry_run.get("dry_run_type") != "duplicate_resolution":
                raise CommandError("The supplied dry-run report is not the duplicate-resolution dry run.")
            with transaction.atomic():
                with connection.cursor() as cursor:
                    cursor.execute("SET TRANSACTION ISOLATION LEVEL SERIALIZABLE")
                # Lock every in-scope row before checking counts, preventing a
                # concurrent link from appearing after the safety check.
                for decision in DECISIONS:
                    model = Pharmacy if decision.record_type == "pharmacy" else Doctor
                    list(model.objects.select_for_update().filter(pk__in=(decision.canonical_id, *decision.duplicate_ids)))
                for decision in DECISIONS:
                    model = Pharmacy if decision.record_type == "pharmacy" else Doctor
                    canonical = model.objects.get(pk=decision.canonical_id)
                    if decision.record_type == "doctor" and decision.canonical_id == 187:
                        if canonical.rating != "B":
                            raise CommandError("Refused: canonical Doctor 187 rating is no longer B.")
                        area_name = canonical.area.name if canonical.area else ""
                        address = canonical.address or ""
                        if "abu rummaneh" not in area_name.casefold() or "renew" not in address.casefold():
                            raise CommandError("Refused: Doctor 187 is not still in Abu Rummaneh / Renew.")
                    if decision.rating and canonical.rating != decision.rating:
                        model.objects.filter(pk=canonical.pk).update(rating=decision.rating)
                    for duplicate_id in decision.duplicate_ids:
                        duplicate = model.objects.filter(pk=duplicate_id).first()
                        if duplicate is None:
                            continue
                        counts = linked_counts(decision.record_type, duplicate_id)
                        if counts["linked_total"]:
                            raise CommandError(f"Refused deletion of {decision.record_type} {duplicate_id}: linked data exists.")
                        duplicate.delete()
                diagnostics["status"] = "committed"
        except Exception:
            diagnostics["status"] = "rolled_back_or_not_started"
            raise
        finally:
            output = options["diagnostics"].resolve()
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_text(json.dumps(diagnostics, indent=2) + "\n", encoding="utf-8")
        self.stdout.write(json.dumps(diagnostics, sort_keys=True))

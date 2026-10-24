"""Produce the exact proposed duplicate-resolution changes without writing."""

import json
from datetime import datetime, timezone
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError

from crm.duplicate_resolution import DECISIONS, plan_rows, write_xlsx


class Command(BaseCommand):
    help = "Show proposed rating updates and guarded deletions without writing."

    def add_arguments(self, parser):
        parser.add_argument("--output", type=Path, required=True)
        parser.add_argument("--preflight", type=Path, required=True)

    def handle(self, *args, **options):
        try:
            preflight = json.loads(options["preflight"].read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            raise CommandError(f"Invalid preflight report: {exc}") from exc
        rows = plan_rows()
        deletions = [
            {"record_type": row["record_type"], "id": row["id"], "action": "delete"}
            for row in rows if row.get("role") == "duplicate" and row.get("safe_to_delete")
        ]
        retained = [
            {"record_type": row["record_type"], "id": row["id"], "action": "retain", "reason": row.get("retention_reason")}
            for row in rows if row.get("role") == "duplicate" and not row.get("safe_to_delete")
        ]
        updates = []
        for decision in DECISIONS:
            if decision.rating:
                row = next(x for x in rows if x.get("id") == decision.canonical_id and x.get("record_type") == decision.record_type)
                updates.append({"record_type": decision.record_type, "id": decision.canonical_id, "field": "rating", "from": row.get("rating"), "to": decision.rating, "action": "update" if row.get("rating") != decision.rating else "no_change"})
        payload = {
            "dry_run_type": "duplicate_resolution",
            "generated_at_utc": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
            "production_writes": False,
            "preflight_report": str(options["preflight"].resolve()),
            "preflight_deletable_ids_at_review": preflight.get("deletable_duplicate_ids", []),
            "rating_updates": updates,
            "proposed_deletions": deletions,
            "retained_duplicates": retained,
            "note": "This is a proposal only. No customer, history, notification, or source-workbook data was changed.",
        }
        output = options["output"].resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        write_xlsx(output.with_suffix(".xlsx"), {
            "Rating updates": updates,
            "Proposed deletions": deletions,
            "Retained duplicates": retained,
        })
        self.stdout.write(str(output))

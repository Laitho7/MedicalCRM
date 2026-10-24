"""Read-only dry run for the approved duplicate MERGE workflow."""

import json
from pathlib import Path
from django.core.management.base import BaseCommand, CommandError
from django.db import connection, transaction
from crm.duplicate_merge import build_read_only_merge_plan, write_merge_xlsx


class Command(BaseCommand):
    help = "Create a read-only duplicate merge dry-run report."

    def add_arguments(self, parser):
        parser.add_argument("--preflight", type=Path, required=True)
        parser.add_argument("--preflight-source-label", type=Path)
        parser.add_argument("--output", type=Path, required=True)

    def handle(self, *args, **options):
        try:
            preflight = json.loads(options["preflight"].read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            raise CommandError(f"Invalid preflight report: {exc}") from exc
        if preflight.get("merge_type") != "duplicate_customer_merge_read_only_plan":
            raise CommandError("The supplied report is not a duplicate merge preflight.")
        if connection.vendor != "postgresql":
            raise CommandError("Merge dry run requires PostgreSQL; no write attempted.")
        with transaction.atomic():
            with connection.cursor() as cursor:
                cursor.execute("SET TRANSACTION READ ONLY")
            current = build_read_only_merge_plan()
        payload = {
            **current,
            "dry_run": True,
            "preflight_source": str((options["preflight_source_label"] or options["preflight"]).resolve()),
            "preflight_matches_current": current["rows"] == preflight.get("rows"),
            "proposed_rating_updates": [
                {"record_type": row["record_type"], "id": row["canonical_id"], "from": row["canonical_rating"], "to": row["target_rating"]}
                for row in current["rows"] if row.get("target_rating") and row.get("canonical_rating") != row.get("target_rating")
            ],
            "proposed_deletions": [
                {"record_type": row["record_type"], "id": row["duplicate_id"], "after": row["action"]}
                for row in current["rows"]
            ],
            "production_writes": False,
        }
        if not payload["preflight_matches_current"]:
            raise CommandError("Linked data changed since preflight; rerun the preflight.")
        output = options["output"].resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        write_merge_xlsx(output.with_suffix(".xlsx"), payload)
        self.stdout.write(str(output))

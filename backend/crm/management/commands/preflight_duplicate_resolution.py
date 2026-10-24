"""Read-only preflight for the confirmed duplicate-resolution decisions."""

import json
from datetime import datetime, timezone
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError
from django.db import connection, transaction

from crm.duplicate_resolution import plan_rows, write_xlsx


ROOT = Path(__file__).resolve().parents[4]


class Command(BaseCommand):
    help = "Audit duplicate candidates and all known linked data without writing."

    def add_arguments(self, parser):
        parser.add_argument("--output", type=Path, required=True)

    def handle(self, *args, **options):
        if connection.vendor not in {"postgresql", "sqlite"}:
            raise CommandError("Unsupported database; audit not run.")
        with transaction.atomic():
            if connection.vendor == "postgresql":
                with connection.cursor() as cursor:
                    cursor.execute("SET TRANSACTION READ ONLY")
            rows = plan_rows()
        payload = {
            "audit_type": "duplicate_resolution_read_only_preflight",
            "generated_at_utc": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
            "database_vendor": connection.vendor,
            "production_writes": False,
            "rows": rows,
            "deletable_duplicate_ids": [row["id"] for row in rows if row.get("safe_to_delete")],
            "retained_duplicate_ids": [row["id"] for row in rows if row.get("role") == "duplicate" and not row.get("safe_to_delete")],
            "safety": "A duplicate is deletable only when every reported linked-data count is zero.",
        }
        output = options["output"].resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        write_xlsx(output.with_suffix(".xlsx"), {"Candidates": [
            {"record_type": row.get("record_type"), "id": row.get("id"), "role": row.get("role"), "exists": row.get("exists"), "name": row.get("name"), "rating": row.get("rating"), "area": row.get("area"), "safe_to_delete": row.get("safe_to_delete"), "retention_reason": row.get("retention_reason"), **row.get("counts", {})}
            for row in rows
        ]})
        self.stdout.write(str(output))

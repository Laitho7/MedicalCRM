"""Read-only verifier for an uncertain duplicate-merge apply attempt."""

import json
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError
from django.db import connection, transaction

from crm.duplicate_merge import build_post_attempt_verification
from crm.duplicate_resolution import write_xlsx


class Command(BaseCommand):
    help = "Verify duplicate-merge state after an uncertain apply attempt without writing."

    def add_arguments(self, parser):
        parser.add_argument("--output", type=Path, required=True)

    def handle(self, *args, **options):
        if connection.vendor != "postgresql":
            raise CommandError("Post-attempt verification requires PostgreSQL; no write attempted.")
        with transaction.atomic():
            with connection.cursor() as cursor:
                cursor.execute("SET TRANSACTION READ ONLY")
            report = build_post_attempt_verification()
        output = options["output"].resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        rows = []
        for category, values in report.items():
            if isinstance(values, dict) and category not in {"reports"}:
                rows.append({"category": category, **values})
        for report_id, values in report["reports"].items():
            rows.append({"category": f"report_{report_id}", **values})
        write_xlsx(output.with_suffix(".xlsx"), {"Post-attempt verification": rows})
        self.stdout.write(str(output))

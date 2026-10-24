"""Read-only preflight for the approved duplicate MERGE workflow."""

from pathlib import Path
from django.core.management.base import BaseCommand, CommandError
from django.db import connection, transaction
from crm.duplicate_merge import build_read_only_merge_plan, write_merge_xlsx


class Command(BaseCommand):
    help = "Create a read-only five-duplicate merge plan and report."

    def add_arguments(self, parser):
        parser.add_argument("--output", type=Path, required=True)

    def handle(self, *args, **options):
        if connection.vendor != "postgresql":
            raise CommandError("Merge preflight requires PostgreSQL; no write attempted.")
        with transaction.atomic():
            with connection.cursor() as cursor:
                cursor.execute("SET TRANSACTION READ ONLY")
            plan = build_read_only_merge_plan()
        output = options["output"].resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(__import__("json").dumps(plan, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        write_merge_xlsx(output.with_suffix(".xlsx"), plan)
        self.stdout.write(str(output))

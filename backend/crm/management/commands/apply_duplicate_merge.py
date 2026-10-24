"""Apply the approved duplicate MERGE through the guarded transaction only."""

import json
from datetime import datetime, timezone
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError

from crm.duplicate_merge import MERGE_CONFIRMATION, apply_merge
from crm.duplicate_resolution import write_xlsx


class Command(BaseCommand):
    help = "Apply the approved duplicate merge after backup and exact confirmation gates."

    def add_arguments(self, parser):
        parser.add_argument("--preflight", type=Path, required=True)
        parser.add_argument("--dry-run", type=Path, required=True)
        parser.add_argument("--backup-archive", type=Path, required=True)
        parser.add_argument("--backup-manifest", type=Path, required=True)
        parser.add_argument("--diagnostics", type=Path, required=True)
        parser.add_argument("--verification", type=Path, required=True)

    def handle(self, *args, **options):
        if __import__("os").environ.get("DUPLICATE_MERGE_CONFIRMATION") != MERGE_CONFIRMATION:
            raise CommandError("The exact duplicate-merge confirmation phrase is required.")
        verification = apply_merge(
            preflight_report=options["preflight"].resolve(),
            dry_run_report=options["dry_run"].resolve(),
            backup_archive=options["backup_archive"].resolve(),
            backup_manifest=options["backup_manifest"].resolve(),
            diagnostics=options["diagnostics"].resolve(),
        )
        report = {
            "verification_type": "duplicate_merge_post_apply_verification",
            "generated_at_utc": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
            "production_writes": True,
            **verification,
        }
        output = options["verification"].resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        try:
            output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
            rows = []
            for category, values in report.items():
                if isinstance(values, dict):
                    rows.append({"category": category, **{key: value for key, value in values.items() if not isinstance(value, (dict, list))}})
            write_xlsx(output.with_suffix(".xlsx"), {"Verification": rows})
        except Exception as exc:
            # apply_merge has already committed at this point; never describe
            # a report-generation failure as a transaction rollback.
            options["diagnostics"].resolve().write_text(
                json.dumps({
                    "status": "committed_reporting_failed",
                    "production_writes": True,
                    "error_type": type(exc).__name__,
                }, indent=2) + "\n",
                encoding="utf-8",
            )
            raise CommandError("Duplicate merge committed, but post-commit verification report generation failed; run the read-only post-attempt verifier.") from None
        self.stdout.write(json.dumps(report, ensure_ascii=False, sort_keys=True))

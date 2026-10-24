"""Read-only preflight for crm.0019_report_monitor_role."""

import json
import os
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError
from django.core.management import call_command
from django.db import connection

from .report_monitor_migration_common import account_counts, assert_postgresql, migration_state, verify_backup


class Command(BaseCommand):
    help = "Audit the exact Report Monitor migration without applying it."

    def add_arguments(self, parser):
        parser.add_argument("--backup-archive", type=Path, required=True)
        parser.add_argument("--backup-manifest", type=Path, required=True)

    def handle(self, *args, **options):
        if not os.getenv("DATABASE_URL", "").strip():
            raise CommandError("DATABASE_URL is required.")
        assert_postgresql()
        call_command("check", verbosity=0)
        report = {
            "status": "preflight_ok",
            "database_vendor": connection.vendor,
            "migration": "crm.0019_report_monitor_role",
            "backup": verify_backup(options["backup_archive"], options["backup_manifest"]),
            "migration_state": migration_state(),
            "account_counts": account_counts(),
            "read_only": True,
        }
        self.stdout.write(json.dumps(report, sort_keys=True))

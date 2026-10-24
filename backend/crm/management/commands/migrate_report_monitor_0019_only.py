"""Guarded atomic application of crm.0019_report_monitor_role only."""

import json
import os
from pathlib import Path

from django.core.management import call_command
from django.core.management.base import BaseCommand, CommandError
from django.db import transaction

from .report_monitor_migration_common import (
    CONFIRMATION_PHRASE,
    TARGET_APP,
    TARGET_MIGRATION,
    account_counts,
    assert_account_counts_unchanged,
    assert_committed_migration_state,
    assert_postgresql,
    migration_state,
    verify_backup,
)


class Command(BaseCommand):
    help = "Apply only crm.0019_report_monitor_role after strict guards."

    def add_arguments(self, parser):
        parser.add_argument("--backup-archive", type=Path, required=True)
        parser.add_argument("--backup-manifest", type=Path, required=True)

    def handle(self, *args, **options):
        if not os.getenv("DATABASE_URL", "").strip():
            raise CommandError("DATABASE_URL is required.")
        if os.getenv("CRM_MIGRATION_CONFIRMATION") != CONFIRMATION_PHRASE:
            raise CommandError("The exact confirmation phrase is required.")
        assert_postgresql()
        backup = verify_backup(options["backup_archive"], options["backup_manifest"])
        migration_state()
        call_command("check", verbosity=0)
        with transaction.atomic():
            before = account_counts()
            call_command("migrate", TARGET_APP, TARGET_MIGRATION, interactive=False, verbosity=0)
            call_command("check", verbosity=0)
            after = account_counts()
            assert_account_counts_unchanged(before, after)
            assert_committed_migration_state()
        self.stdout.write(json.dumps({
            "status": "committed",
            "migration": f"{TARGET_APP}.{TARGET_MIGRATION}",
            "backup": backup,
            "account_counts": account_counts(),
        }, sort_keys=True))

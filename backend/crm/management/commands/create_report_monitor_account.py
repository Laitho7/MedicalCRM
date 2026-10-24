"""Credential-gated creation of the protected Report Monitor account."""

import os
from getpass import getpass

from django.contrib.auth.models import User
from django.core.management.base import BaseCommand, CommandError
from django.db import connection, transaction

from crm.models import Manager, ManagerGovernorateScope, Representative


class Command(BaseCommand):
    help = "Create the protected production Report Monitor account for mansor.altaoil."
    username = "mansor.altaoil"

    def _require_production_database(self):
        if os.getenv("PRODUCTION_ACCOUNT_OPERATION") != "1":
            raise CommandError("Refusing to run without the production operation marker.")
        if os.getenv("DEBUG", "").strip().lower() not in {"0", "false", "no", "off"}:
            raise CommandError("Refusing to run unless DEBUG is explicitly false.")
        if os.getenv("DB_ENGINE", "").strip().lower() not in {"postgres", "postgresql", "django.db.backends.postgresql"}:
            raise CommandError("Refusing to run unless DB_ENGINE is PostgreSQL.")
        if not os.getenv("DATABASE_URL", "").strip() or connection.vendor != "postgresql":
            raise CommandError("Refusing to run unless the active database is PostgreSQL and DATABASE_URL is set.")

    def handle(self, *args, **options):
        self._require_production_database()
        if User.objects.filter(username=self.username).exists():
            raise CommandError("The requested username already exists; no account was created.")
        password = getpass(f"Password for {self.username}: ")
        confirmation = getpass("Confirm password: ")
        if not password or password != confirmation:
            raise CommandError("Passwords did not match; no account was created.")
        with transaction.atomic():
            if User.objects.select_for_update().filter(username=self.username).exists():
                raise CommandError("The requested username already exists; no account was created.")
            user = User.objects.create_user(username=self.username, password=password, is_active=True, is_staff=False, is_superuser=False)
            manager = Manager.objects.create(user=user, role=Manager.ROLE_REPORT_MONITOR, is_active=True)
            if (
                User.objects.filter(username=self.username, is_active=True).count() != 1
                or Manager.objects.filter(user=user, role=Manager.ROLE_REPORT_MONITOR, is_active=True).count() != 1
                or Representative.objects.filter(user=user).exists()
                or Representative.objects.filter(manager=manager).exists()
                or ManagerGovernorateScope.objects.filter(manager=manager).exists()
                or user.is_staff
                or user.is_superuser
            ):
                raise CommandError("Post-creation verification failed; the transaction was rolled back.")
        self.stdout.write(self.style.SUCCESS(f"Created and verified active Report Monitor account: {self.username}"))

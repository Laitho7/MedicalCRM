"""Read-only verification of the protected Report Monitor account."""

import os

from django.contrib.auth.models import User
from django.core.management.base import BaseCommand, CommandError
from django.db import connection

from crm.models import Manager, ManagerGovernorateScope, Representative


class Command(BaseCommand):
    help = "Verify the protected production Report Monitor account without writing."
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
        users = User.objects.filter(username=self.username, is_active=True)
        managers = Manager.objects.filter(user__username=self.username, user__is_active=True, role=Manager.ROLE_REPORT_MONITOR, is_active=True)
        user = users.first()
        manager = managers.first()
        if (
            users.count() != 1
            or managers.count() != 1
            or user is None
            or user.is_staff
            or user.is_superuser
            or manager is None
            or Representative.objects.filter(user=user).exists()
            or Representative.objects.filter(manager=manager).exists()
            or ManagerGovernorateScope.objects.filter(manager=manager).exists()
        ):
            raise CommandError("Report Monitor account verification failed.")
        self.stdout.write(self.style.SUCCESS("Verified: exactly one active non-elevated Report Monitor account exists with no representative assignment or scopes."))

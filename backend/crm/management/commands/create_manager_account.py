from getpass import getpass

from django.contrib.auth.models import User
from django.core.management.base import CommandError, BaseCommand
from django.db import transaction

from crm.models import Manager


class Command(BaseCommand):
    help = "Create the protected production Manager account for raghad.mahrous."

    username = "raghad.mahrous"

    def handle(self, *args, **options):
        if User.objects.filter(username=self.username).exists():
            raise CommandError("The requested username already exists; no account was created.")

        password = getpass("Password for raghad.mahrous: ")
        confirmation = getpass("Confirm password: ")
        if not password or password != confirmation:
            raise CommandError("Passwords did not match; no account was created.")

        with transaction.atomic():
            user = User.objects.create_user(
                username=self.username,
                password=password,
                is_active=True,
                is_staff=False,
                is_superuser=False,
            )
            Manager.objects.create(
                user=user,
                role=Manager.ROLE_MANAGER,
                is_active=True,
            )

        user_count = User.objects.filter(username=self.username).count()
        manager_count = Manager.objects.filter(
            user__username=self.username,
            role=Manager.ROLE_MANAGER,
            is_active=True,
        ).count()
        if user_count != 1 or manager_count != 1:
            raise CommandError("Post-creation verification failed.")
        self.stdout.write(self.style.SUCCESS(f"Created active Manager account: {self.username}"))

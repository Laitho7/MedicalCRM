from django.core.management.base import BaseCommand

from crm.services import generate_due_notifications


class Command(BaseCommand):
    help = (
        "Generate due gift, recurring gift, birthday, "
        "and customer-event notifications."
    )

    def handle(self, *args, **options):
        created_count = generate_due_notifications()

        self.stdout.write(
            self.style.SUCCESS(
                (
                    "Notification generation completed. "
                    f"Created: {created_count}"
                )
            )
        )
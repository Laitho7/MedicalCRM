from datetime import timedelta

from django.core.management.base import BaseCommand, CommandError
from django.utils import timezone

from crm.models import Gift
from crm.services import generate_due_notifications


class Command(BaseCommand):
    help = (
        "Generate due gift, recurring gift, birthday, "
        "and customer-event notifications."
    )

    def add_arguments(self, parser):
        parser.add_argument(
            "--gift-id",
            type=int,
            help="Generate reminders for only this eligible gift.",
        )

    def handle(self, *args, **options):
        gift_id = options.get("gift_id")
        if gift_id is None:
            created_count = generate_due_notifications()
        else:
            try:
                gift = Gift.objects.get(pk=gift_id)
            except Gift.DoesNotExist as exc:
                raise CommandError(f"Gift {gift_id} does not exist.") from exc

            today = timezone.localdate()
            if (
                gift.delivered
                or gift.cancelled
                or gift.representative_id is None
                or gift.gift_date > today + timedelta(days=7)
            ):
                raise CommandError(
                    f"Gift {gift_id} is not eligible for today's reminder run."
                )
            created_count = generate_due_notifications(gift_id=gift_id)

        self.stdout.write(
            self.style.SUCCESS(
                (
                    "Notification generation completed. "
                    f"Created: {created_count}"
                )
            )
        )

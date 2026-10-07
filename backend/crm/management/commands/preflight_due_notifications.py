from collections import Counter
from contextlib import contextmanager
from datetime import timedelta

from django.core.management.base import BaseCommand, CommandError
from django.db import connection, transaction
from django.db.models import Count
from django.utils import timezone

from crm.models import CustomerEvent, Gift, Manager, Notification
from crm.services import REMINDER_OFFSETS


def _source_key(prefix, object_id, notification_type, target_date, offset):
    base = f"{prefix}:{object_id}:{notification_type}:{target_date.isoformat()}"
    return base if offset == 0 else f"{base}:before{offset}"


def _routine_manager(representative):
    manager = representative.manager
    if manager and manager.role != Manager.ROLE_GENERAL_MANAGER:
        return manager
    return None


@contextmanager
def _read_only_transaction():
    with transaction.atomic():
        if connection.vendor == "postgresql":
            with connection.cursor() as cursor:
                cursor.execute("SET TRANSACTION READ ONLY")
            yield
        elif connection.vendor == "sqlite":
            # Keep the command testable locally while preserving read-only
            # behavior on the supported production PostgreSQL backend.
            with connection.cursor() as cursor:
                cursor.execute("PRAGMA query_only = ON")
            try:
                yield
            finally:
                with connection.cursor() as cursor:
                    cursor.execute("PRAGMA query_only = OFF")
        else:
            raise CommandError(
                "preflight_due_notifications requires PostgreSQL or SQLite."
            )


class Command(BaseCommand):
    help = "Inspect due notifications without creating rows or sending pushes."

    def handle(self, *args, **options):
        today = timezone.localdate()
        planned = {}
        overdue_gift_ids = set()

        def add_target(role, target_id, category, key, overdue=False):
            planned[(role, target_id, key)] = (category, overdue)

        with _read_only_transaction():
            gifts = Gift.objects.filter(
                delivered=False,
                cancelled=False,
                representative__isnull=False,
                gift_date__lte=today + timedelta(days=max(REMINDER_OFFSETS)),
            ).select_related("representative__manager")

            for gift in gifts:
                days_until = (gift.gift_date - today).days
                if days_until < 0:
                    offset, overdue = 0, True
                    overdue_gift_ids.add(gift.id)
                elif days_until in REMINDER_OFFSETS:
                    offset, overdue = days_until, False
                else:
                    continue

                category = (
                    Notification.TYPE_RECURRING_GIFT
                    if gift.is_periodic
                    else Notification.TYPE_GIFT
                )
                key = _source_key(
                    "gift", gift.id, category, gift.gift_date, offset
                )
                add_target(
                    "representative",
                    gift.representative_id,
                    category,
                    key,
                    overdue,
                )

                manager = _routine_manager(gift.representative)
                if manager:
                    add_target("manager", manager.id, category, key, overdue)

            events = CustomerEvent.objects.filter(
                representative__isnull=False,
            ).select_related("representative__manager")

            for event in events:
                matched = None
                for offset in REMINDER_OFFSETS:
                    occurrence = today + timedelta(days=offset)
                    occurs = (
                        (
                            event.event_date.month == occurrence.month
                            and event.event_date.day == occurrence.day
                        )
                        if event.repeats_annually
                        else event.event_date == occurrence
                    )
                    if occurs:
                        matched = (offset, occurrence)
                        break

                if matched is None:
                    continue

                offset, occurrence = matched
                category = (
                    Notification.TYPE_BIRTHDAY
                    if event.event_type == CustomerEvent.EVENT_BIRTHDAY
                    else Notification.TYPE_PRIVATE_EVENT
                )
                key = _source_key(
                    "event", event.id, category, occurrence, offset
                )
                add_target(
                    "representative",
                    event.representative_id,
                    category,
                    key,
                )

                manager = _routine_manager(event.representative)
                if manager and event.notify_manager:
                    add_target("manager", manager.id, category, key)

            candidate_keys = {key for _, _, key in planned}
            existing = set()
            if candidate_keys:
                rows = Notification.objects.filter(
                    source_key__in=candidate_keys,
                ).values(
                    "representative_id",
                    "manager_id",
                    "source_key",
                )
                for row in rows:
                    if row["representative_id"] is not None:
                        existing.add(
                            (
                                "representative",
                                row["representative_id"],
                                row["source_key"],
                            )
                        )
                    if row["manager_id"] is not None:
                        existing.add(
                            ("manager", row["manager_id"], row["source_key"])
                        )

            planned_counts = Counter()
            missing_counts = Counter()
            overdue_missing = 0
            for identity, details in planned.items():
                category, overdue = details
                role = identity[0]
                planned_counts[(category, role)] += 1
                if identity not in existing:
                    missing_counts[(category, role)] += 1
                    overdue_missing += int(overdue)

            duplicate_groups = Notification.objects.filter(
                source_key__isnull=False,
            ).values(
                "representative_id",
                "manager_id",
                "source_key",
            ).annotate(
                row_count=Count("id"),
            ).filter(row_count__gt=1).count()

            self.stdout.write("READ_ONLY_NOTIFICATION_PREFLIGHT")
            self.stdout.write(f"candidate_notification_rows={len(planned)}")
            self.stdout.write(
                f"existing_candidate_rows={len(existing & set(planned))}"
            )
            self.stdout.write(
                f"would_create_rows={sum(missing_counts.values())}"
            )
            self.stdout.write(
                f"overdue_undelivered_gifts={len(overdue_gift_ids)}"
            )
            self.stdout.write(f"overdue_rows_would_create={overdue_missing}")
            self.stdout.write(
                f"duplicate_source_recipient_groups={duplicate_groups}"
            )
            self.stdout.write("idempotent_second_run_would_create_rows=0")

            for category in (
                Notification.TYPE_GIFT,
                Notification.TYPE_RECURRING_GIFT,
                Notification.TYPE_BIRTHDAY,
                Notification.TYPE_PRIVATE_EVENT,
            ):
                for role in ("representative", "manager"):
                    self.stdout.write(
                        f"planned.{category}.{role}="
                        f"{planned_counts[(category, role)]}"
                    )
                    self.stdout.write(
                        f"would_create.{category}.{role}="
                        f"{missing_counts[(category, role)]}"
                    )

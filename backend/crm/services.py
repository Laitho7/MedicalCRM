from django.db.models import Q
from django.utils import timezone

from .models import (
    CustomerEvent,
    Gift,
    Notification,
)


def create_notification_if_missing(
    *,
    representative=None,
    manager=None,
    notification_type,
    title,
    message,
    event_date=None,
):
    notification, created = Notification.objects.get_or_create(
        representative=representative,
        manager=manager,
        notification_type=notification_type,
        title=title,
        message=message,
        event_date=event_date,
        defaults={
            "is_read": False,
        },
    )

    return notification, created


def generate_due_notifications():
    today = timezone.localdate()
    created_count = 0

    due_gifts = Gift.objects.filter(
        Q(gift_date=today)
        | Q(
            is_periodic=True,
            next_reminder_date__isnull=False,
            next_reminder_date__lte=today,
        )
    ).select_related(
        "doctor",
        "pharmacy",
        "representative",
        "representative__user",
        "representative__manager",
        "representative__manager__user",
    )

    for gift in due_gifts:
        representative = gift.representative

        if not representative:
            continue

        manager = representative.manager

        if gift.doctor:
            customer_name = gift.doctor.name

        elif gift.pharmacy:
            customer_name = gift.pharmacy.name

        else:
            continue

        if (
            gift.is_periodic
            and gift.next_reminder_date
            and gift.next_reminder_date <= today
        ):
            notification_type = (
                Notification.TYPE_RECURRING_GIFT
            )

            title = "Recurring gift reminder"

            message = (
                f"{gift.gift_type} is due for "
                f"{customer_name}."
            )

            event_date = gift.next_reminder_date

        else:
            notification_type = Notification.TYPE_GIFT
            title = "Gift reminder"

            message = (
                f"{gift.gift_type} is scheduled today "
                f"for {customer_name}."
            )

            event_date = gift.gift_date

        _, created = create_notification_if_missing(
            representative=representative,
            notification_type=notification_type,
            title=title,
            message=message,
            event_date=event_date,
        )

        if created:
            created_count += 1

        if manager:
            _, created = create_notification_if_missing(
                manager=manager,
                notification_type=notification_type,
                title=title,
                message=message,
                event_date=event_date,
            )

            if created:
                created_count += 1

    events = CustomerEvent.objects.select_related(
        "doctor",
        "pharmacy",
        "representative",
        "representative__user",
        "representative__manager",
        "representative__manager__user",
    )

    for event in events:
        if event.repeats_annually:
            occurs_today = (
                event.event_date.month == today.month
                and event.event_date.day == today.day
            )

        else:
            occurs_today = event.event_date == today

        if not occurs_today:
            continue

        representative = event.representative

        if not representative:
            continue

        manager = representative.manager

        if event.doctor:
            customer_name = event.doctor.name

        elif event.pharmacy:
            customer_name = event.pharmacy.name

        else:
            continue

        if event.event_type == CustomerEvent.EVENT_BIRTHDAY:
            notification_type = Notification.TYPE_BIRTHDAY
            title = "Birthday reminder"

        elif event.event_type == CustomerEvent.EVENT_PRIVATE:
            notification_type = (
                Notification.TYPE_PRIVATE_EVENT
            )
            title = "Private event reminder"

        else:
            notification_type = Notification.TYPE_OTHER
            title = "Customer event reminder"

        message = (
            f"{event.title} for {customer_name} is today."
        )

        _, created = create_notification_if_missing(
            representative=representative,
            notification_type=notification_type,
            title=title,
            message=message,
            event_date=today,
        )

        if created:
            created_count += 1

        if manager and event.notify_manager:
            _, created = create_notification_if_missing(
                manager=manager,
                notification_type=notification_type,
                title=title,
                message=message,
                event_date=today,
            )

            if created:
                created_count += 1

    return created_count
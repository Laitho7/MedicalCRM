from calendar import monthrange
from datetime import timedelta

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


def add_months(original_date, number_of_months):
    month_index = original_date.month - 1 + number_of_months
    year = original_date.year + month_index // 12
    month = month_index % 12 + 1
    day = min(original_date.day, monthrange(year, month)[1])
    return original_date.replace(year=year, month=month, day=day)


def next_recurrence_date(original_date, recurrence_frequency):
    if recurrence_frequency == Gift.RECURRENCE_WEEKLY:
        return original_date + timedelta(days=7)
    if recurrence_frequency == Gift.RECURRENCE_MONTHLY:
        return add_months(original_date, 1)
    if recurrence_frequency == Gift.RECURRENCE_EVERY_THREE_MONTHS:
        return add_months(original_date, 3)
    return None


def customer_events_between(queryset, start_date, end_date):
    """Include one-off dates and annual month/day occurrences in a range."""
    annual_dates = Q()
    current_date = start_date
    while current_date <= end_date:
        annual_dates |= Q(
            event_date__month=current_date.month,
            event_date__day=current_date.day,
        )
        current_date += timedelta(days=1)

    return queryset.filter(
        Q(
            repeats_annually=False,
            event_date__gte=start_date,
            event_date__lte=end_date,
        )
        | Q(repeats_annually=True) & annual_dates
    )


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

        if notification_type == Notification.TYPE_RECURRING_GIFT:
            next_date = gift.next_reminder_date
            while next_date and next_date <= today:
                next_date = next_recurrence_date(
                    next_date,
                    gift.recurrence_frequency,
                )
            if next_date != gift.next_reminder_date:
                gift.next_reminder_date = next_date
                gift.save(update_fields=["next_reminder_date", "updated_at"])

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

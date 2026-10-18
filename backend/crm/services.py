from calendar import monthrange
from datetime import timedelta

from django.db import transaction
from django.db.models import Q
from django.utils import timezone

from .models import (
    CustomerEvent,
    Gift,
    Manager,
    Notification,
)

REMINDER_OFFSETS = (7, 3, 1, 0)


def create_notification_if_missing(
    *,
    representative=None,
    manager=None,
    product_manager=None,
    notification_type,
    source_key,
    title,
    message,
    event_date=None,
):
    notification, created = Notification.objects.get_or_create(
        representative=representative,
        manager=manager,
        product_manager=product_manager,
        source_key=source_key,
        defaults={
            "notification_type": notification_type,
            "title": title,
            "message": message,
            "event_date": event_date,
            "is_read": False,
        },
    )

    if created:
        notification_id = notification.pk

        def send_after_commit():
            from .push_notifications import send_notification_push

            send_notification_push(notification_id)

        transaction.on_commit(send_after_commit)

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
    if recurrence_frequency == Gift.RECURRENCE_EVERY_FOUR_MONTHS:
        return add_months(original_date, 4)
    if recurrence_frequency == Gift.RECURRENCE_EVERY_SIX_MONTHS:
        return add_months(original_date, 6)
    if recurrence_frequency == Gift.RECURRENCE_YEARLY:
        return add_months(original_date, 12)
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


def _source_key(prefix, object_id, notification_type, target_date, offset):
    base = f"{prefix}:{object_id}:{notification_type}:{target_date.isoformat()}"
    return base if offset == 0 else f"{base}:before{offset}"


def _routine_manager(representative):
    manager = representative.manager
    if manager and manager.role != Manager.ROLE_GENERAL_MANAGER:
        return manager
    return None


def _create_for_recipients(
    *, representative, manager, include_manager, notification_type,
    source_key, title, message, event_date,
):
    created_count = 0
    _, created = create_notification_if_missing(
        representative=representative,
        notification_type=notification_type,
        title=title,
        message=message,
        event_date=event_date,
        source_key=source_key,
    )
    created_count += int(created)
    if manager and include_manager:
        _, created = create_notification_if_missing(
            manager=manager,
            notification_type=notification_type,
            title=title,
            message=message,
            event_date=event_date,
            source_key=source_key,
        )
        created_count += int(created)
    return created_count


def _gift_timing(offset, overdue):
    if overdue:
        return "is overdue"
    if offset == 0:
        return "is due today"
    if offset == 1:
        return "is due tomorrow"
    return f"is due in {offset} days"


def _event_timing(offset):
    if offset == 0:
        return "is today"
    if offset == 1:
        return "is tomorrow"
    return f"is in {offset} days"


def generate_due_notifications(today=None, gift_id=None):
    today = today or timezone.localdate()
    created_count = 0

    due_gifts = Gift.objects.filter(
        delivered=False,
        cancelled=False,
        gift_date__lte=today + timedelta(days=max(REMINDER_OFFSETS)),
    ).select_related(
        "doctor",
        "pharmacy",
        "representative",
        "representative__user",
        "representative__manager",
        "representative__manager__user",
    )
    if gift_id is not None:
        due_gifts = due_gifts.filter(pk=gift_id)

    for gift in due_gifts:
        representative = gift.representative

        if not representative:
            continue

        manager = _routine_manager(representative)

        if gift.doctor:
            customer_name = gift.doctor.name

        elif gift.pharmacy:
            customer_name = gift.pharmacy.name

        else:
            continue

        days_until = (gift.gift_date - today).days
        if days_until < 0:
            offset, overdue = 0, True
        elif days_until in REMINDER_OFFSETS:
            offset, overdue = days_until, False
        else:
            continue

        if gift.is_periodic:
            notification_type = Notification.TYPE_RECURRING_GIFT
            title = "Recurring gift reminder"
        else:
            notification_type = Notification.TYPE_GIFT
            title = "Gift reminder"

        message = (
            f"{gift.gift_type} for {customer_name} "
            f"{_gift_timing(offset, overdue)}."
        )

        event_date = gift.gift_date
        source_key = _source_key(
            "gift", gift.id, notification_type, event_date, offset
        )
        created_count += _create_for_recipients(
            representative=representative,
            manager=manager,
            include_manager=True,
            notification_type=notification_type,
            title=title,
            message=message,
            event_date=event_date,
            source_key=source_key,
        )

    if gift_id is not None:
        return created_count

    events = CustomerEvent.objects.select_related(
        "doctor",
        "pharmacy",
        "representative",
        "representative__user",
        "representative__manager",
        "representative__manager__user",
    )

    for event in events:
        matched = None
        for offset in REMINDER_OFFSETS:
            occurrence = today + timedelta(days=offset)
            if event.repeats_annually:
                occurs = (
                    event.event_date.month == occurrence.month
                    and event.event_date.day == occurrence.day
                )
            else:
                occurs = event.event_date == occurrence
            if occurs:
                matched = (offset, occurrence)
                break
        if matched is None:
            continue
        offset, occurrence = matched

        representative = event.representative

        if not representative:
            continue

        manager = _routine_manager(representative)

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
            notification_type = Notification.TYPE_PRIVATE_EVENT
            title = "Private event reminder"

        message = f"{event.title} for {customer_name} {_event_timing(offset)}."
        source_key = _source_key(
            "event", event.id, notification_type, occurrence, offset
        )
        created_count += _create_for_recipients(
            representative=representative,
            manager=manager,
            include_manager=event.notify_manager,
            notification_type=notification_type,
            title=title,
            message=message,
            event_date=occurrence,
            source_key=source_key,
        )

    return created_count

from django.db.models import Q

from .permissions import get_user_role


def report_owner_representative_q(representative_id):
    """Match a report to its effective representative.

    A submitted report keeps its explicit representative even if the customer
    is later reassigned.  Older reports without an explicit representative
    fall back to the customer's current representative.
    """
    return Q(representative_id=representative_id) | (
        Q(representative__isnull=True)
        & (
            Q(doctor__representative_id=representative_id)
            | Q(pharmacy__representative_id=representative_id)
        )
    )


def report_owner_governorate_q(governorate):
    if governorate == "Unspecified":
        return (
            Q(
                representative__isnull=False,
                representative__governorate__isnull=True,
            )
            | Q(
                representative__isnull=False,
                representative__governorate="",
            )
            | Q(
                representative__isnull=True,
                doctor__representative__governorate__isnull=True,
            )
            | Q(
                representative__isnull=True,
                doctor__representative__governorate="",
            )
            | Q(
                representative__isnull=True,
                pharmacy__representative__governorate__isnull=True,
            )
            | Q(
                representative__isnull=True,
                pharmacy__representative__governorate="",
            )
        )
    return (
        Q(representative__governorate=governorate)
        | Q(
            representative__isnull=True,
            doctor__representative__governorate=governorate,
        )
        | Q(
            representative__isnull=True,
            pharmacy__representative__governorate=governorate,
        )
    )


def report_manager_scope_q(user):
    """Apply manager/report-monitor ownership without moving history."""
    role = get_user_role(user)
    if role in {"general_manager", "report_monitor"}:
        return Q()
    if role == "representative":
        return report_owner_representative_q(user.representative_profile.id)
    if role != "manager" or not hasattr(user, "manager_profile"):
        return Q(pk__in=[])

    manager = user.manager_profile
    governorates = manager.governorate_scopes.values_list("governorate", flat=True)
    explicit_representative = (
        Q(representative__manager=manager)
        | Q(representative__governorate__in=governorates)
    )
    fallback_customer = (
        Q(doctor__representative__manager=manager)
        | Q(doctor__representative__governorate__in=governorates)
        | Q(pharmacy__representative__manager=manager)
        | Q(pharmacy__representative__governorate__in=governorates)
    )
    return (
        Q(representative__isnull=False) & explicit_representative
    ) | (
        Q(representative__isnull=True) & fallback_customer
    )


def scope_report_queryset(queryset, user):
    role = get_user_role(user)
    if role == "general_manager":
        return queryset
    if role == "report_monitor":
        return queryset.filter(is_draft=False)
    return queryset.filter(report_manager_scope_q(user)).distinct()


def apply_report_request_filters(
    queryset,
    request,
    user,
    *,
    default_submitted=False,
    exclude_governorate=False,
    exclude_representative=False,
):
    """Apply the same filters to the list and its metadata counters."""
    doctor_id = request.query_params.get("doctor_id")
    pharmacy_id = request.query_params.get("pharmacy_id")
    if doctor_id:
        queryset = queryset.filter(doctor_id=doctor_id)
    if pharmacy_id:
        queryset = queryset.filter(pharmacy_id=pharmacy_id)

    if not exclude_representative:
        representative_id = request.query_params.get("representative")
        if representative_id:
            queryset = queryset.filter(report_owner_representative_q(representative_id))

    customer_type = request.query_params.get("customer_type")
    if customer_type == "doctor":
        queryset = queryset.filter(doctor__isnull=False)
    elif customer_type == "pharmacy":
        queryset = queryset.filter(pharmacy__isnull=False)

    report_view = request.query_params.get("view")
    if default_submitted or report_view in {"recent", "all", "bookmarked"}:
        queryset = queryset.filter(is_draft=False)
    if report_view == "recent":
        from datetime import timedelta
        from django.utils import timezone

        queryset = queryset.filter(
            visit_date__gte=timezone.localdate() - timedelta(days=6),
            visit_date__lte=timezone.localdate(),
        )
    elif report_view == "bookmarked":
        queryset = queryset.filter(
            user_states__user=user,
            user_states__is_bookmarked=True,
        )

    if not exclude_governorate:
        governorate = request.query_params.get("governorate")
        if governorate:
            queryset = queryset.filter(report_owner_governorate_q(governorate))

    search = request.query_params.get("search", "").strip()
    if search:
        queryset = queryset.filter(
            Q(report__icontains=search)
            | Q(doctor__name__icontains=search)
            | Q(pharmacy__name__icontains=search)
            | Q(visit_date__icontains=search)
            | Q(representative__user__username__icontains=search)
            | Q(representative__user__first_name__icontains=search)
            | Q(representative__user__last_name__icontains=search)
        )

    return queryset.distinct()

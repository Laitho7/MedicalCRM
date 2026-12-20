from django.db.models import Exists, OuterRef, Q

from .models import RATING_CHOICES, RATING_UNRATED, VisitReportUserState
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


def report_customer_classification_q(classification):
    """Match the current linked customer's classification.

    Blank/null ratings are legacy representations of an unclassified linked
    customer, so they belong to ``UNRATED``.  The linked-customer guard is
    intentional: a missing customer is not an ``UNRATED`` customer.
    """
    if classification == RATING_UNRATED:
        doctor_unrated = Q(doctor__isnull=False) & (
            Q(doctor__rating=RATING_UNRATED)
            | Q(doctor__rating__isnull=True)
            | Q(doctor__rating="")
        )
        pharmacy_unrated = Q(pharmacy__isnull=False) & (
            Q(pharmacy__rating=RATING_UNRATED)
            | Q(pharmacy__rating__isnull=True)
            | Q(pharmacy__rating="")
        )
        return doctor_unrated | pharmacy_unrated
    return Q(doctor__isnull=False, doctor__rating=classification) | Q(
        pharmacy__isnull=False,
        pharmacy__rating=classification,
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

    classification = request.query_params.get("classification")
    if classification is None:
        # Keep the API tolerant of the existing serialized field name while
        # the Reports UI uses the clearer filter name.
        classification = request.query_params.get("customer_rating")
    if classification:
        canonical_classifications = {value for value, _ in RATING_CHOICES}
        if classification not in canonical_classifications:
            return queryset.none()
        queryset = queryset.filter(report_customer_classification_q(classification))

    read_status = request.query_params.get("read_status")
    if read_status is None:
        is_read = request.query_params.get("is_read")
        if is_read in {"true", "false"}:
            read_status = "read" if is_read == "true" else "unread"
    if read_status in {"read", "unread"}:
        viewer_state = VisitReportUserState.objects.filter(
            report_id=OuterRef("pk"),
            user=user,
            is_read=True,
        )
        queryset = queryset.annotate(_viewer_has_read=Exists(viewer_state))
        queryset = queryset.filter(
            _viewer_has_read=read_status == "read"
        )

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
        from types import SimpleNamespace
        from .smart_search import SmartSearchFilter
        # Lists, counters and bulk actions must use the same search predicate.
        queryset = SmartSearchFilter().filter_queryset(
            request, queryset, SimpleNamespace(search_fields=[
                'report', 'doctor__name', 'pharmacy__name', 'visit_date',
                'representative__user__username', 'representative__user__first_name',
                'representative__user__last_name',
            ], ordering=['id']),
        )

    return queryset.distinct()

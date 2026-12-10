from calendar import monthrange
from datetime import date, timedelta
from collections import Counter
from uuid import uuid4
import hashlib
import json

from django.db import connection, transaction
from django.core.exceptions import EmptyResultSet
from django.core.paginator import Paginator
from django.db.models import (
    Case,
    CharField,
    Count,
    DateField,
    F,
    IntegerField,
    OuterRef,
    Q,
    Subquery,
    Value,
    When,
)
from django.utils import timezone

from .models import (
    OPERATIONAL_STATUS_ACTIVE,
    OPERATIONAL_STATUS_CHOICES,
    RATING_CHOICES,
    RATING_UNRATED,
    Doctor,
    Pharmacy,
    Representative,
    VisitReport,
)
from .permissions import (
    get_user_role,
    scope_manager_queryset,
    scope_manager_representatives,
)
from .report_scope import (
    report_customer_classification_q,
    report_owner_governorate_q,
    report_owner_representative_q,
    scope_report_queryset,
)


class SummaryParameterError(ValueError):
    pass


def _parse_date(value, field_name):
    try:
        return date.fromisoformat(value)
    except (TypeError, ValueError) as exc:
        raise SummaryParameterError(f"{field_name} must be an ISO date.") from exc


def resolve_summary_range(params):
    """Return an inclusive range using the business-local calendar date."""
    today = timezone.localdate()
    range_type = params.get("range")
    if not range_type and (params.get("year") or params.get("month")):
        range_type = "month"
    range_type = range_type or "month"

    if range_type == "today":
        start_date = end_date = today
    elif range_type == "week":
        start_date = today - timedelta(days=today.weekday())
        end_date = today
    elif range_type == "month":
        try:
            year = int(params.get("year", today.year))
            month = int(params.get("month", today.month))
        except (TypeError, ValueError) as exc:
            raise SummaryParameterError("Year and month must be valid numbers.") from exc
        if month < 1 or month > 12:
            raise SummaryParameterError("Month must be between 1 and 12.")
        start_date = date(year, month, 1)
        last_day = date(year, month, monthrange(year, month)[1])
        end_date = min(last_day, today) if year == today.year and month == today.month else last_day
    elif range_type == "custom":
        start_date = _parse_date(params.get("start_date"), "start_date")
        end_date = _parse_date(params.get("end_date"), "end_date")
    else:
        raise SummaryParameterError("range must be today, week, month, or custom.")

    if start_date > end_date:
        raise SummaryParameterError("start_date must be on or before end_date.")
    reference_date = _parse_date(params.get("reference_date"), "reference_date") if params.get("reference_date") else end_date
    return {
        "range": range_type,
        "start_date": start_date,
        "end_date": end_date,
        "reference_date": reference_date,
        "year": start_date.year,
        "month": start_date.month,
    }


def _canonical_classification(params):
    value = params.get("classification")
    if value in (None, "", "All"):
        return None
    valid = {item[0] for item in RATING_CHOICES}
    if value not in valid:
        raise SummaryParameterError("classification is not a supported customer classification.")
    return value


def _operational_statuses(params):
    requested = params.get("operational_status")
    valid = [item[0] for item in OPERATIONAL_STATUS_CHOICES]
    if requested in (None, "", "active"):
        return [OPERATIONAL_STATUS_ACTIVE]
    if requested == "all":
        return valid
    statuses = [item.strip() for item in requested.split(",") if item.strip()]
    if not statuses or any(item not in valid for item in statuses):
        raise SummaryParameterError("operational_status is not supported.")
    return list(dict.fromkeys(statuses))


def _customer_classification_q(classification, prefix=""):
    field = f"{prefix}rating"
    if classification == RATING_UNRATED:
        return Q(**{f"{field}__isnull": True}) | Q(**{field: ""}) | Q(**{field: RATING_UNRATED})
    return Q(**{field: classification})


def _apply_activity_filters(queryset, params, classification):
    representative_id = params.get("representative")
    if representative_id:
        queryset = queryset.filter(report_owner_representative_q(representative_id))
    customer_type = params.get("customer_type")
    if customer_type == "doctor":
        queryset = queryset.filter(doctor__isnull=False)
    elif customer_type == "pharmacy":
        queryset = queryset.filter(pharmacy__isnull=False)
    elif customer_type not in (None, "", "All"):
        raise SummaryParameterError("customer_type must be doctor or pharmacy.")
    if classification:
        queryset = queryset.filter(report_customer_classification_q(classification))
    governorate = params.get("governorate")
    if governorate:
        queryset = queryset.filter(report_owner_governorate_q(governorate))
    return queryset.distinct()


def activity_queryset(user, params, start_date, end_date, *, drafts=False, through=None):
    # The legacy monthly summary exposed draft counts to report monitors even
    # though the submitted-report list itself hides drafts. Preserve that
    # useful summary metric while keeping submitted activity ownership scoped.
    if drafts and get_user_role(user) == "report_monitor":
        queryset = VisitReport.objects.all()
    else:
        queryset = scope_report_queryset(VisitReport.objects.all(), user)
    queryset = queryset.filter(is_draft=drafts, visit_date__range=(start_date, through or end_date))
    return _apply_activity_filters(queryset, params, _canonical_classification(params))


def permitted_representatives(user):
    queryset = Representative.objects.select_related("user", "manager", "manager__user")
    role = get_user_role(user)
    if role == "manager":
        queryset = scope_manager_representatives(queryset, user)
    elif role == "representative":
        queryset = queryset.filter(user=user)
    elif role not in {"general_manager", "report_monitor"}:
        return queryset.none()
    return queryset.order_by("user__first_name", "user__last_name", "user__username")


def permitted_customers(user):
    role = get_user_role(user)
    if role in {"general_manager", "report_monitor"}:
        return Doctor.objects.all(), Pharmacy.objects.all()
    if role == "manager":
        return scope_manager_queryset(Doctor.objects.all(), user), scope_manager_queryset(Pharmacy.objects.all(), user)
    if role == "representative":
        return (
            Doctor.objects.filter(representative__user=user),
            Pharmacy.objects.filter(representative__user=user),
        )
    return Doctor.objects.none(), Pharmacy.objects.none()


def _apply_customer_filters(queryset, params, classification, statuses):
    representative_id = params.get("representative")
    if representative_id:
        queryset = queryset.filter(representative_id=representative_id)
    customer_type = params.get("customer_type")
    if customer_type not in (None, "", "All", "doctor", "pharmacy"):
        raise SummaryParameterError("customer_type must be doctor or pharmacy.")
    if params.get("governorate"):
        governorate = params["governorate"]
        if governorate == "Unspecified":
            queryset = queryset.filter(
                Q(representative__governorate__isnull=True)
                | Q(representative__governorate="")
            )
        else:
            queryset = queryset.filter(representative__governorate=governorate)
    queryset = queryset.filter(operational_status__in=statuses)
    if classification:
        queryset = queryset.filter(_customer_classification_q(classification))
    return queryset.distinct()


def _report_date_subquery(customer_type, *, start_date=None, end_date=None, reference_date=None):
    """Find report history for a currently permitted customer.

    Activity metrics remain scoped by the historical report owner.  Coverage
    is a current-customer roster view, so its history lookup deliberately does
    not discard an older report merely because the customer was reassigned.
    """
    history = VisitReport.objects.filter(is_draft=False)
    if reference_date is not None:
        history = history.filter(visit_date__lte=reference_date)
    if start_date is not None and end_date is not None:
        history = history.filter(visit_date__range=(start_date, end_date))
    field = "doctor_id" if customer_type == "doctor" else "pharmacy_id"
    return Subquery(
        history.filter(**{field: OuterRef("pk")})
        .order_by("-visit_date", "-created_at", "-id")
        .values("visit_date")[:1],
        output_field=DateField(),
    )


def _annotated_customers(
    user,
    params,
    classification,
    statuses,
    start_date,
    end_date,
    reference_date,
):
    doctors, pharmacies = permitted_customers(user)
    doctors = _apply_customer_filters(doctors, params, classification, statuses)
    pharmacies = _apply_customer_filters(pharmacies, params, classification, statuses)
    customer_type = params.get("customer_type")
    if customer_type == "doctor":
        pharmacies = pharmacies.none()
    elif customer_type == "pharmacy":
        doctors = doctors.none()
    doctor_last = _report_date_subquery("doctor", reference_date=reference_date)
    pharmacy_last = _report_date_subquery("pharmacy", reference_date=reference_date)
    doctor_period = _report_date_subquery(
        "doctor", start_date=start_date, end_date=end_date
    )
    pharmacy_period = _report_date_subquery(
        "pharmacy", start_date=start_date, end_date=end_date
    )
    rating_case = lambda: Case(
        When(Q(rating=RATING_UNRATED) | Q(rating__isnull=True) | Q(rating=""), then=Value(RATING_UNRATED)),
        default=F("rating"),
        output_field=CharField(),
    )
    return (
        doctors.annotate(
            last_report_date=doctor_last,
            period_report_date=doctor_period,
            customer_classification=rating_case(),
        ),
        pharmacies.annotate(
            last_report_date=pharmacy_last,
            period_report_date=pharmacy_period,
            customer_classification=rating_case(),
        ),
    )


def _coverage_query(queryset, customer_type, coverage_view, threshold):
    if coverage_view in {"visited", "reported_in_period"}:
        queryset = queryset.filter(period_report_date__isnull=False)
    elif coverage_view in {"never_visited", "no_recorded_reports"}:
        queryset = queryset.filter(last_report_date__isnull=True)
    elif coverage_view in {"not_visited", "no_recorded_for_days"}:
        queryset = queryset.filter(
            Q(last_report_date__isnull=True) | Q(last_report_date__lte=threshold)
        )
    elif coverage_view == "not_recorded_in_period":
        queryset = queryset.filter(period_report_date__isnull=True)
    elif coverage_view != "all":
        raise SummaryParameterError("coverage_view is not supported.")
    return queryset.annotate(customer_type=Value(customer_type, output_field=CharField())).values(
        "customer_id",
        "name",
        "customer_type",
        "customer_classification",
        "representative_id",
        "area__name",
        "operational_status",
        "last_report_date",
        "period_report_date",
    )


def _coverage_rows(
    user,
    params,
    classification,
    statuses,
    start_date,
    end_date,
    reference_date,
):
    doctors, pharmacies = _annotated_customers(
        user,
        params,
        classification,
        statuses,
        start_date,
        end_date,
        reference_date,
    )
    # The two querysets have identical projected columns before the union.  The
    # union keeps pagination in SQL and prevents join multiplication.
    doctors = doctors.annotate(customer_id=F("id"))
    pharmacies = pharmacies.annotate(customer_id=F("id"))
    threshold = reference_date - timedelta(days=int(params.get("not_visited_days", 30)))
    coverage_view = params.get("coverage_view", "no_recorded_for_days")
    return (
        _coverage_query(doctors, "doctor", coverage_view, threshold)
        .union(_coverage_query(pharmacies, "pharmacy", coverage_view, threshold), all=True)
        .order_by("customer_type", "name", "customer_id")
    )


def _coverage_counts(
    user,
    params,
    classification,
    statuses,
    start_date,
    end_date,
    reference_date,
):
    doctors, pharmacies = _annotated_customers(
        user,
        params,
        classification,
        statuses,
        start_date,
        end_date,
        reference_date,
    )
    threshold = reference_date - timedelta(days=int(params.get("not_visited_days", 30)))
    def counts(queryset):
        result = queryset.aggregate(
            eligible=Count("pk", distinct=True),
            reported_in_period=Count("pk", distinct=True, filter=Q(period_report_date__isnull=False)),
            no_recorded_reports=Count("pk", distinct=True, filter=Q(last_report_date__isnull=True)),
            no_recorded_for_days=Count("pk", distinct=True, filter=Q(last_report_date__isnull=True) | Q(last_report_date__lte=threshold)),
        )
        result["not_recorded_in_period"] = result["eligible"] - result["reported_in_period"]
        return result
    doctor_counts = counts(doctors)
    pharmacy_counts = counts(pharmacies)
    return {
        key: doctor_counts[key] + pharmacy_counts[key]
        for key in (
            "eligible",
            "reported_in_period",
            "no_recorded_reports",
            "not_recorded_in_period",
            "no_recorded_for_days",
        )
    } | {
        "doctors": doctor_counts,
        "pharmacies": pharmacy_counts,
    }


def _effective_owner_expression():
    return Case(
        When(representative_id__isnull=False, then=F("representative_id")),
        When(doctor__isnull=False, then=F("doctor__representative_id")),
        default=F("pharmacy__representative_id"),
        output_field=IntegerField(),
    )


def _effective_representative_counts(queryset):
    effective_owner = _effective_owner_expression()
    return {
        row["effective_owner"]: row["count"]
        for row in queryset.annotate(effective_owner=effective_owner)
        .values("effective_owner")
        .annotate(count=Count("id"))
    }


def _deduplicated_visit_queryset(queryset):
    """Return one row per customer/owner/date submitted visit.

    A report without exactly one linked customer or without an effective owner
    is retained in raw report counts but cannot be assigned to a visit key.
    ``visit_date`` is required by the current schema; the null check remains
    defensive for legacy data.
    """
    exactly_one_customer = (
        (Q(doctor__isnull=False) & Q(pharmacy__isnull=True))
        | (Q(doctor__isnull=True) & Q(pharmacy__isnull=False))
    )
    return (
        queryset.filter(exactly_one_customer, visit_date__isnull=False)
        .annotate(
            effective_owner=_effective_owner_expression(),
            customer_type=Case(
                When(doctor__isnull=False, then=Value("doctor")),
                default=Value("pharmacy"),
                output_field=CharField(),
            ),
            customer_id=Case(
                When(doctor__isnull=False, then=F("doctor_id")),
                default=F("pharmacy_id"),
                output_field=IntegerField(),
            ),
        )
        .filter(effective_owner__isnull=False)
        .values("customer_type", "customer_id", "effective_owner", "visit_date")
        .distinct()
    )


def _breakdowns(queryset, start_date, end_date):
    raw = {
        row["visit_date"]: row["count"]
        for row in queryset.values("visit_date").annotate(count=Count("id"))
    }
    daily = []
    current = start_date
    while current <= end_date:
        daily.append({"date": current.isoformat(), "count": raw.get(current, 0)})
        current += timedelta(days=1)

    first_week = start_date - timedelta(days=start_date.weekday())
    weekly = []
    week_start = first_week
    while week_start <= end_date:
        week_end = week_start + timedelta(days=6)
        count = sum(value for key, value in raw.items() if week_start <= key <= week_end)
        weekly.append({
            "week_start": max(week_start, start_date).isoformat(),
            "week_end": min(week_end, end_date).isoformat(),
            "count": count,
        })
        week_start += timedelta(days=7)
    return daily, weekly


def build_summary(user, params):
    # All totals and the optional detail page share one MVCC snapshot. A new
    # page request deliberately refreshes totals too; no cross-request cache.
    with transaction.atomic():
        if connection.vendor == "postgresql" and not connection.savepoint_ids:
            with connection.cursor() as cursor:
                cursor.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
        response = _build_summary(user, params)
        response["snapshot_id"] = str(uuid4())
        response["generated_at"] = timezone.now().isoformat()
        response["filter_signature"] = hashlib.sha256(
            json.dumps({
                "user_id": getattr(user, "pk", None),
                "filters": dict(sorted(params.items())),
                "start_date": str(response.get("start_date")),
                "end_date": str(response.get("end_date")),
                "reference_date": str(response.get("reference_date")),
            }, sort_keys=True).encode()
        ).hexdigest()
        if str(params.get("compact", "0")) == "1":
            # Legacy callers retain the original response; the new UI needs
            # only one copy of metrics and period arrays.
            response = {key: response[key] for key in (
                "metrics", "coverage", "results", "filter_options",
                "snapshot_id", "generated_at", "filter_signature",
            )}
        return response


def _visit_rollup(queryset):
    """Aggregate the exact DISTINCT visit key in SQL, not loaded detail rows."""
    try:
        sql, parameters = queryset.order_by().query.sql_with_params()
    except EmptyResultSet:
        return []
    with connection.cursor() as cursor:
        cursor.execute(
            'SELECT customer_type, customer_id, effective_owner, visit_date '
            f'FROM ({sql}) visits',
            parameters,
        )
        # One bounded-period distinct projection; never serialize report bodies.
        return cursor.fetchall()


def _build_summary(user, params):
    period = resolve_summary_range(params)
    classification = _canonical_classification(params)
    statuses = _operational_statuses(params)
    try:
        not_visited_days = int(params.get("not_visited_days", 30))
    except (TypeError, ValueError) as exc:
        raise SummaryParameterError("not_visited_days must be a number.") from exc
    if not 0 <= not_visited_days <= 3650:
        raise SummaryParameterError("not_visited_days must be between 0 and 3650.")
    params = params.copy()
    params["not_visited_days"] = not_visited_days

    completed = activity_queryset(user, params, period["start_date"], period["end_date"], drafts=False)
    drafts = activity_queryset(user, params, period["start_date"], period["end_date"], drafts=True)
    submitted_visits = _deduplicated_visit_queryset(completed)
    daily_reports, weekly_reports = _breakdowns(
        completed, period["start_date"], period["end_date"]
    )
    visit_rows = _visit_rollup(submitted_visits)
    by_date = Counter(row[3] for row in visit_rows)
    daily_visits = [{**row, "count": by_date[date.fromisoformat(row["date"]) ]} for row in daily_reports]
    weekly_visits = [{**row, "count": sum(count for day, count in by_date.items()
        if row["week_start"] <= day.isoformat() <= row["week_end"])} for row in weekly_reports]
    reps = permitted_representatives(user)
    completed_by_rep = _effective_representative_counts(completed)
    completed_visits_by_rep = Counter(row[2] for row in visit_rows)
    drafts_by_rep = _effective_representative_counts(drafts)
    results = []
    for representative in reps:
        representative_name = representative.user.get_full_name() or representative.user.username
        manager_name = None
        if representative.manager:
            manager_name = representative.manager.user.get_full_name() or representative.manager.user.username
        results.append({
            "representative_id": representative.id,
            "representative_name": representative_name,
            "representative_username": representative.user.username,
            "governorate": representative.governorate,
            "manager_id": representative.manager_id,
            "manager_name": manager_name,
            "completed_reports_count": completed_by_rep.get(representative.id, 0),
            "completed_visits_count": completed_visits_by_rep.get(representative.id, 0),
            "draft_reports_count": drafts_by_rep.get(representative.id, 0),
        })

    coverage_counts = _coverage_counts(
        user,
        params,
        classification,
        statuses,
        period["start_date"],
        period["end_date"],
        period["reference_date"],
    )
    coverage_queryset = _coverage_rows(
        user,
        params,
        classification,
        statuses,
        period["start_date"],
        period["end_date"],
        period["reference_date"],
    )
    page_size = min(max(int(params.get("coverage_page_size", 25)), 1), 100)
    page_number = max(int(params.get("coverage_page", 1)), 1)
    include_details = str(params.get("include_coverage_details", "1")) != "0"
    page = Paginator(coverage_queryset, page_size).get_page(page_number) if include_details else None
    rep_names = {
        representative.id: representative.user.get_full_name() or representative.user.username
        for representative in reps
    }
    coverage_results = []
    for row in page.object_list if page is not None else []:
        last_report = row["last_report_date"]
        period_report = row["period_report_date"]
        coverage_results.append({
            "customer_id": row["customer_id"],
            "customer_name": row["name"],
            "customer_type": row["customer_type"],
            "classification": row["customer_classification"],
            "representative_id": row["representative_id"],
            "representative_name": rep_names.get(row["representative_id"]),
            "area": row["area__name"],
            "operational_status": row["operational_status"],
            "last_qualifying_report_date": last_report.isoformat() if last_report else None,
            "days_since_last_report": (period["reference_date"] - last_report).days if last_report else None,
            "has_report_in_selected_period": period_report is not None,
            "no_recorded_reports": last_report is None,
        })

    report_total = sum(row["count"] for row in daily_reports)
    visit_types = Counter(row[0] for row in visit_rows)
    distinct_doctors = len({row[1] for row in visit_rows if row[0] == "doctor"})
    distinct_pharmacies = len({row[1] for row in visit_rows if row[0] == "pharmacy"})
    response = {
        **period,
        "week_boundary": "Monday through Sunday; the current week ends on the selected reference date.",
        "report_date_field": "visit_date",
        "total_reports": report_total,
        "submitted_report_count": report_total,
        "completed_reports": report_total,
        "draft_reports": drafts.count(),
        "submitted_visit_count": len(visit_rows),
        "doctor_visit_count": visit_types["doctor"],
        "pharmacy_visit_count": visit_types["pharmacy"],
        "doctor_submitted_report_count": completed.filter(doctor__isnull=False).count(),
        "pharmacy_submitted_report_count": completed.filter(pharmacy__isnull=False).count(),
        "doctor_visits": visit_types["doctor"],
        "pharmacy_visits": visit_types["pharmacy"],
        "distinct_doctors_with_submitted_reports": distinct_doctors,
        "distinct_pharmacies_with_submitted_reports": distinct_pharmacies,
        "distinct_doctors_with_submitted_visits": distinct_doctors,
        "distinct_pharmacies_with_submitted_visits": distinct_pharmacies,
        "distinct_doctors_visited": distinct_doctors,
        "distinct_pharmacies_visited": distinct_pharmacies,
        "daily_report_counts": daily_reports,
        "weekly_report_counts": weekly_reports,
        "daily_visit_counts": daily_visits,
        "weekly_visit_counts": weekly_visits,
        "visit_definition": "A submitted VisitReport with exactly one linked doctor or pharmacy is one visit after deduplication by customer type, customer ID, effective report-owner representative ID, and visit_date. Multiple reports for the same customer by the same representative on the same visit date count as one visit.",
        "visit_limitation": "Visit counts are workflow-defined from submitted VisitReport records, not independently verified physical visits. Gifts and other separate models are not counted. Reports without exactly one linked customer or without a resolvable effective representative remain in raw in-range report totals but are excluded from deduplicated visit totals; records without visit_date cannot enter date-based aggregates. No owner or date is fabricated.",
        "results": results,
        "coverage": {
            **coverage_counts,
            "reference_date": period["reference_date"].isoformat(),
            "included_operational_statuses": statuses,
            "coverage_view": params.get("coverage_view", "no_recorded_for_days"),
            "not_visited_days": not_visited_days,
            "details_loaded": include_details,
            "count": page.paginator.count if page is not None else None,
            "page": page.number if page is not None else 1,
            "page_size": page_size,
            "num_pages": page.paginator.num_pages if page is not None else 1,
            "results": coverage_results,
        },
    }
    response["metrics"] = {
        key: response[key]
        for key in (
            "start_date",
            "end_date",
            "reference_date",
            "total_reports",
            "submitted_report_count",
            "completed_reports",
            "draft_reports",
            "submitted_visit_count",
            "doctor_visit_count",
            "pharmacy_visit_count",
            "doctor_submitted_report_count",
            "pharmacy_submitted_report_count",
            "distinct_doctors_with_submitted_reports",
            "distinct_pharmacies_with_submitted_reports",
            "distinct_doctors_with_submitted_visits",
            "distinct_pharmacies_with_submitted_visits",
            "doctor_visits",
            "pharmacy_visits",
            "distinct_doctors_visited",
            "distinct_pharmacies_visited",
            "daily_report_counts",
            "weekly_report_counts",
            "daily_visit_counts",
            "weekly_visit_counts",
        )
    }
    response["filter_options"] = {
        "governorates": sorted(
            {
                value or "Unspecified"
                for value in (rep.governorate for rep in reps)
            }
        ),
        "classifications": [value for value, _ in RATING_CHOICES],
        "operational_statuses": [value for value, _ in OPERATIONAL_STATUS_CHOICES],
    }
    return response

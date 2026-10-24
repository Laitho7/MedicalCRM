"""Allowlisted, production-safe duplicate resolution plan.

This module deliberately contains no import or matching logic.  The plan is
the four human-confirmed decisions only; every write path re-checks it.
"""

from __future__ import annotations

from dataclasses import dataclass
import json

from .models import CustomerEvent, Doctor, DoctorProfileRelationship, Gift, Notification, Pharmacy, ProductQuestion, VisitReport


def _xlsx_cell_value(value):
    """Convert structured report values to values Excel can store in one cell."""
    if isinstance(value, (dict, list, tuple, set)):
        return json.dumps(value, ensure_ascii=False, separators=(",", ":"), sort_keys=True, default=str)
    return value


def write_xlsx(path, sheets: dict[str, list[dict]]) -> None:
    """Write a local review workbook; this never opens or writes the CRM DB."""
    from openpyxl import Workbook

    workbook = Workbook()
    workbook.remove(workbook.active)
    for title, rows in sheets.items():
        sheet = workbook.create_sheet(title[:31])
        columns = sorted({key for row in rows for key in row})
        sheet.append(columns)
        for row in rows:
            sheet.append([_xlsx_cell_value(row.get(column)) for column in columns])
        sheet.freeze_panes = "A2"
        sheet.auto_filter.ref = sheet.dimensions
    workbook.save(path)


@dataclass(frozen=True)
class Decision:
    record_type: str
    canonical_id: int
    duplicate_ids: tuple[int, ...]
    rating: str | None = None


DECISIONS = (
    Decision("pharmacy", 155, (2501, 2502)),
    Decision("pharmacy", 301, (2498,)),
    Decision("doctor", 187, (455,)),
    Decision("pharmacy", 872, (909,), rating="A"),
)


def _notification_count(prefixes: list[str]) -> int:
    if not prefixes:
        return 0
    return Notification.objects.filter(
        source_key__isnull=False,
    ).filter(
        source_key__startswith=prefixes[0]
    ).count() if len(prefixes) == 1 else sum(
        Notification.objects.filter(source_key__startswith=prefix).count()
        for prefix in prefixes
    )


def linked_counts(record_type: str, record_id: int) -> dict[str, int]:
    """Return all known customer-linked operational/history counts."""
    if record_type == "pharmacy":
        report_ids = list(VisitReport.objects.filter(pharmacy_id=record_id).values_list("id", flat=True))
        gift_ids = list(Gift.objects.filter(pharmacy_id=record_id).values_list("id", flat=True))
        event_ids = list(CustomerEvent.objects.filter(pharmacy_id=record_id).values_list("id", flat=True))
        counts = {
            "visit_reports": len(report_ids),
            "gifts": len(gift_ids),
            "events": len(event_ids),
            "product_questions": ProductQuestion.objects.filter(report_id__in=report_ids).count(),
            "nearby_doctors": Doctor.objects.filter(nearest_pharmacy_id=record_id).count(),
            "related_doctors": Doctor.objects.filter(related_pharmacies__id=record_id).count(),
        }
    elif record_type == "doctor":
        report_ids = list(VisitReport.objects.filter(doctor_id=record_id).values_list("id", flat=True))
        gift_ids = list(Gift.objects.filter(doctor_id=record_id).values_list("id", flat=True))
        event_ids = list(CustomerEvent.objects.filter(doctor_id=record_id).values_list("id", flat=True))
        doctor = Doctor.objects.filter(pk=record_id).only("doctor_profile_id").first()
        profile_id = doctor.doctor_profile_id if doctor else None
        counts = {
            "visit_reports": len(report_ids),
            "gifts": len(gift_ids),
            "events": len(event_ids),
            "product_questions": ProductQuestion.objects.filter(report_id__in=report_ids).count(),
            "nearby_doctors": 0,
            "related_doctors": Doctor.objects.filter(related_pharmacies__id=-1).count(),
            "profile_relationships": DoctorProfileRelationship.objects.filter(profile_id=profile_id).count() + DoctorProfileRelationship.objects.filter(related_profile_id=profile_id).count() if profile_id else 0,
            "profile_locations": Doctor.objects.filter(doctor_profile_id=profile_id).exclude(pk=record_id).count() if profile_id else 0,
        }
    else:
        raise ValueError(f"Unsupported record type: {record_type}")
    counts["notifications"] = _notification_count(
        [*(f"gift:{value}:" for value in gift_ids), *(f"event:{value}:" for value in event_ids), *(f"product-question:{value}" for value in ProductQuestion.objects.filter(report_id__in=report_ids).values_list("id", flat=True))]
    )
    counts["linked_total"] = sum(counts.values())
    return counts


def customer(record_type: str, record_id: int):
    model = Pharmacy if record_type == "pharmacy" else Doctor
    return model.objects.select_related("area").get(pk=record_id)


def plan_rows() -> list[dict]:
    rows = []
    for decision in DECISIONS:
        for role, record_id in [("canonical", decision.canonical_id), *[("duplicate", value) for value in decision.duplicate_ids]]:
            model = Pharmacy if decision.record_type == "pharmacy" else Doctor
            try:
                obj = customer(decision.record_type, record_id)
            except model.DoesNotExist:  # pragma: no cover
                rows.append({"record_type": decision.record_type, "id": record_id, "role": role, "exists": False})
                continue
            counts = linked_counts(decision.record_type, record_id)
            rows.append({
                "record_type": decision.record_type, "id": record_id, "role": role, "exists": True,
                "name": obj.name, "rating": obj.rating, "area": obj.area.name if obj.area else None,
                "counts": counts,
                "safe_to_delete": role == "duplicate" and counts["linked_total"] == 0,
                "retention_reason": "canonical record" if role == "canonical" else ("no linked data" if counts["linked_total"] == 0 else "linked data exists; retain"),
            })
    return rows

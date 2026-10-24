"""Allowlisted duplicate merge plan and guarded transaction implementation."""

from __future__ import annotations

import json
import os
import hashlib
import re
import unicodedata
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path

from django.core.management.base import CommandError
from django.db import connection, transaction

from .duplicate_resolution import write_xlsx
from .models import (
    CustomerEvent,
    Doctor,
    DoctorProfileRelationship,
    Gift,
    Notification,
    Pharmacy,
    ProductQuestion,
    VisitReport,
    VisitReportUserState,
)


MERGE_CONFIRMATION = "APPLY_APPROVED_DUPLICATE_MERGES"


@dataclass(frozen=True)
class Merge:
    record_type: str
    canonical_id: int
    duplicate_id: int
    action: str
    target_rating: str | None = None


MERGES = (
    Merge("pharmacy", 155, 2501, "direct_delete"),
    Merge("pharmacy", 155, 2502, "direct_delete"),
    Merge("pharmacy", 301, 2498, "direct_delete"),
    Merge("doctor", 187, 455, "merge_then_delete"),
    Merge("pharmacy", 872, 909, "merge_then_delete", target_rating="A"),
)

DOCTOR_187_EXPECTED_AREA_ALIASES = (
    "abu rummaneh",
    "أبو رمانة",
    "ابو رمانة",
    "أبو رمانه",
    "ابو رمانه",
)
DOCTOR_187_EXPECTED_ADDRESS_TOKEN = "renew"


def normalize_business_value(value: object) -> str:
    """Normalize harmless Unicode/case/whitespace variants only."""
    text = "" if value is None else str(value)
    text = unicodedata.normalize("NFKC", text).casefold()
    text = "".join(char for char in unicodedata.normalize("NFD", text) if not unicodedata.combining(char))
    text = text.translate(str.maketrans({"أ": "ا", "إ": "ا", "آ": "ا", "ٱ": "ا"}))
    text = re.sub(r"[\u200c\u200d\ufeff]", "", text)
    return " ".join(text.split())


def doctor_187_invariant_diagnostic(doctor: Doctor) -> dict:
    area_name = doctor.area.name if doctor.area else None
    actual = {
        "rating": doctor.rating,
        "area_id": doctor.area_id,
        "area_name": normalize_business_value(area_name),
        "address": normalize_business_value(doctor.address),
    }
    expected_area_names = sorted({normalize_business_value(value) for value in DOCTOR_187_EXPECTED_AREA_ALIASES})
    checks = {
        "rating_is_B": actual["rating"] == "B",
        "area_is_Abu_Rummaneh": actual["area_name"] in expected_area_names,
        "address_contains_Renew": DOCTOR_187_EXPECTED_ADDRESS_TOKEN in actual["address"],
    }
    return {
        "actual": actual,
        "expected": {"rating": "B", "area_name_aliases": expected_area_names, "address_contains": DOCTOR_187_EXPECTED_ADDRESS_TOKEN},
        "checks": checks,
        "passed": all(checks.values()),
    }


def _verify_backup(archive: Path, manifest_path: Path, max_age_minutes: int = 60) -> dict[str, object]:
    archive = archive.resolve()
    manifest_path = manifest_path.resolve()
    if not archive.is_file() or archive.stat().st_size <= 0:
        raise CommandError("The required fresh backup archive is missing or empty.")
    if not manifest_path.is_file() or manifest_path.name != f"{archive.name}.json":
        raise CommandError("The matching .dump.json backup manifest is missing.")
    age_seconds = datetime.now(timezone.utc).timestamp() - archive.stat().st_mtime
    if age_seconds < 0 or age_seconds > max_age_minutes * 60:
        raise CommandError("The backup archive is not fresh enough.")
    try:
        # The existing Windows local-backup workflow writes UTF-8 JSON with a
        # BOM. utf-8-sig accepts that file and remains valid for BOM-free JSON.
        manifest = json.loads(manifest_path.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError) as exc:
        raise CommandError("The backup manifest is not valid JSON.") from exc
    try:
        manifest_size = int(manifest.get("size_bytes", 0)) if isinstance(manifest, dict) else 0
    except (TypeError, ValueError):
        manifest_size = 0
    if not isinstance(manifest, dict) or manifest.get("filename") != archive.name or manifest_size != archive.stat().st_size:
        raise CommandError("The backup manifest does not match the archive filename or size.")
    expected = str(manifest.get("sha256", "")).strip()
    if not re.fullmatch(r"[0-9a-fA-F]{64}", expected):
        raise CommandError("The backup manifest SHA-256 is invalid.")
    digest = hashlib.sha256()
    with archive.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest().casefold() != expected.casefold():
        raise CommandError("The backup checksum does not match the archive.")
    return {"filename": archive.name, "sha256": digest.hexdigest(), "size_bytes": archive.stat().st_size}


def _model(record_type: str):
    return Pharmacy if record_type == "pharmacy" else Doctor


def _ids(queryset) -> list[int]:
    return list(queryset.order_by("pk").values_list("pk", flat=True))


def _notification_ids(gift_ids: list[int], event_ids: list[int], question_ids: list[int]) -> list[int]:
    prefixes = [*(f"gift:{value}:" for value in gift_ids), *(f"event:{value}:" for value in event_ids), *(f"product-question:{value}" for value in question_ids)]
    if not prefixes:
        return []
    return _ids(Notification.objects.filter(source_key__isnull=False).filter(
        source_key__startswith=prefixes[0]
    )) if len(prefixes) == 1 else sorted({
        value for prefix in prefixes for value in _ids(Notification.objects.filter(source_key__startswith=prefix))
    })


def inspect_linked_data(record_type: str, record_id: int) -> dict[str, list[int]]:
    """Return IDs of every known object/link attached to a source customer."""
    if record_type == "doctor":
        report_ids = _ids(VisitReport.objects.filter(doctor_id=record_id))
        gift_ids = _ids(Gift.objects.filter(doctor_id=record_id))
        event_ids = _ids(CustomerEvent.objects.filter(doctor_id=record_id))
        question_ids = _ids(ProductQuestion.objects.filter(report_id__in=report_ids))
        report_state_ids = _ids(VisitReportUserState.objects.filter(report_id__in=report_ids))
        doctor = Doctor.objects.filter(pk=record_id).only("doctor_profile_id").first()
        profile_id = doctor.doctor_profile_id if doctor else None
        return {
            "visit_reports": report_ids,
            "gifts": gift_ids,
            "events": event_ids,
            "product_questions": question_ids,
            "report_user_states": report_state_ids,
            "notifications": _notification_ids(gift_ids, event_ids, question_ids),
            "related_pharmacies": list(Doctor.objects.get(pk=record_id).related_pharmacies.values_list("pk", flat=True)) if doctor else [],
            "nearby_doctors": [],
            "incoming_nearest_pharmacy": [],
            "profile_relationships": sorted(set(_ids(DoctorProfileRelationship.objects.filter(profile_id=profile_id)) + _ids(DoctorProfileRelationship.objects.filter(related_profile_id=profile_id)))) if profile_id else [],
            "profile_locations": _ids(Doctor.objects.filter(doctor_profile_id=profile_id).exclude(pk=record_id)) if profile_id else [],
        }
    if record_type == "pharmacy":
        report_ids = _ids(VisitReport.objects.filter(pharmacy_id=record_id))
        gift_ids = _ids(Gift.objects.filter(pharmacy_id=record_id))
        event_ids = _ids(CustomerEvent.objects.filter(pharmacy_id=record_id))
        question_ids = _ids(ProductQuestion.objects.filter(report_id__in=report_ids))
        report_state_ids = _ids(VisitReportUserState.objects.filter(report_id__in=report_ids))
        return {
            "visit_reports": report_ids,
            "gifts": gift_ids,
            "events": event_ids,
            "product_questions": question_ids,
            "report_user_states": report_state_ids,
            "notifications": _notification_ids(gift_ids, event_ids, question_ids),
            "related_pharmacies": [],
            "nearby_doctors": _ids(Doctor.objects.filter(nearest_pharmacy_id=record_id)),
            "incoming_nearest_pharmacy": [],
            "related_doctors": _ids(Doctor.objects.filter(related_pharmacies__id=record_id)),
            "profile_relationships": [],
            "profile_locations": [],
        }
    raise ValueError(f"Unsupported record type: {record_type}")


def source_links(record_type: str, record_id: int) -> dict[str, list[int]]:
    """Backward-compatible name for the shared linked-data inspection."""
    return inspect_linked_data(record_type, record_id)


def direct_delete_blockers(record_type: str, record_id: int) -> list[dict[str, object]]:
    """Return only non-empty relations that block a direct deletion."""
    links = inspect_linked_data(record_type, record_id)
    return [
        {"relation": relation, "count": len(ids), "ids": ids}
        for relation, ids in links.items()
        if ids
    ]


def build_post_attempt_verification() -> dict:
    """Read-only state inspection after an uncertain apply attempt."""
    duplicate_ids = {
        "2501": Pharmacy.objects.filter(pk=2501).exists(),
        "2502": Pharmacy.objects.filter(pk=2502).exists(),
        "2498": Pharmacy.objects.filter(pk=2498).exists(),
        "455": Doctor.objects.filter(pk=455).exists(),
        "909": Pharmacy.objects.filter(pk=909).exists(),
    }
    canonical_ids = {
        "155": Pharmacy.objects.filter(pk=155).exists(),
        "301": Pharmacy.objects.filter(pk=301).exists(),
        "187": Doctor.objects.filter(pk=187).exists(),
        "872": Pharmacy.objects.filter(pk=872).exists(),
    }
    report_603 = VisitReport.objects.filter(pk=603).values("doctor_id", "pharmacy_id").first()
    report_1371 = VisitReport.objects.filter(pk=1371).values("doctor_id", "pharmacy_id").first()
    doctor_187 = Doctor.objects.filter(pk=187).select_related("area").values(
        "rating", "area_id", "area__name", "address"
    ).first()
    doctor_232_pharmacy_872_count = Doctor.related_pharmacies.through.objects.filter(
        doctor_id=232, pharmacy_id=872
    ).count()
    pharmacy_872 = Pharmacy.objects.filter(pk=872).values("rating").first()
    return {
        "verification_type": "duplicate_merge_post_attempt_read_only_verification",
        "production_writes": False,
        "duplicate_existence": duplicate_ids,
        "canonical_existence": canonical_ids,
        "reports": {
            "603": {
                "exists": report_603 is not None,
                "doctor_id": report_603["doctor_id"] if report_603 else None,
                "pharmacy_id": report_603["pharmacy_id"] if report_603 else None,
            },
            "1371": {
                "exists": report_1371 is not None,
                "doctor_id": report_1371["doctor_id"] if report_1371 else None,
                "pharmacy_id": report_1371["pharmacy_id"] if report_1371 else None,
            },
        },
        "doctor_187": {
            "exists": doctor_187 is not None,
            "rating": doctor_187["rating"] if doctor_187 else None,
            "area_id": doctor_187["area_id"] if doctor_187 else None,
            "area_name": doctor_187["area__name"] if doctor_187 else None,
            "address": doctor_187["address"] if doctor_187 else None,
        },
        "pharmacy_872": {
            "exists": pharmacy_872 is not None,
            "rating": pharmacy_872["rating"] if pharmacy_872 else None,
        },
        "doctor_232_pharmacy_872": {
            "exists": doctor_232_pharmacy_872_count == 1,
            "link_count": doctor_232_pharmacy_872_count,
        },
    }


def _total_links(links: dict[str, list[int]]) -> int:
    return sum(len(values) for values in links.values())


def apply_attempt_status(transaction_committed: bool, reporting_failed: bool = False) -> str:
    if transaction_committed and reporting_failed:
        return "committed_reporting_failed"
    return "rolled_back_or_not_started"


def build_merge_plan() -> dict:
    rows = []
    for merge in MERGES:
        model = _model(merge.record_type)
        canonical = model.objects.filter(pk=merge.canonical_id).first()
        duplicate = model.objects.filter(pk=merge.duplicate_id).first()
        source = source_links(merge.record_type, merge.duplicate_id) if duplicate else {key: [] for key in ("visit_reports", "gifts", "events", "product_questions", "report_user_states", "notifications", "related_pharmacies", "nearby_doctors", "related_doctors", "profile_relationships", "profile_locations")}
        target = source_links(merge.record_type, merge.canonical_id) if canonical else {key: [] for key in source}
        profile_conflict = False
        if merge.record_type == "doctor" and canonical and duplicate:
            profile_conflict = bool(canonical.doctor_profile_id and duplicate.doctor_profile_id and canonical.doctor_profile_id != duplicate.doctor_profile_id)
        rows.append({
            "record_type": merge.record_type,
            "canonical_id": merge.canonical_id,
            "duplicate_id": merge.duplicate_id,
            "action": merge.action,
            "canonical_exists": canonical is not None,
            "duplicate_exists": duplicate is not None,
            "canonical_name": canonical.name if canonical else None,
            "duplicate_name": duplicate.name if duplicate else None,
            "canonical_rating": canonical.rating if canonical else None,
            "target_rating": merge.target_rating,
            "canonical_area": canonical.area.name if canonical and canonical.area else None,
            "canonical_address": canonical.address if canonical and hasattr(canonical, "address") else None,
            "doctor_187_invariant": doctor_187_invariant_diagnostic(canonical) if merge.record_type == "doctor" and merge.canonical_id == 187 and canonical else None,
            "profile_conflict": profile_conflict,
            "source_links": source,
            "relation_coverage": [
                {"relation": relation, "count": len(ids), "ids": ids, "included_in_deletion_guard": True}
                for relation, ids in source.items()
            ],
            "canonical_links_before": target,
            "source_link_total": _total_links(source),
            "planned_transfers": {key: values for key, values in source.items() if values and key not in {"notifications", "report_user_states", "product_questions", "profile_relationships"}},
            "preserved_in_place": {key: values for key, values in source.items() if values and key in {"notifications", "report_user_states", "product_questions", "profile_relationships"}},
            "safe_direct_delete": merge.action == "direct_delete" and _total_links(source) == 0,
        })
    return {
        "merge_type": "duplicate_customer_merge_read_only_plan",
        "generated_at_utc": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
        "production_writes": False,
        "target_count": len(MERGES),
        "rows": rows,
        "invariants": {
            "expected_duplicate_ids": [merge.duplicate_id for merge in MERGES],
            "expected_canonical_ids": sorted({merge.canonical_id for merge in MERGES}),
            "no_new_customers": True,
            "reports_are_transferred_without_mutating_content": True,
            "product_questions_and_report_user_states_are_unchanged": True,
        },
    }


def build_read_only_merge_plan() -> dict:
    """Convert unexpected ORM/schema failures into a useful read-only error."""
    try:
        return build_merge_plan()
    except CommandError:
        raise
    except Exception as exc:
        detail = " ".join(str(exc).split())
        raise CommandError(
            "Read-only duplicate-merge linked-data inspection failed: "
            f"{type(exc).__name__}: {detail}"
        ) from None


def write_merge_xlsx(path: Path, plan: dict) -> None:
    rows = []
    for row in plan["rows"]:
        flat = {key: value for key, value in row.items() if key not in {"source_links", "canonical_links_before", "planned_transfers", "preserved_in_place"}}
        for group, values in (("source", row["source_links"]), ("canonical_before", row["canonical_links_before"])):
            for key, ids in values.items():
                flat[f"{group}_{key}_count"] = len(ids)
                flat[f"{group}_{key}_ids"] = ",".join(str(value) for value in ids)
        rows.append(flat)
    write_xlsx(path, {"Merge plan": rows})


def _load_report(path: Path, expected_key: str) -> dict:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise CommandError(f"Invalid merge report: {exc}") from exc
    if value.get("merge_type") != expected_key:
        raise CommandError("The supplied report is not the approved duplicate-merge report.")
    return value


def _lock_customer_and_links(merge: Merge) -> None:
    model = _model(merge.record_type)
    list(model.objects.select_for_update().filter(pk__in=[merge.canonical_id, merge.duplicate_id]))
    if merge.record_type == "doctor":
        list(VisitReport.objects.select_for_update().filter(doctor_id=merge.duplicate_id))
        list(Gift.objects.select_for_update().filter(doctor_id=merge.duplicate_id))
        list(CustomerEvent.objects.select_for_update().filter(doctor_id=merge.duplicate_id))
        list(Doctor.related_pharmacies.through.objects.select_for_update().filter(doctor_id=merge.duplicate_id))
        duplicate = Doctor.objects.filter(pk=merge.duplicate_id).only("doctor_profile_id").first()
        if duplicate and duplicate.doctor_profile_id:
            list(DoctorProfileRelationship.objects.select_for_update().filter(profile_id=duplicate.doctor_profile_id))
            list(DoctorProfileRelationship.objects.select_for_update().filter(related_profile_id=duplicate.doctor_profile_id))
    else:
        list(VisitReport.objects.select_for_update().filter(pharmacy_id=merge.duplicate_id))
        list(Gift.objects.select_for_update().filter(pharmacy_id=merge.duplicate_id))
        list(CustomerEvent.objects.select_for_update().filter(pharmacy_id=merge.duplicate_id))
        list(Doctor.objects.select_for_update().filter(nearest_pharmacy_id=merge.duplicate_id))
        list(Doctor.objects.select_for_update().filter(related_pharmacies__id=merge.duplicate_id))
        list(Doctor.related_pharmacies.through.objects.select_for_update().filter(pharmacy_id=merge.duplicate_id))


def _transfer_m2m(source_doctor_id: int, target_doctor_id: int, pharmacy_ids: list[int]) -> None:
    through = Doctor.related_pharmacies.through
    for pharmacy_id in pharmacy_ids:
        through.objects.get_or_create(doctor_id=target_doctor_id, pharmacy_id=pharmacy_id)
    through.objects.filter(doctor_id=source_doctor_id).delete()


def _transfer_pharmacy_links(source_id: int, target_id: int) -> None:
    through = Doctor.related_pharmacies.through
    for doctor_id in _ids(Doctor.objects.filter(related_pharmacies__id=source_id)):
        through.objects.get_or_create(doctor_id=doctor_id, pharmacy_id=target_id)
    through.objects.filter(pharmacy_id=source_id).delete()
    Doctor.objects.filter(nearest_pharmacy_id=source_id).update(nearest_pharmacy_id=target_id)


def apply_merge(*, preflight_report: Path, dry_run_report: Path, backup_archive: Path, backup_manifest: Path, diagnostics: Path) -> dict:
    """Apply only the immutable approved five-row merge plan."""
    if connection.vendor != "postgresql":
        raise CommandError("Duplicate merge requires PostgreSQL; no write attempted.")
    if os.getenv("DUPLICATE_MERGE_CONFIRMATION") != MERGE_CONFIRMATION:
        raise CommandError("Exact merge confirmation is required; no write attempted.")
    backup = _verify_backup(backup_archive, backup_manifest)
    preflight = _load_report(preflight_report, "duplicate_customer_merge_read_only_plan")
    dry_run = _load_report(dry_run_report, "duplicate_customer_merge_read_only_plan")
    if not dry_run.get("preflight_matches_current"):
        raise CommandError("The supplied dry run is not a stable review of the preflight.")
    if preflight.get("invariants", {}).get("expected_duplicate_ids") != [merge.duplicate_id for merge in MERGES]:
        raise CommandError("Preflight does not cover exactly five approved duplicates.")
    transaction_committed = False
    try:
        with transaction.atomic():
            with connection.cursor() as cursor:
                cursor.execute("SET TRANSACTION ISOLATION LEVEL SERIALIZABLE")
            for merge in MERGES:
                _lock_customer_and_links(merge)
            current = build_merge_plan()
            if [row["source_links"] for row in current["rows"]] != [row["source_links"] for row in preflight["rows"]]:
                raise CommandError("Linked data changed since preflight; transaction rolled back.")
            report_ids_by_target: dict[int, list[int]] = {}
            report_fingerprints: dict[int, tuple] = {}
            state_fingerprints: dict[int, tuple] = {}
            question_fingerprints: dict[int, tuple] = {}
            for row in current["rows"]:
                if row["record_type"] in {"doctor", "pharmacy"} and row["duplicate_id"] in {455, 909}:
                    report_ids = row["source_links"]["visit_reports"]
                    report_ids_by_target[row["canonical_id"]] = report_ids
                    for report in VisitReport.objects.filter(pk__in=report_ids):
                        report_fingerprints[report.pk] = (report.report, report.visit_date, report.representative_id, report.is_draft, report.created_at, report.updated_at)
                    for state in VisitReportUserState.objects.filter(report_id__in=report_ids):
                        state_fingerprints[state.pk] = (state.report_id, state.user_id, state.is_read, state.is_bookmarked, state.updated_at)
                    for question in ProductQuestion.objects.filter(report_id__in=report_ids):
                        question_fingerprints[question.pk] = (question.report_id, question.asking_representative_id, question.assigned_product_manager_id, question.question_text, question.answer_text, question.status, question.created_at, question.answered_at)
            customer_counts_before = (Doctor.objects.count(), Pharmacy.objects.count())
            history_counts_before = {
                "visit_reports": VisitReport.objects.count(),
                "gifts": Gift.objects.count(),
                "events": CustomerEvent.objects.count(),
                "product_questions": ProductQuestion.objects.count(),
                "report_user_states": VisitReportUserState.objects.count(),
            }
            if 603 not in current["rows"][3]["source_links"]["visit_reports"] or 1371 not in current["rows"][4]["source_links"]["visit_reports"]:
                raise CommandError("Approved report IDs 603 and 1371 are not both present in the reviewed source links.")
            source_909_links = current["rows"][4]["source_links"]["related_doctors"]
            if 232 not in source_909_links:
                raise CommandError("Doctor 232's approved Pharmacy 909 relationship is not present in the reviewed source links.")
            for merge in MERGES:
                model = _model(merge.record_type)
                canonical = model.objects.get(pk=merge.canonical_id)
                duplicate = model.objects.get(pk=merge.duplicate_id)
                if merge.record_type == "doctor" and merge.duplicate_id == 455:
                    invariant = doctor_187_invariant_diagnostic(canonical)
                    if not invariant["passed"]:
                        raise CommandError("Doctor 187 canonical rating/location invariant failed: " + json.dumps(invariant, ensure_ascii=False, sort_keys=True))
                    if canonical.doctor_profile_id and duplicate.doctor_profile_id and canonical.doctor_profile_id != duplicate.doctor_profile_id:
                        raise CommandError("Doctor profile conflict requires manual review.")
                    VisitReport.objects.filter(doctor_id=duplicate.pk).update(doctor_id=canonical.pk)
                    Gift.objects.filter(doctor_id=duplicate.pk).update(doctor_id=canonical.pk)
                    CustomerEvent.objects.filter(doctor_id=duplicate.pk).update(doctor_id=canonical.pk)
                    if not canonical.doctor_profile_id and duplicate.doctor_profile_id:
                        canonical.doctor_profile_id = duplicate.doctor_profile_id
                        canonical.save(update_fields=["doctor_profile"])
                    duplicate.doctor_profile_id = None
                    duplicate.save(update_fields=["doctor_profile"])
                    _transfer_m2m(duplicate.pk, canonical.pk, _ids(duplicate.related_pharmacies.all()))
                elif merge.record_type == "pharmacy" and merge.duplicate_id == 909:
                    VisitReport.objects.filter(pharmacy_id=duplicate.pk).update(pharmacy_id=canonical.pk)
                    Gift.objects.filter(pharmacy_id=duplicate.pk).update(pharmacy_id=canonical.pk)
                    CustomerEvent.objects.filter(pharmacy_id=duplicate.pk).update(pharmacy_id=canonical.pk)
                    _transfer_pharmacy_links(duplicate.pk, canonical.pk)
                    if canonical.rating != "A":
                        canonical.rating = "A"
                        canonical.save(update_fields=["rating"])
                blockers = direct_delete_blockers(merge.record_type, duplicate.pk)
                if blockers:
                    blocker = blockers[0]
                    raise CommandError(
                        f"Duplicate {duplicate.pk} still has linked data; "
                        f"relation={blocker['relation']} count={blocker['count']}; rollback."
                    )
                duplicate.delete()
            if set(_model("pharmacy").objects.filter(pk__in=[2501, 2502, 2498, 909]).values_list("pk", flat=True)):
                raise CommandError("A pharmacy duplicate still exists; rollback.")
            if Doctor.objects.filter(pk=455).exists() or not Doctor.objects.filter(pk=187, rating="B").exists():
                raise CommandError("Doctor post-merge invariant failed; rollback.")
            if not Pharmacy.objects.filter(pk=872, rating="A").exists():
                raise CommandError("Pharmacy post-merge rating invariant failed; rollback.")
            expected_customer_counts = (customer_counts_before[0] - 1, customer_counts_before[1] - 4)
            if (Doctor.objects.count(), Pharmacy.objects.count()) != expected_customer_counts:
                raise CommandError("Customer count changed unexpectedly; rollback.")
            if not Doctor.objects.filter(pk=187).exists() or Pharmacy.objects.filter(pk__in=[155, 301, 872]).count() != 3:
                raise CommandError("A canonical customer is missing; rollback.")
            if any(model.objects.filter(pk=identifier).exists() for model, identifier in ((Pharmacy, 2501), (Pharmacy, 2502), (Pharmacy, 2498), (Doctor, 455), (Pharmacy, 909))):
                raise CommandError("An approved duplicate still exists; rollback.")
            for target_id, report_ids in report_ids_by_target.items():
                attached = set(VisitReport.objects.filter(**({"doctor_id": target_id} if target_id == 187 else {"pharmacy_id": target_id})).values_list("pk", flat=True))
                if not set(report_ids).issubset(attached):
                    raise CommandError("A transferred report is not attached to its canonical customer; rollback.")
            for report_id, fingerprint in report_fingerprints.items():
                report = VisitReport.objects.get(pk=report_id)
                if (report.report, report.visit_date, report.representative_id, report.is_draft, report.created_at, report.updated_at) != fingerprint:
                    raise CommandError("A report field changed during merge; rollback.")
            for state_id, fingerprint in state_fingerprints.items():
                state = VisitReportUserState.objects.get(pk=state_id)
                if (state.report_id, state.user_id, state.is_read, state.is_bookmarked, state.updated_at) != fingerprint:
                    raise CommandError("A report user state changed during merge; rollback.")
            for question_id, fingerprint in question_fingerprints.items():
                question = ProductQuestion.objects.get(pk=question_id)
                if (question.report_id, question.asking_representative_id, question.assigned_product_manager_id, question.question_text, question.answer_text, question.status, question.created_at, question.answered_at) != fingerprint:
                    raise CommandError("A ProductQuestion changed during merge; rollback.")
            if any(model.objects.filter(pk=identifier).count() != 1 for model, identifier in ((Pharmacy, 155), (Pharmacy, 301), (Doctor, 187), (Pharmacy, 872))):
                raise CommandError("A canonical record is missing or duplicated; rollback.")
            through = Doctor.related_pharmacies.through
            if through.objects.filter(doctor_id=232, pharmacy_id=909).exists() or through.objects.filter(doctor_id=232, pharmacy_id=872).count() != 1:
                raise CommandError("Doctor 232's Pharmacy 872 relationship was not safely deduplicated; rollback.")
            history_counts_after = {
                "visit_reports": VisitReport.objects.count(),
                "gifts": Gift.objects.count(),
                "events": CustomerEvent.objects.count(),
                "product_questions": ProductQuestion.objects.count(),
                "report_user_states": VisitReportUserState.objects.count(),
            }
            if history_counts_after != history_counts_before:
                raise CommandError("Report or operational-history counts changed unexpectedly; rollback.")
            verification = {
                "status": "verified_in_transaction",
                "deleted_ids": {"pharmacy": [2501, 2502, 2498, 909], "doctor": [455]},
                "canonical_ids": {"pharmacy": [155, 301, 872], "doctor": [187]},
                "reports": {
                    "603": {"from": 455, "to": 187, "attached": VisitReport.objects.filter(pk=603, doctor_id=187).exists(), "user_state_ids": _ids(VisitReportUserState.objects.filter(report_id=603))},
                    "1371": {"from": 909, "to": 872, "attached": VisitReport.objects.filter(pk=1371, pharmacy_id=872).exists(), "user_state_ids": _ids(VisitReportUserState.objects.filter(report_id=1371))},
                },
                "doctor_232_pharmacy_872_link_count": through.objects.filter(doctor_id=232, pharmacy_id=872).count(),
                "doctor_187": {"rating": Doctor.objects.get(pk=187).rating, "area": Doctor.objects.get(pk=187).area.name if Doctor.objects.get(pk=187).area else None, "address": Doctor.objects.get(pk=187).address},
                "pharmacy_872_rating": Pharmacy.objects.get(pk=872).rating,
                "customer_counts_before": {"doctors": customer_counts_before[0], "pharmacies": customer_counts_before[1]},
                "customer_counts_after": {"doctors": Doctor.objects.count(), "pharmacies": Pharmacy.objects.count()},
                "history_counts": history_counts_after,
                "no_new_customers": (Doctor.objects.count(), Pharmacy.objects.count()) == expected_customer_counts,
                "no_lost_reports_or_history": history_counts_after == history_counts_before,
            }
        transaction_committed = True
        diagnostics.parent.mkdir(parents=True, exist_ok=True)
        diagnostics.write_text(json.dumps({"status": "committed", "production_writes": True, "backup": backup, "target_count": len(MERGES), "verification": verification}, indent=2) + "\n", encoding="utf-8")
        return verification
    except Exception as exc:
        diagnostics.parent.mkdir(parents=True, exist_ok=True)
        diagnostics.write_text(json.dumps({"status": apply_attempt_status(transaction_committed, reporting_failed=transaction_committed), "error_type": type(exc).__name__, "production_writes": transaction_committed}, indent=2) + "\n", encoding="utf-8")
        raise

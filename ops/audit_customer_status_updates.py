"""Read-only audit of customer status notes in seven local Excel updates.

This tool reads the current baseline and update workbooks only. It never opens
Django, writes customer data, imports records, or creates an apply script.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import unicodedata
from copy import copy
from difflib import SequenceMatcher
from pathlib import Path

from openpyxl import Workbook, load_workbook


ROOT = Path(__file__).resolve().parents[1]
DEFAULT_BASELINE = ROOT / "reconciliation" / "customer-baseline" / "customer-baseline.xlsx"
DEFAULT_OUTPUT = ROOT / "reconciliation" / "status-audit"
UPDATE_REPRESENTATIVES = {
    "alaa alashkar": "Alaa Alashkar",
    "alaa sleman": "Alaa Soliman",
    "majd": "Majd Raslan",
    "ghaidaa": "Ghaidaa Alkhutaba",
    "lynn": "Lynn Ghanem",
    "rama": "Rama Kabbani",
    "rand": "Rand Alassaf",
}
STATUS_MAPPINGS = {
    "CLOSED": ("سكر", "سكرت", "مسكر", "مغلق", "اغلق"),
    "INACTIVE_TRAVELLED": ("سافر", "سافرت", "مسافر"),
    "AWAITING_NEW_LOCATION": ("ترك المركز",),
    "DECEASED": ("مات", "توفي", "توفى", "وفاة", "متوفى"),
}
HEADERS = [
    "customer_type",
    "id",
    "name",
    "area",
    "governorate",
    "representative_name",
    "clinic_hours",
]


def normalize(value: object) -> str:
    text = "" if value is None else str(value)
    text = unicodedata.normalize("NFKC", text).casefold()
    text = "".join(
        character
        for character in text
        if unicodedata.category(character) not in {"Mn", "Cf"}
    )
    text = text.replace("أ", "ا").replace("إ", "ا").replace("آ", "ا")
    text = re.sub(r"[^\w\u0600-\u06ff]+", " ", text, flags=re.UNICODE)
    return " ".join(text.split())


def representative_for_update(path: Path) -> str:
    stem = normalize(path.stem)
    for key, representative in UPDATE_REPRESENTATIVES.items():
        if stem.startswith(key):
            return representative
    return path.stem


def sheet_kind(title: str) -> str | None:
    normalized = normalize(title)
    if "طبيب" in normalized or "اطباء" in normalized or "doctor" in normalized:
        return "doctor"
    if "صيدلي" in normalized or "صيدليه" in normalized or "pharmac" in normalized:
        return "pharmacy"
    return None


def header_index(headers: list[object], aliases: tuple[str, ...]) -> int | None:
    normalized = [normalize(value) for value in headers]
    for index, value in enumerate(normalized):
        if any(alias in value for alias in aliases):
            return index
    return None


def note_indexes(kind: str, headers: list[object]) -> list[int]:
    indexes = [
        index
        for index, value in enumerate(headers)
        if any(token in normalize(value) for token in ("ملاحظ", "note", "status", "حاله", "حالة"))
    ]
    if indexes:
        return indexes
    # These are the established note-column positions in the supplied layout.
    return list(range(16, min(22, len(headers)))) if kind == "doctor" else list(range(9, min(15, len(headers))))


CLASSIFICATION_VALUES = {"a", "a+", "b", "c", "x"}


def row_contexts(headers: list[object], values: list[object], classification_index: int | None) -> list[dict[str, str]]:
    """Return all populated row cells, retaining their source column names."""
    contexts = []
    for index, value in enumerate(values):
        if value is None or not str(value).strip() or index == classification_index:
            continue
        text = str(value).strip()
        if normalize(text) in CLASSIFICATION_VALUES:
            continue
        header = str(headers[index]).strip() if index < len(headers) and headers[index] else f"column_{index + 1}"
        contexts.append({"column": header, "value": text})
    return contexts


def status_matches(text: str) -> list[dict[str, str]]:
    """Find explicit mapped phrases without matching them inside other Arabic words."""
    matches = []
    normalized_text = normalize(text)
    for status, variants in STATUS_MAPPINGS.items():
        for variant in sorted(variants, key=len, reverse=True):
            normalized_variant = normalize(variant)
            pattern = rf"(?<![\u0600-\u06ff\w]){re.escape(normalized_variant)}(?![\u0600-\u06ff\w])"
            if re.search(pattern, normalized_text, flags=re.IGNORECASE):
                source_pattern = re.escape(variant).replace(r"\ ", r"\s+")
                source_match = re.search(source_pattern, text, flags=re.IGNORECASE)
                matches.append({"status": status, "phrase": source_match.group(0) if source_match else variant, "canonical_phrase": variant})
                break
    return matches


def iter_update_rows(path: Path):
    workbook = load_workbook(path, read_only=True, data_only=True)
    try:
        for sheet in workbook.worksheets:
            kind = sheet_kind(sheet.title)
            if kind is None:
                continue
            rows = sheet.iter_rows(values_only=True)
            try:
                headers = list(next(rows))
            except StopIteration:
                continue
            name_index = header_index(headers, ("الاسم", "اسم الصيدلية", "name")) or 0
            area_index = header_index(headers, ("المنطقة", "area"))
            if area_index is None:
                area_index = 1
            classification_index = header_index(headers, ("التصنيف", "rating", "classification"))
            for row_number, row in enumerate(rows, start=2):
                values = list(row)
                name = values[name_index] if name_index < len(values) else None
                if not normalize(name):
                    continue
                contexts = row_contexts(headers, values, classification_index)
                original_context = {context["column"]: context["value"] for context in contexts}
                yield {
                    "source_file": path.name,
                    "source_sheet": sheet.title,
                    "source_row": row_number,
                    "customer_type": kind,
                    "representative_name": representative_for_update(path),
                    "name": str(name).strip(),
                    "area": str(values[area_index]).strip() if area_index < len(values) and values[area_index] is not None else "",
                    "classification": str(values[classification_index]).strip() if classification_index is not None and classification_index < len(values) and values[classification_index] is not None else "",
                    "original_note": " | ".join(context["value"] for context in contexts),
                    "original_row_context": json.dumps(original_context, ensure_ascii=False, sort_keys=True),
                    "row_contexts": contexts,
                }
    finally:
        workbook.close()


def baseline_rows(path: Path) -> list[dict[str, object]]:
    workbook = load_workbook(path, read_only=True, data_only=True)
    records = []
    try:
        for sheet in workbook.worksheets:
            kind = "doctor" if sheet.title == "Doctors" else "pharmacy" if sheet.title == "Pharmacies" else None
            if kind is None:
                continue
            rows = sheet.iter_rows(values_only=True)
            headers = list(next(rows))
            indexes = {normalize(header): index for index, header in enumerate(headers)}
            for row in rows:
                values = list(row)
                name = values[indexes["name"]] if indexes["name"] < len(values) else None
                if not normalize(name):
                    continue
                record = {
                    "customer_type": kind,
                    "id": values[indexes["id"]],
                    "name": str(name).strip(),
                    "area": str(values[indexes["area"]]).strip() if values[indexes["area"]] is not None else "",
                    "governorate": str(values[indexes["governorate"]]).strip() if values[indexes["governorate"]] is not None else "",
                    "representative_name": str(values[indexes["representative_name"]]).strip() if values[indexes["representative_name"]] is not None else "",
                }
                records.append(record)
    finally:
        workbook.close()
    return records


def status_candidates(note: str) -> list[str]:
    return sorted({match["status"] for match in status_matches(note)})


def match_update(source: dict[str, object], baseline: list[dict[str, object]]) -> dict[str, object]:
    source_type = source["customer_type"]
    source_rep = normalize(source["representative_name"])
    source_name = normalize(source["name"])
    source_area = normalize(source["area"])
    same_scope = [
        record
        for record in baseline
        if record["customer_type"] == source_type
        and normalize(record["representative_name"]) == source_rep
    ]
    exact = [
        record
        for record in same_scope
        if normalize(record["name"]) == source_name
        and normalize(record["area"]) == source_area
    ]
    if len(exact) == 1:
        return {"match_category": "EXACT", "match_reason": "type + representative + normalized name + area", "record": exact[0]}
    if len(exact) > 1:
        return {"match_category": "REVIEW", "match_reason": "multiple exact baseline matches", "record": None}

    same_name = [record for record in same_scope if normalize(record["name"]) == source_name]
    if len(same_name) == 1:
        return {"match_category": "REVIEW", "match_reason": "type + representative + name; area differs or is missing", "record": same_name[0]}
    if len(same_name) > 1:
        return {"match_category": "REVIEW", "match_reason": "multiple type + representative + name matches", "record": None}

    likely = [
        record
        for record in same_scope
        if source_area
        and normalize(record["area"]) == source_area
        and SequenceMatcher(None, source_name, normalize(record["name"])).ratio() >= 0.88
    ]
    if len(likely) == 1:
        return {"match_category": "REVIEW", "match_reason": "type + representative + area + similar name", "record": likely[0]}
    if len(likely) > 1:
        return {"match_category": "REVIEW", "match_reason": "multiple similar-name matches", "record": None}
    return {"match_category": "UNMATCHED", "match_reason": "no conservative baseline match", "record": None}


def audit(baseline_path: Path, update_paths: list[Path], output_dir: Path) -> dict[str, object]:
    baseline = baseline_rows(baseline_path)
    audit_rows = []
    for update_path in update_paths:
        for source in iter_update_rows(update_path):
            matches = [match for context in source["row_contexts"] for match in status_matches(context["value"])]
            candidates = sorted({match["status"] for match in matches})
            matched_phrases = sorted({match["phrase"] for match in matches})
            source_columns = sorted({context["column"] for context in source["row_contexts"] for match in status_matches(context["value"])})
            match = match_update(source, baseline)
            baseline_record = match["record"]
            proposed_status = candidates[0] if match["match_category"] == "EXACT" and len(candidates) == 1 else ""
            confidence = "HIGH" if proposed_status else "REVIEW"
            audit_rows.append({
                **source,
                "baseline_id": baseline_record["id"] if baseline_record else "",
                "baseline_name": baseline_record["name"] if baseline_record else "",
                "baseline_area": baseline_record["area"] if baseline_record else "",
                "match_category": match["match_category"],
                "match_reason": match["match_reason"],
                "confidence": confidence,
                "explicit_status_candidates": ", ".join(candidates),
                "matched_phrase": ", ".join(matched_phrases),
                "source_column": ", ".join(source_columns),
                "proposed_status": proposed_status,
                "classification_is_not_status": normalize(source["classification"]) == "x",
            })

    output_dir.mkdir(parents=True, exist_ok=True)
    json_path = output_dir / "customer-status-audit.json"
    workbook_path = output_dir / "customer-status-audit.xlsx"
    proposals_by_status = {status: sum(row["proposed_status"] == status for row in audit_rows) for status in STATUS_MAPPINGS}
    counts = {
        "source_rows": len(audit_rows),
        "exact_matches": sum(row["match_category"] == "EXACT" for row in audit_rows),
        "review_matches": sum(row["match_category"] == "REVIEW" for row in audit_rows),
        "unmatched_rows": sum(row["match_category"] == "UNMATCHED" for row in audit_rows),
        "explicit_status_proposals": sum(bool(row["proposed_status"]) for row in audit_rows),
        "proposals_by_status": proposals_by_status,
    }
    manifest = {
        "baseline": baseline_path.name,
        "update_files": [path.name for path in update_paths],
        "known_representative_mappings": UPDATE_REPRESENTATIVES,
        "status_mappings": STATUS_MAPPINGS,
        "counts": counts,
        "rows": audit_rows,
    }
    json_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    _write_review_workbook(workbook_path, audit_rows, counts)
    return {"json_path": str(json_path), "workbook_path": str(workbook_path), **counts}


def _write_review_workbook(path: Path, rows: list[dict[str, object]], counts: dict[str, int]) -> None:
    workbook = Workbook()
    summary = workbook.active
    summary.title = "Summary"
    summary.append(["Metric", "Count"])
    for key, value in counts.items():
        if isinstance(value, dict):
            for status, count in value.items():
                summary.append([f"{key}.{status}", count])
        else:
            summary.append([key, value])
    for name, predicate in (("Exact Matches", lambda row: row["match_category"] == "EXACT"), ("Review", lambda row: row["match_category"] == "REVIEW"), ("Unmatched", lambda row: row["match_category"] == "UNMATCHED"), ("Status Proposals", lambda row: bool(row["proposed_status"]))):
        sheet = workbook.create_sheet(name)
        columns = ["source_file", "source_sheet", "source_row", "customer_type", "representative_name", "name", "area", "baseline_id", "baseline_name", "baseline_area", "match_category", "match_reason", "confidence", "original_note", "original_row_context", "source_column", "matched_phrase", "explicit_status_candidates", "proposed_status", "classification_is_not_status"]
        sheet.append(columns)
        for row in rows:
            if predicate(row):
                sheet.append([row.get(column, "") for column in columns])
        sheet.freeze_panes = "A2"
        sheet.auto_filter.ref = sheet.dimensions
    for sheet in workbook.worksheets:
        for cell in sheet[1]:
            font = copy(cell.font)
            font.bold = True
            cell.font = font
        for column in sheet.columns:
            letter = column[0].column_letter
            sheet.column_dimensions[letter].width = min(max(max(len(str(cell.value or "")) for cell in column) + 2, 12), 36)
    workbook.save(path)


def main() -> int:
    parser = argparse.ArgumentParser(description="Audit explicit customer status notes without writing CRM data.")
    parser.add_argument("--baseline", type=Path, default=DEFAULT_BASELINE)
    parser.add_argument("--updates", type=Path, nargs=7, required=True, help="Exactly seven update workbooks.")
    parser.add_argument("--output-dir", type=Path, default=DEFAULT_OUTPUT)
    args = parser.parse_args()
    try:
        from ops.verify_customer_status_inputs import verify_input_directory
    except ModuleNotFoundError:
        from verify_customer_status_inputs import verify_input_directory

    input_dirs = {path.resolve().parent for path in args.updates}
    if len(input_dirs) != 1:
        parser.error("all seven update workbooks must come from one input directory")
    verified, _ = verify_input_directory(next(iter(input_dirs)))
    if not verified:
        print("Audit blocked: verify the seven local input workbooks first.", file=sys.stderr)
        return 2
    result = audit(args.baseline.resolve(), [path.resolve() for path in args.updates], args.output_dir.resolve())
    print(f"Created read-only status audit: {result['workbook_path']}")
    print(f"JSON: {result['json_path']}")
    print("Counts: " + ", ".join(f"{key}={value}" for key, value in result.items() if key.endswith("rows") or key.endswith("matches") or key.endswith("proposals")))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

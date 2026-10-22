"""Fail-closed, read-only verification for the seven customer update workbooks."""

from __future__ import annotations

import argparse
from datetime import datetime
import sys
import warnings
from pathlib import Path

from openpyxl import load_workbook

try:
    from ops.audit_customer_status_updates import (
        header_index,
        normalize,
        row_contexts,
        sheet_kind,
        status_matches,
    )
except ModuleNotFoundError:
    from audit_customer_status_updates import (
        header_index,
        normalize,
        row_contexts,
        sheet_kind,
        status_matches,
    )


EXPECTED_WORKBOOKS = (
    "Alaa alashkar 2026-8.xlsx",
    "Alaa sleman 2026-8.xlsx",
    "majd 2026-8.xlsx",
    "Ghaida'a 2026-8.xlsx",
    "lynn 2026-8.xlsx",
    "Rama 2026-8.xlsx",
    "Rand 2026-8.xlsx",
)
RAMA_EVIDENCE = (
    ("Nizar Al-Daqqar", "مات"),
    ("Majd Zaazou", "ترك المركز"),
    ("Yara Al-Zaeem", "سكرت"),
)


def _metadata(path: Path) -> dict[str, object]:
    row_count = 0
    sheet_names: list[str] = []
    with warnings.catch_warnings():
        warnings.filterwarnings("ignore", category=UserWarning)
        workbook = load_workbook(path, read_only=True, data_only=True)
    try:
        sheet_names = workbook.sheetnames
        for sheet in workbook.worksheets:
            if sheet_kind(sheet.title) is None:
                continue
            rows = sheet.iter_rows(values_only=True)
            try:
                headers = list(next(rows))
            except StopIteration:
                continue
            name_index = header_index(headers, ("الاسم", "اسم الصيدلية", "name")) or 0
            for row in rows:
                values = list(row)
                if name_index < len(values) and normalize(values[name_index]):
                    row_count += 1
    finally:
        workbook.close()
    stat = path.stat()
    return {
        "path": str(path.resolve()),
        "filename": path.name,
        "size_bytes": stat.st_size,
        "modified_time": datetime.fromtimestamp(stat.st_mtime).astimezone().isoformat(timespec="seconds"),
        "sheet_names": sheet_names,
        "meaningful_customer_rows": row_count,
    }


def _rama_evidence(path: Path) -> list[tuple[str, str, bool]]:
    found: list[tuple[str, str, bool]] = []
    with warnings.catch_warnings():
        warnings.filterwarnings("ignore", category=UserWarning)
        workbook = load_workbook(path, read_only=True, data_only=True)
    try:
        for expected_name, expected_phrase in RAMA_EVIDENCE:
            match_found = False
            for sheet in workbook.worksheets:
                if sheet_kind(sheet.title) != "doctor":
                    continue
                rows = sheet.iter_rows(values_only=True)
                try:
                    headers = list(next(rows))
                except StopIteration:
                    continue
                name_index = header_index(headers, ("الاسم", "name")) or 0
                classification_index = header_index(headers, ("التصنيف", "rating", "classification"))
                for row in rows:
                    values = list(row)
                    name = values[name_index] if name_index < len(values) else None
                    if normalize(name) != normalize(expected_name):
                        continue
                    contexts = row_contexts(headers, values, classification_index)
                    match_found = any(
                        any(match["canonical_phrase"] == expected_phrase for match in status_matches(context["value"]))
                        for context in contexts
                    )
                    if match_found:
                        break
                if match_found:
                    break
            found.append((expected_name, expected_phrase, match_found))
    finally:
        workbook.close()
    return found


def verify_input_directory(input_dir: Path, *, print_report: bool = True) -> tuple[bool, list[dict[str, object]]]:
    if print_report and hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    resolved_dir = input_dir.resolve()
    missing = [name for name in EXPECTED_WORKBOOKS if not (resolved_dir / name).is_file()]
    records: list[dict[str, object]] = []
    if missing:
        if print_report:
            print(f"INPUT_DIR={resolved_dir}")
            print("FAIL: missing workbook(s): " + ", ".join(missing))
        return False, records

    for filename in EXPECTED_WORKBOOKS:
        path = resolved_dir / filename
        record = _metadata(path)
        records.append(record)
        if print_report:
            print(f"PATH={record['path']}")
            print(f"FILENAME={record['filename']}")
            print(f"SIZE_BYTES={record['size_bytes']}")
            print(f"MODIFIED_TIME={record['modified_time']}")
            print(f"SHEETS={record['sheet_names']}")
            print(f"MEANINGFUL_CUSTOMER_ROWS={record['meaningful_customer_rows']}")

    rama = resolved_dir / "Rama 2026-8.xlsx"
    evidence = _rama_evidence(rama)
    evidence_ok = all(found for _, _, found in evidence)
    for name, phrase, found in evidence:
        if print_report:
            print(f"RAMA_EVIDENCE={name} + {phrase}: {'PASS' if found else 'FAIL'}")
    if not evidence_ok and print_report:
        print("FAIL: Rama workbook does not contain all required same-row source evidence.")
    return evidence_ok, records


def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description="Verify local customer status audit inputs without modifying them.")
    parser.add_argument("--input-dir", type=Path, required=True)
    args = parser.parse_args()
    ok, _ = verify_input_directory(args.input_dir)
    return 0 if ok else 2


if __name__ == "__main__":
    raise SystemExit(main())

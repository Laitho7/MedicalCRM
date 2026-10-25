"""Build the 30-row local-only plan using the shared guarded identity predicate."""
from __future__ import annotations

import argparse
import hashlib
import json
import sys
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlparse

import psycopg2

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_SOURCE = ROOT / "reconciliation/consolidated-add-candidate-preflight/consolidated-add-candidate-preflight.json"
DEFAULT_OUTPUT = ROOT / "reconciliation/consolidated-add-candidate-preflight/revised-local-30-preflight.json"
sys.path.insert(0, str(ROOT / "backend"))
from crm.identity_matching import possible_match


def load_live(url: str) -> list[dict]:
    parsed = urlparse(url)
    if parsed.scheme.lower() not in {"postgres", "postgresql"} or parsed.hostname != "127.0.0.1":
        raise ValueError("This builder accepts only a localhost PostgreSQL URL")
    conn = psycopg2.connect(url)
    conn.set_session(readonly=True, autocommit=False)
    try:
        with conn.cursor() as cursor:
            cursor.execute("SET TRANSACTION READ ONLY")
            records = []
            for customer_type, table in (("doctor", "crm_doctor"), ("pharmacy", "crm_pharmacy")):
                cursor.execute(
                    f"SELECT x.id, x.name, x.phone, x.address, a.name "
                    f"FROM {table} x LEFT JOIN crm_area a ON a.id=x.area_id"
                )
                records.extend({
                    "id": row[0], "customer_type": customer_type, "name": row[1],
                    "phone": row[2], "address": row[3], "area": row[4],
                } for row in cursor.fetchall())
        conn.rollback()
        return records
    finally:
        conn.close()


def build(source: Path, output: Path, url: str) -> tuple[dict, str]:
    original = json.loads(source.read_text(encoding="utf-8-sig"))
    source_rows = (original.get("eligible_new_doctors") or []) + (original.get("eligible_new_pharmacies") or [])
    if len(source_rows) != 43:
        raise ValueError(f"Expected the original 43 eligible rows, found {len(source_rows)}")
    live = load_live(url)
    eligible, excluded = [], []
    for row in source_rows:
        matches = [candidate for candidate in live
                   if candidate["customer_type"] == row["customer_type"] and possible_match(row, candidate)]
        if matches:
            excluded.append({
                **row,
                "excluded_reason": "shared_identity_guard_match; preserved for later review; not a confirmed duplicate",
                "identity_guard_candidates": matches,
            })
        else:
            eligible.append(row)
    if len(excluded) != 13 or len(eligible) != 30:
        raise ValueError(f"Shared guard produced {len(eligible)} eligible and {len(excluded)} flagged rows; expected 30/13")
    if sum(row["customer_type"] == "doctor" for row in eligible) != 25:
        raise ValueError("Expected 25 eligible Doctors")
    if sum(row["customer_type"] == "pharmacy" for row in eligible) != 5:
        raise ValueError("Expected 5 eligible Pharmacies")
    payload = {
        "artifact_type": "consolidated_add_candidate_revised_local_preflight",
        "read_only": True,
        "writes": False,
        "source_preflight": str(source.resolve()),
        "source_preflight_sha256": hashlib.sha256(source.read_bytes()).hexdigest(),
        "scope_rows": 43,
        "eligible_new_doctors": [row for row in eligible if row["customer_type"] == "doctor"],
        "eligible_new_pharmacies": [row for row in eligible if row["customer_type"] == "pharmacy"],
        "excluded_identity_guard_review": excluded,
        "excluded_identity_guard_review_definition": "Rows rejected by the exact apply identity predicate. This is a conservative later-review exclusion, not a confirmed duplicate classification.",
        "apply_confirmation": "CREATE_EXACTLY_30_FINAL_ADD_CANDIDATES_APPROVED",
        "counts": {
            "source_proposed_new": 43,
            "eligible": len(eligible),
            "eligible_doctors": 25,
            "eligible_pharmacies": 5,
            "excluded_identity_guard_review": len(excluded),
            "excluded": len(excluded),
        },
        "generated_at_utc": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
        "local_database_only": True,
    }
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return payload, hashlib.sha256(output.read_bytes()).hexdigest()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--database-url", required=True)
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    args = parser.parse_args()
    payload, digest = build(args.source, args.output, args.database_url)
    print(json.dumps({"output": str(args.output.resolve()), "sha256": digest, "counts": payload["counts"]}, ensure_ascii=False))


if __name__ == "__main__":
    main()

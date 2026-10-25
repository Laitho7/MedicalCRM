"""Prepare the local, non-production rating-resolution plan for the 64 ADD_LATER rows."""
from __future__ import annotations
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "reconciliation" / "rating-source-audit" / "rating-source-audit.json"
REPORTS = [ROOT / "reconciliation" / "auto-reconciliation" / "auto-reconciliation.json", ROOT / "reconciliation" / "deep-auto-reconciliation" / "deep-auto-reconciliation.json"]
OUT = ROOT / "reconciliation" / "rating-resolution"
APPROVED_OVERRIDES = {
    "U0004": {"customer_type": "pharmacy", "name": "سوسن", "representative": "Alaa Alashkar", "area": "يبرود", "approved_rating": "A", "reason": "use Cosmetics classification, not the general classification."}
}
APPROVED_EXISTING = {"U0226": {"existing_id": 220, "existing_rating": "A+", "reason": "Confirmed existing-record match; do not create, modify, or duplicate."}}

def main() -> None:
    audit = json.loads(SRC.read_text(encoding="utf-8"))
    source_rows = {}
    for report in REPORTS:
        for source in json.loads(report.read_text(encoding="utf-8")).get("rows", []):
            source_rows[source["review_row_id"]] = source
    rows = []
    for r in audit["rows"]:
        safe = [x["safe_rating"] for x in r.get("rating_like_columns", []) if x.get("safe_rating")]
        raw = [x for x in r.get("rating_like_columns", []) if x.get("raw_value")]
        status = r["overall_rating_source_status"]
        source = source_rows[r["review_row_id"]]
        override = APPROVED_OVERRIDES.get(r["review_row_id"])
        existing = APPROVED_EXISTING.get(r["review_row_id"])
        if existing:
            group, proposed, reason = "RECLASSIFIED_EXISTING_MATCH", "", existing["reason"]
        elif override:
            group, proposed, reason = "EXPLICIT_SOURCE_RESOLVED", override["approved_rating"], override["reason"]
        elif status == "CONFLICTING_EXPLICIT_RATINGS":
            group, proposed, reason = "STILL_UNRESOLVED_CONFLICTING", "", "Conflicting explicit rating-like fields; deliberately excluded without inference."
        elif status == "EXPLICIT_SAFE_RATING":
            group, proposed, reason = "EXPLICIT_SOURCE_RESOLVED", safe[0], "All explicit rating-like values agree."
        elif status == "UNRELATED_CLASSIFICATION" and any(x.get("normalized_value", "").replace(" ", "").upper() == "B+" for x in raw):
            group, proposed, reason = "B_PLUS_MAPPED_TO_B", "B", "Business rule maps explicit source B+ to B; no other rating is inferred."
        elif status == "X_OR_UNKNOWN":
            group, proposed, reason = "UNRATED", "UNRATED", "Explicit X/unknown source value maps to UNRATED (غير مقيّم)."
        elif status == "NO_RATING_LIKE_SOURCE_VALUE":
            group, proposed, reason = "UNRATED", "UNRATED", "Approved explicit UNRATED decision; no rating inferred."
        else:
            group, proposed, reason = "STILL_UNRESOLVED_CONFLICTING", "", "No source rating found; pending the separate unexecuted read-only identity/rating resolver."
        rows.append({
            "review_row_id": r["review_row_id"], "source_file": r["source_file"], "source_sheet": r["source_sheet"],
            "source_row": r["source_row"], "customer_type": r["customer_type"], "source_name": r["source_name"],
            "group": group, "proposed_rating": proposed, "source_status": status, "evidence": raw, "reason": reason,
            "source_representative": source.get("representative_name", ""), "source_area": source.get("source_area", ""),
            "source_phone": source.get("source_phone", ""), "source_address": source.get("source_address", ""),
            "source_specialty": source.get("source_specialty", ""), "source_notes": source.get("source_notes", ""),
            "source_full_row_context": source.get("full_source_row_context", ""),
            "existing_candidates": source.get("candidates", []),
            "production_resolution": "NOT_RUN_READ_ONLY_ONLY",
            "approved_override": override or {},
            "approved_existing_match": existing or {},
        })
    counts = {}
    for r in rows: counts[r["group"]] = counts.get(r["group"], 0) + 1
    payload = {"artifact_type":"add_later_rating_resolution_plan", "read_only":True, "production_access":False, "writes":False,
               "source":str(SRC.resolve()), "input_rows":len(rows), "counts":counts, "rows":rows,
               "groups":["EXPLICIT_SOURCE_RESOLVED","B_PLUS_MAPPED_TO_B","UNRATED","RECLASSIFIED_EXISTING_MATCH","STILL_UNRESOLVED_CONFLICTING"],
               "notes":["No production read was executed.", "The 43 no-rating rows remain pending identity-safe read-only resolution.", "No existing rating is changed."]}
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "rating-resolution.json").write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    conflict = next(r for r in rows if r["review_row_id"] == "U0004")
    lines = ["تقرير تعارض التصنيف", "", "هذه الحالة مستبعدة ولم يتم استنتاج حل لها.", f"المعرف: {conflict['review_row_id']}", f"الملف: {conflict['source_file']}", f"الورقة: {conflict['source_sheet']}", f"الصف: {conflict['source_row']}", f"النوع: {conflict['customer_type']}", f"الاسم: {conflict['source_name']}", "الأدلة الخام:"]
    for x in conflict["evidence"]: lines.append(f"- العمود: {x.get('header')} | القيمة: {x.get('raw_value')} | التصنيف: {x.get('classification')}")
    lines.append("القرار: لا يوجد تصنيف مقترح؛ يلزم قرار لاحق.")
    lines.append("المرشحون السابقون:")
    for c in conflict.get("existing_candidates", []):
        lines.append(f"- ID {c.get('existing_id')} | الاسم {c.get('name')} | المندوب {c.get('representative_name')} | المنطقة {c.get('area')} | الدليل {c.get('evidence')}")
    (OUT / "conflicting-rating-summary-ar.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(json.dumps({"counts": counts, "json": str((OUT / 'rating-resolution.json').resolve())}, ensure_ascii=False))

if __name__ == "__main__": main()

"""Prepared resolver; never run without explicit production-read authorization.
It uses a PostgreSQL READ ONLY transaction and only returns matching customer fields.
"""
from __future__ import annotations
import argparse, getpass, json, os, re, unicodedata
from pathlib import Path

def norm(value):
    value = unicodedata.normalize("NFKC", str(value or "")).casefold()
    value = value.translate(str.maketrans({"أ":"ا", "إ":"ا", "آ":"ا", "ى":"ي", "ة":"ه"}))
    value = re.sub(r"[ًٌٍَُِّْـ]", "", value)
    value = re.sub(r"[^\w\u0600-\u06ff]+", " ", value)
    return " ".join(value.split())

def score(source, candidate):
    name = norm(source.get("source_name")); other = norm(candidate.get("name"))
    name_exact = bool(name and name == other)
    name_tokens = set(name.split()) & set(other.split())
    phone = norm(source.get("source_phone")); live_phone = norm(candidate.get("phone"))
    phone_match = bool(phone and live_phone and (phone[-9:] == live_phone[-9:] or phone[-7:] == live_phone[-7:]))
    address_tokens = set(norm(source.get("source_address")).split()) & set(norm(candidate.get("address")).split())
    area_match = bool(norm(source.get("source_area")) and norm(source.get("source_area")) == norm(candidate.get("area")))
    value = (0.70 if name_exact else min(0.55, 0.20 * len(name_tokens))) + (0.25 if phone_match else 0) + (0.10 if len(address_tokens) >= 2 else 0) + (0.05 if area_match else 0)
    return value, {"name_exact": name_exact, "name_token_overlap": sorted(name_tokens), "phone_match_last_7_9": phone_match, "address_token_overlap": sorted(address_tokens), "area_exact": area_match}

def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--plan", default="reconciliation/rating-resolution/rating-resolution.json")
    ap.add_argument("--output", default="reconciliation/rating-resolution/production-rating-resolution.json")
    args = ap.parse_args()
    url = os.environ.get("DATABASE_URL") or getpass.getpass("DATABASE_URL (hidden): ")
    if not url.lower().startswith(("postgres://", "postgresql://")):
        raise SystemExit("Refusing non-PostgreSQL DATABASE_URL")
    import psycopg2
    plan = json.loads(Path(args.plan).read_text(encoding="utf-8"))
    conn = psycopg2.connect(url)
    try:
        conn.set_session(readonly=True, autocommit=False)
        with conn.cursor() as cur:
            cur.execute("SET TRANSACTION READ ONLY")
            queries = {
                "doctor": """SELECT d.id, d.name, d.rating, d.phone, d.address, d.specialty, a.name, COALESCE(u.first_name || ' ' || u.last_name, u.username) FROM crm_doctor d LEFT JOIN crm_area a ON a.id=d.area_id LEFT JOIN crm_representative r ON r.id=d.representative_id LEFT JOIN auth_user u ON u.id=r.user_id""",
                "pharmacy": """SELECT p.id, p.name, p.rating, p.phone, p.address, NULL, a.name, COALESCE(u.first_name || ' ' || u.last_name, u.username) FROM crm_pharmacy p LEFT JOIN crm_area a ON a.id=p.area_id LEFT JOIN crm_representative r ON r.id=p.representative_id LEFT JOIN auth_user u ON u.id=r.user_id""",
            }
            live = []
            for kind, query in queries.items():
                cur.execute(query)
                for row in cur.fetchall():
                    live.append({"customer_type":kind,"id":row[0],"name":row[1],"rating":row[2],"phone":row[3],"address":row[4],"specialty":row[5],"area":row[6],"representative":row[7]})
            rows = []
            for source in plan["rows"]:
                if source["source_status"] != "NO_RATING_LIKE_SOURCE_VALUE": continue
                candidates = []
                for candidate in live:
                    if candidate["customer_type"] != source["customer_type"]: continue
                    value, evidence = score(source, candidate)
                    if value >= 0.70: candidates.append({"existing_id":candidate["id"],"rating":candidate["rating"],"score":round(value,3),"evidence":evidence,"live_fields":candidate})
                candidates.sort(key=lambda x:x["score"], reverse=True)
                unique = candidates and (len(candidates) == 1 or candidates[0]["score"] > candidates[1]["score"] + 0.12)
                classification = "RECLASSIFIED_EXISTING_MATCH" if unique else "STILL_UNRESOLVED_CONFLICTING"
                rows.append({"review_row_id":source["review_row_id"],"classification":classification,"selected_existing_id":candidates[0]["existing_id"] if unique else None,"proposed_rating":candidates[0]["rating"] if unique else None,"candidates":candidates[:5],"evidence":"Unique strong live identity match" if unique else "No unique strong live identity match"})
            output = {"artifact_type":"add_later_read_only_rating_resolution","read_only":True,"writes":False,"rows":rows,"count":len(rows)}
            Path(args.output).write_text(json.dumps(output,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
            print(json.dumps({"output":str(Path(args.output).resolve()),"rows":len(rows),"read_only":True},ensure_ascii=False))
    finally:
        conn.rollback(); conn.close()

if __name__ == "__main__": main()

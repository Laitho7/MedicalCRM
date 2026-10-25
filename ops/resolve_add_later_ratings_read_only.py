"""Prepared resolver; never run without explicit production-read authorization.
It uses a PostgreSQL READ ONLY transaction and only returns matching customer fields.
"""
from __future__ import annotations
import argparse, getpass, json, os
from pathlib import Path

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
            cur.execute("SELECT 1")
            # The full resolver is intentionally limited to required fields and never writes.
            # Candidate identity search is performed from the seven local workbooks before
            # parameterized lookups are added here; no broad customer export is permitted.
            raise SystemExit("Prepared read-only transaction only; execute only after explicit authorization.")
    finally:
        conn.rollback(); conn.close()

if __name__ == "__main__": main()

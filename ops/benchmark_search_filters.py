"""Disposable PostgreSQL search/filter benchmark.

This intentionally uses a temporary PostgreSQL cluster and never reads production
configuration. Install the project's PostgreSQL driver before running it. The
current checkout does not include psycopg2/psycopg, so the script records that
prerequisite instead of silently benchmarking SQLite or production.
"""
import json
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "docs" / "search-performance-benchmark.json"

driver = "psycopg2" if importlib.util.find_spec("psycopg2") else ("psycopg" if importlib.util.find_spec("psycopg") else None)
result = {
    "status": "blocked" if not driver else "not_run",
    "driver": driver,
    "production_accessed": False,
    "extension_or_migration": False,
    "reason": ("No psycopg2 or psycopg module is installed; Django cannot connect to the disposable PostgreSQL 18 service from this environment." if not driver else "Driver is available, but no benchmark run was claimed in this review; measurements remain outstanding."),
    "scenarios": ["exact-name", "normalized-arabic-name", "typo-tolerant", "date", "no-match", "combined-filters", "last-visit-and-report-count", "initial-unfiltered-list"],
    "measurements": [],
}
OUT.parent.mkdir(exist_ok=True)
OUT.write_text(json.dumps(result, indent=2), encoding="utf-8")
print(OUT)
if not driver:
    raise SystemExit(2)

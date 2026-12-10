"""Synthetic-only disposable PostgreSQL benchmark. Never reads project .env."""
import json
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
PG = Path(r"C:\Program Files\PostgreSQL\18\bin")
BASELINE_REF = "c5b10e03f61ad354a401e3c46306bdad0dbd1449"


def worker(label, port):
    from django.conf import settings
    settings.configure(
        SECRET_KEY="disposable-summary-benchmark", USE_TZ=True,
        TIME_ZONE="Asia/Damascus", ROOT_URLCONF="summary_test_urls",
        INSTALLED_APPS=["django.contrib.auth", "django.contrib.contenttypes",
                        "rest_framework", "rest_framework.authtoken", "crm"],
        DATABASES={"default": {"ENGINE": "django.db.backends.postgresql",
                   "NAME": "postgres", "USER": "summary_test", "HOST": "127.0.0.1", "PORT": port}},
        DEFAULT_AUTO_FIELD="django.db.models.BigAutoField",
        ALLOWED_HOSTS=["testserver", "localhost", "127.0.0.1"],
        PASSWORD_HASHERS=["django.contrib.auth.hashers.MD5PasswordHasher"],
        REST_FRAMEWORK={
            "DEFAULT_AUTHENTICATION_CLASSES": ["rest_framework.authentication.TokenAuthentication"],
            "DEFAULT_PERMISSION_CLASSES": ["rest_framework.permissions.IsAuthenticated"],
        },
    )
    sys.path.insert(0, str(ROOT / "backend"))
    import django
    django.setup()
    # Match the application's /api/ prefix without requiring admin middleware.
    import types
    from django.urls import include, path
    urls = types.ModuleType("summary_test_urls")
    urls.urlpatterns = [path("api/", include("crm.urls"))]
    sys.modules["summary_test_urls"] = urls
    if label in {"tests", "combined-tests"}:
        from django.test.runner import DiscoverRunner
        labels = ["crm.test_monthly_summary_activity"]
        if label == "combined-tests":
            labels += [
                "crm.test_report_classification_filter",
                "crm.test_report_counter_contract",
                "crm.test_report_bulk_state_controls",
                "crm.test_report_state_concurrency",
                "crm.test_report_evaluation_celebration",
                "crm.test_report_monitor",
                "crm.test_report_monitor_migration",
                "crm.tests.ReportManagementTests",
                "crm.tests.ReportTests",
                "crm.tests.SubmittedReportAndManagerCustomerTests",
                "crm.tests.ManagerGovernorateScopeTests",
                "crm.tests.DashboardTests",
                "crm.tests.RolePermissionTests",
                "crm.tests.RolePermissionCustomerTests",
            ]
        failures = DiscoverRunner(verbosity=1).run_tests(labels)
        raise SystemExit(bool(failures))
    from django.core.management import call_command
    call_command("migrate", verbosity=0)
    from django.contrib.auth.models import User
    from django.db import connection
    from django.test.utils import CaptureQueriesContext
    from crm.models import Manager, Representative, Doctor, Pharmacy, VisitReport
    from crm.monthly_summary import build_summary
    from crm import views
    from rest_framework.test import APIRequestFactory, force_authenticate
    if label == "before":
        import types
        source = subprocess.check_output(["git", "show", f"{BASELINE_REF}:backend/crm/monthly_summary.py"], cwd=ROOT, text=True)
        baseline = types.ModuleType("crm.summary_baseline")
        baseline.__package__ = "crm"
        exec(compile(source, "summary_baseline.py", "exec"), baseline.__dict__)
        build_summary = baseline.build_summary
    views.build_summary = build_summary
    from datetime import date, timedelta
    user = User.objects.create(username="benchmark-manager")
    manager = Manager.objects.create(user=user, role="general_manager")
    reps = []
    for i in range(40):
        rep_user = User.objects.create(username=f"rep-{i}", first_name=f"Rep {i}")
        reps.append(Representative.objects.create(user=rep_user, manager=manager))
    doctors = Doctor.objects.bulk_create([Doctor(name=f"Doctor {i}", representative=reps[i % 40]) for i in range(2000)])
    pharmacies = Pharmacy.objects.bulk_create([Pharmacy(name=f"Pharmacy {i}", representative=reps[i % 40]) for i in range(1000)])
    records = []
    for i in range(60000):
        customer = (doctors if i % 3 else pharmacies)[(i // 3) % (2000 if i % 3 else 1000)]
        records.append(VisitReport(**{"doctor" if isinstance(customer, Doctor) else "pharmacy": customer},
            representative_id=customer.representative_id, visit_date=date(2026, 1, 1) + timedelta(days=i % 334),
            report="Synthetic report", is_draft=i % 17 == 0))
    VisitReport.objects.bulk_create(records, batch_size=2000)
    with connection.cursor() as cursor:
        cursor.execute("ANALYZE")
    measurements = {}
    for details in ("1", "0"):
        params = {"range": "custom", "start_date": "2026-11-01", "end_date": "2026-11-30", "include_coverage_details": details, "compact": "1"}
        runs = []
        for _ in range(4):
            started = time.perf_counter()
            with CaptureQueriesContext(connection) as queries:
                request = APIRequestFactory().get("/dashboard/monthly-reports/", params)
                force_authenticate(request, user=User.objects.get(pk=user.pk))
                response = views.MonthlyReportSummaryView.as_view()(request)
                assert response.status_code == 200, response.data
                data = response.data
                payload = response.render().content
            runs.append({"elapsed_ms": round((time.perf_counter()-started)*1000, 2),
                         "query_ms": round(sum(float(q["time"]) for q in queries)*1000, 2),
                         "queries": len(queries), "payload_bytes": len(payload)})
        measurements["details" if details == "1" else "overview"] = {"cold": runs[0], "warm_runs": runs[1:],
            "warm_median_ms": statistics.median(r["elapsed_ms"] for r in runs[1:])}
        assert data["coverage"]["eligible"] == data["coverage"]["reported_in_period"] + data["coverage"]["not_recorded_in_period"]
    destination = ROOT / "docs" / f"activity-summary-{label}.json"
    destination.write_text(json.dumps({"baseline_ref": BASELINE_REF, "fixture": {"representatives": 40, "doctors": 2000, "pharmacies": 1000, "reports": 60000}, "measurements": measurements}, indent=2))
    print(destination)


if __name__ == "__main__":
    if len(sys.argv) > 2:
        worker(sys.argv[1], sys.argv[2])
    else:
        # Unique directory; left for inspection, no recursive deletion.
        run = Path(tempfile.mkdtemp(prefix="crm-summary-"))
        port = "55439"
        subprocess.run([str(PG / "initdb.exe"), "-D", str(run / "data"), "-U", "summary_test", "-A", "trust", "--encoding=UTF8"], check=True, capture_output=True)
        try:
            subprocess.run([str(PG / "pg_ctl.exe"), "-D", str(run / "data"), "-l", str(run / "postgres.log"), "-o", f"-p {port} -h 127.0.0.1", "-w", "start"], check=True, stdout=subprocess.DEVNULL)
            subprocess.run([sys.executable, __file__, sys.argv[1], port], check=True)
        finally:
            subprocess.run([str(PG / "pg_ctl.exe"), "-D", str(run / "data"), "-m", "fast", "stop"], check=True, capture_output=True)

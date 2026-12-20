"""Run read-only search/filter timings against a disposable PostgreSQL cluster."""
import json, os, statistics, sys, time, types, math, subprocess
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
port = sys.argv[1] if len(sys.argv) > 1 else "55441"
sys.path.insert(0, os.environ.get("BENCH_BACKEND", str(ROOT / "backend")))
from django.conf import settings
settings.configure(SECRET_KEY="bench", DEBUG=True, USE_TZ=True, TIME_ZONE="Asia/Dubai", ROOT_URLCONF="bench_urls",
    INSTALLED_APPS=["django.contrib.auth", "django.contrib.contenttypes", "rest_framework", "rest_framework.authtoken", "crm"],
    DATABASES={"default":{"ENGINE":"django.db.backends.postgresql","NAME":"postgres","USER":"summary_test","HOST":"127.0.0.1","PORT":port}},
    DEFAULT_AUTO_FIELD="django.db.models.BigAutoField", ALLOWED_HOSTS=["testserver"], PASSWORD_HASHERS=["django.contrib.auth.hashers.MD5PasswordHasher"],
    REST_FRAMEWORK={"DEFAULT_AUTHENTICATION_CLASSES":["rest_framework.authentication.TokenAuthentication"]})
import django; django.setup()
from django.db import connection as _connection
_connection.force_debug_cursor = True
from django.contrib.auth.models import User
from django.test.utils import CaptureQueriesContext
from django.db import connection, reset_queries
from rest_framework.test import APIRequestFactory, force_authenticate
from crm import views
from django.urls import include, path
urls = types.ModuleType("bench_urls"); urls.urlpatterns=[path("api/", include("crm.urls"))]; sys.modules["bench_urls"]=urls
user=User.objects.filter(username="benchmark-manager").first()
if not user: raise SystemExit("benchmark fixture user missing")
scenarios={"initial":{"page":1,"page_size":100},"exact":{"search":"Doctor 100","page":1,"page_size":100},"arabic":{"search":"احمد","page":1,"page_size":100},"typo":{"search":"Doctor 10O","page":1,"page_size":100},"date":{"search":"2026-03-07","page":1,"page_size":100},"no_match":{"search":"zzzzzz-no-match","page":1,"page_size":100},"combined":{"classification":"A,B","operational_status":"ACTIVE","min_report_count":"1","page":1,"page_size":100},"visit_report":{"last_visit_before":"2026-04-01","min_report_count":"1","page":1,"page_size":100}}
scenarios['typo']['search'] = 'Muhamad'
scenarios['arabic']['search'] = 'احمد'
scenarios['visit_report']['last_visit_before'] = '2026-11-30'
factory=APIRequestFactory(); result={"port":port,"database":"disposable","baseline_ref":subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip(),"warm_runs":20,"p95_method":"nearest rank", "scenarios":{}}
for name, params in scenarios.items():
    runs=[]
    for _ in range(21):
        reset_queries()
        started=time.perf_counter()
        with CaptureQueriesContext(connection) as queries:
            endpoint = views.VisitReportListCreateView if name == 'date' else views.DoctorListCreateView
            req=factory.get("/api/reports/" if name == 'date' else '/api/doctors/', params); force_authenticate(req,user=user)
            response=endpoint.as_view()(req)
            payload=response.render().content
            assert response.status_code == 200, (name, response.status_code, payload)
        runs.append({"ms":round((time.perf_counter()-started)*1000,2),"queries":len(queries),"payload_bytes":len(payload)})
    warm=runs[1:]
    plans=[]
    for query in queries.captured_queries:
        if query['sql'].lstrip().upper().startswith('SELECT'):
            with connection.cursor() as cursor:
                cursor.execute('EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) '+query['sql'])
                plans.append(cursor.fetchone()[0])
    result["scenarios"][name]={"median_ms":round(statistics.median(x["ms"] for x in warm),2),"p95_ms":round(sorted(x["ms"] for x in warm)[math.ceil(len(warm)*.95)-1],2),"query_counts":sorted(set(x["queries"] for x in warm)),"payload_bytes":sorted(set(x["payload_bytes"] for x in warm)),"matching_count":response.data.get('count') if isinstance(response.data,dict) else len(response.data),"runs":runs,"plans":plans}
label=os.environ.get("BENCH_LABEL", "current")
out=ROOT/f"docs/search-filter-benchmark-{label}.json"; out.write_text(json.dumps(result,indent=2)); print(out)

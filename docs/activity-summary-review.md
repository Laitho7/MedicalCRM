# Activity & Coverage Summary review

Implemented for the existing summary route. Existing role permissions and the historical-owner/current-roster distinction are retained. The follow-up release review below covers the user-authorized summary-only commit and push. No production data access/change, manual deployment, APK build, or application schema/index migration was performed.

## Root causes and changes

- Representative dropdowns used the numeric option value as their label. They now use names from the authorized summary response; duplicate names include the authorized username and governorate when available. IDs remain request values. There is no separate reference-data request or shared cross-user cache; the representative breakdown already supplies these references.
- Every filter edit previously sent a request and replaced the results subtree with a spinner. Draft selections now require **Show results**. **Reset filters** resets only drafts; **Refresh results** refreshes the last requested scope, without applying draft edits. During loading/failure, retained results are explicitly marked **Previous results** and retain their original scope and date range.
- A persistent scroll controller, stable filter keys, and persistent tab controller preserve state. Results stay mounted during refresh. Native scroll correction clamps shorter content; no code scrolls to the top. Request signatures coalesce identical in-flight requests, and generation checks reject superseded responses.
- Four content-sized primary cards replace the square grid. Secondary metrics and the representative breakdown remain under **More details**. The counting explanation is expandable. Activity combines reports and visits in one Daily/Weekly list, including zero periods and explicit clipped Monday–Sunday ranges.
- Coverage shows complete eligible/visited/unvisited totals. Four selectable views retain the existing definitions, actual day threshold, reference date, server pagination, and customer detail fields. Customer links use the existing doctor/pharmacy detail pages and their server permissions.
- The API issued per-day, per-week and per-owner visit queries, repeated aliases of the same totals, and eager coverage page queries. It now reads one SQL DISTINCT visit-key projection for the selected period, derives aggregates from that complete projection, combines roster count queries, defers detail pagination until requested, and offers a backward-compatible compact response without duplicated metric arrays.

## Counting and snapshot contract

Visits still deduplicate by customer type, customer ID, effective owner and `visit_date`. Raw reports, draft counts, owner fallback, classifications, current-roster operational statuses and reassignment history retain their existing semantics. Operational status is explicitly labeled **Roster status** because the existing activity semantics do not filter historical activity by current operational status.

Each production PostgreSQL summary request uses a read-only REPEATABLE READ transaction. Its totals, representative breakdown, coverage counts, optional customer page, and reference options share one MVCC snapshot. A response carries a unique snapshot ID, generation time and request filter signature. The client replaces the entire response atomically; it never joins totals from one response to details from another. Opening/changing/paging coverage refreshes totals and details together instead of reusing totals from an older request. There is no server response cache.

Within each identical eligible roster, `reported_in_period + not_recorded_in_period == eligible`. Detail counts for each view equal the corresponding full-roster count, independent of page size. Tests cover these identities. Activity can legitimately differ: it belongs to the historical report owner, whereas coverage uses the current roster and qualifying history across reassignment. Separate requests or screenshots may describe different snapshots.

The transaction wrapper is used by the existing non-atomic API view. When called inside an existing transaction (as Django TestCase does), it does not attempt to change isolation mid-transaction. If this endpoint is later wrapped in `ATOMIC_REQUESTS`, its outer transaction must provide the same repeatable-read contract.

## Performance evidence

Windows, local PostgreSQL 18, synthetic fixture: 40 representatives, 2,000 doctors, 1,000 pharmacies, 60,000 reports spread across January–November 2026, with drafts and repeated visit keys. Selected range: November 1–30. One cold and three warm samples per mode, fresh disposable database for before/after, `ANALYZE` after loading. Baseline source is pinned to `c5b10e03f61ad354a401e3c46306bdad0dbd1449`; no production records or project `.env` are read.

| Measurement | Before | After overview | After with details |
|---|---:|---:|---:|
| API view + serialization, warm median | 1,207 ms overview / 1,188 ms details | 113 ms | 292 ms |
| SQL time, warm median | 1,108 ms overview / 1,098 ms details | 91 ms | 267 ms |
| Queries per request, including transaction/user lookup | 113 | 15 | 17 |
| JSON payload bytes | 24,655 | 14,275 | 22,527 |
| Two draft edits followed by apply, excluding initial load | 2 requests | 1 request | 1 request |

The old endpoint ignored the new overview/compact parameters and eagerly returned details. The new endpoint retains complete server totals when details are omitted. Details increase latency because the selected page and its count still run against current history. No index was justified by this local workload, so no migration was prepared or applied.

The API harness exercises the DRF view, permissions, queries and JSON renderer with forced authentication. The measured account is a general manager; manager scope is covered by correctness tests, not a separate load benchmark. It excludes HTTP transport, middleware, real token authentication, WAN latency, concurrent load and production data distribution. Django query times have millisecond precision. These are reproducible local measurements, not production speed promises. Very large custom periods still require an in-memory projection of all distinct visit keys for that period; no report bodies are loaded, but memory is proportional to those keys.

Widget rendering measurement at 390×844, with 30 daily periods and 40 representatives, alternated three before/after runs:

| Measurement | Before | After |
|---|---:|---:|
| Mounted elements | 2,543 | 2,507 |
| Unique render objects | 1,174 | 1,179 |
| Scroll extent | 19,484 px | 3,196 px |
| Warm initial pump wall times | 155 / 140 ms | 135 / 139 ms |

The large, supported client improvement is page length and interaction behavior. Render-object count did not improve; widget timings are noisy and are not browser frame timings. No browser rendering speed improvement is claimed. Opening the overview does not request customer details, Daily/Weekly switching makes no request, and multiple draft edits make no requests until applied.

Raw evidence: [before](activity-summary-before.json), [after](activity-summary-after.json), [rendering](activity-summary-rendering.json).

## Verification and limitations

- 22 PostgreSQL summary tests pass: existing deduplication, raw reports, dates/weeks/zero periods, canonical/legacy classifications, authorization, roster statuses, pagination and reassignment tests; plus deferred-detail equivalence, count identities, authorized labels, constant query count, compact-response equivalence, the read-only repeatable-read contract, and two empty-result regressions added during release review.
- Seven widget tests pass, covering duplicate-name labels, draft/apply/reset/refresh requests, stale and duplicate requests, failure scope retention, mounted filter identity, mid-page refresh/apply and shrinking-content clamping, tab/weekly state, and coverage controls.
- Widget layout checks cover 320, 375, 390, 430 and 1280 px; LTR and RTL; 2× text; Activity, Coverage and expanded details. These run with Flutter's test renderer, not a physical mobile device.
- Interactive browser verification was blocked: the computer-use connector reported no browsers and no native pipe. A headless Chrome test launched but remained in suite loading without test results and was stopped. Real-browser visual checks, actual browser scroll-anchor behavior and browser frame timings remain unverified. The temporary preview and its Chrome test processes were stopped; the user's browser and Flutter daemon were left alone.
- The initial working-tree analysis reported six informational findings because unrelated local cleanup was present. Analysis of the isolated summary-only release reports 36 informational findings, exactly matching the unmodified baseline; none are in the new summary code or test file. `git diff --check` passes.

## Changed files and reproduction

- `backend/crm/monthly_summary.py`: snapshot wrapper, query reductions, lazy detail flag, compact payload, authorized username metadata.
- `backend/crm/test_monthly_summary_activity.py`: regression coverage and explicit cross-type fixture ID collision for PostgreSQL.
- `frontend/lib/main.dart`: extracts only the summary page into a library part; other existing edits remain intact.
- `frontend/lib/features/activity_summary/activity_summary_page.dart`: summary state and UI.
- `frontend/test/monthly_summary_activity_test.dart`: interaction and layout regressions.
- `ops/benchmark_activity_summary.py`, `ops/measure_summary_widgets.py`: isolated reproducible measurement tools.
- This review and the three JSON evidence files.

From the repository root (requires the already installed local PostgreSQL 18 and backend venv):

```powershell
backend/venv/Scripts/python.exe ops/benchmark_activity_summary.py before
backend/venv/Scripts/python.exe ops/benchmark_activity_summary.py after
backend/venv/Scripts/python.exe ops/benchmark_activity_summary.py tests
backend/venv/Scripts/python.exe ops/measure_summary_widgets.py
```

From `frontend`:

```powershell
flutter test test/monthly_summary_activity_test.dart --reporter expanded
flutter analyze
```

The benchmark binds only loopback port 55439, stops its disposable instance in `finally`, and leaves its uniquely named temporary directory for inspection. It never migrates the configured application database. No hosting upgrade or paid service is needed.

## Follow-up release review and combined regressions

The proposed release was exported into an isolated temporary directory from baseline `c5b10e03f61ad354a401e3c46306bdad0dbd1449` plus only the eleven summary-related files listed above. `main.dart` was reconstructed from that baseline with only the summary extraction and library-part declaration, excluding all unrelated working-tree edits. Tests therefore exercise the proposed commit, not the mixed working tree.

Review found and fixed two empty-result edge cases: a loaded empty Django Page must return a numeric zero count rather than be treated as absent, and an ORM-compiled EmptyResultSet must produce an empty visit projection. Both now have regressions.

Actual combined results:

| Check | Result |
|---|---|
| Disposable PostgreSQL combined suite | 103 tests: 101 passed, 2 failed; exit 1 |
| Combined Flutter suite, nine test files | 64 tests: 63 passed, 1 failed; exit 1 |
| Summary tests included in those runs | 22 backend and 7 widget tests passed |
| Isolated release analyzer | 36 informational findings; exit 1 |
| Untouched baseline analyzer | Same 36 informational findings; exit 1 |

All three failures were separately reproduced against an untouched export of the remote baseline:

- `RolePermissionTests.test_representative_has_restricted_customer_patch_and_sees_only_own`: customer creation returned 201 while the test expected 403.
- `RolePermissionCustomerTests.test_manager_customer_update_allowed_but_create_delete_forbidden`: customer deletion returned 204 while the test expected 403.
- `submitted_report_edit_flow_test.dart`, “representative My Reports opens editable submitted report and saves PATCH”: the expected **Edit report** action was absent.

These are pre-existing failures, not a green combined suite. No unrelated permission or report-edit changes were included to conceal them. The first backend attempt also had three harness-related 404s because its root URL lacked `/api/`; correcting the harness prefix eliminated all three on the final combined run.

Backend reproduction:

```powershell
backend/venv/Scripts/python.exe ops/benchmark_activity_summary.py combined-tests
```

This runs summary, report classification, counters, bulk state, PostgreSQL concurrency, evaluation/celebration, report-monitor authorization/manifest, report management/submission, manager governorate scope, dashboard and role/customer-permission regressions. Database setup and teardown occur only in the disposable test instance; no application migration is run against configured or production databases.

Frontend reproduction from `frontend`:

```powershell
flutter test --no-pub test/monthly_summary_activity_test.dart test/report_classification_filter_test.dart test/report_management_api_test.dart test/report_history_test.dart test/reports_refresh_regression_test.dart test/submitted_report_edit_flow_test.dart test/report_evaluation_celebration_test.dart test/report_monitor_auth_test.dart test/report_monitor_login_routing_test.dart --reporter expanded
```

Release checks require `git diff --cached --check`, exact staged-path and staged-content verification, unchanged unrelated working-file checksums, and remote `refs/heads/firebase-production` SHA equality after pushing. Real-browser verification remains unconfirmed as described above.

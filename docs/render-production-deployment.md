# PHI+ CRM Render deployment

Use `render.staging.yaml` for an isolated staging Blueprint,
`render.production-bootstrap.yaml` to provision production infrastructure
before the data cutover, and `render.yaml` only for the final production
configuration including the notification Cron Job. Validate staging
successfully before creating the production bootstrap Blueprint in Render.

## Staging Blueprint

`render.staging.yaml` declares exactly three resources:

- `phi-plus-pwa-staging`, a free Static Site
- `phi-plus-api-staging`, a free Django Web Service
- `phi-plus-postgres-staging`, a free Render Postgres database

It declares no Cron Job. The staging API uses a separately provisioned
Postgres connection and sets `DB_ENGINE=postgresql`, so a missing database
reference fails closed instead of selecting SQLite. The staging frontend and
API both disable Firebase push, and the Blueprint contains no Firebase web,
VAPID, project, or service-account values. Render generates the staging
`SECRET_KEY` with `generateValue: true`.

The staging API build uses the existing `./build.sh` sequence. Because free
Render services do not support `preDeployCommand`, the staging start command
runs `python manage.py migrate --noinput && gunicorn config.wsgi:application`.
This bootstraps the brand-new staging database immediately before Django
starts. Do not use this start command pattern for production; production
migrations and data import remain deliberate cutover actions. Do not run the
scheduler.

## Production bootstrap Blueprint

Create the production infrastructure initially from
`render.production-bootstrap.yaml`. It declares exactly three resources:

- `phi-plus-pwa`, the production Static Site
- `phi-plus-api`, the paid Django Web Service on `0.5c-512mb`
- `phi-plus-postgres`, the paid Render Postgres database on `0.1c-256mb`

It declares no Cron Job. The API keeps the explicit `DATABASE_URL` reference
to `phi-plus-postgres` and `DB_ENGINE=postgresql` fail-closed guard. Production
secret values remain managed by Render, and no secrets belong in the
repository. The bootstrap deliberately sets Firebase push disabled, omits all
Firebase web/service-account values, and uses only the final production API
and PWA origins for its non-secret values.

The bootstrap Blueprint is only for provisioning the paid PWA, API, and
Postgres resources. Do not enable production traffic or the scheduler until
the deliberate migration, SQLite data import, and verification steps below
are complete.

## Production Blueprint and final Cron step

`render.yaml` declares exactly one Static Site, one Django Web Service, one
managed PostgreSQL database, and one daily Cron Job. Its API and Cron Job
`DATABASE_URL` values are explicitly sourced from `phi-plus-postgres`, and
both set `DB_ENGINE=postgresql` as a fail-closed guard against SQLite fallback.
It contains names and environment-variable keys only; secret values must be
entered in Render.

## Service settings

| Service | Root directory | Build command | Runtime command or publish directory |
| --- | --- | --- | --- |
| `phi-plus-pwa` Static Site | `frontend` | `bash render-build.sh` | `build/web` |
| `phi-plus-api` Web Service | `backend` | `./build.sh` | `gunicorn config.wsgi:application` |
| `phi-plus-daily-notifications` Cron | `backend` | `pip install -r requirements.txt` | `python manage.py generate_due_notifications` |

The Static Site build downloads and uses Flutter `3.44.4` (Dart `3.12.2`),
matching the verified project SDK. It invokes that downloaded SDK's `flutter`
and `dart` binaries directly. The bootstrap uses the same build script with
push disabled, so it does not require Firebase web values or generate a push
worker. Firebase web values, VAPID, the backend Firebase project, and the
service-account secret are added only after the cutover verification approves
production push.

The cron schedule is `0 7 * * *` (07:00 UTC, 10:00 Asia/Damascus). It is the
only scheduler. Do not also create a Render Cron Job, host cron, Task
Scheduler task, or manual recurring process against production.

The API readiness endpoint is `GET /healthz`. It returns only `{"status":"ok"}`
after a `SELECT 1` database check, or `{"status":"unavailable"}` with HTTP
503. It never returns database contents or exception details.

## Environment variables

Set the production backend keys from `render.yaml`. `DATABASE_URL` is wired
only from the managed PostgreSQL connection string, and `DB_ENGINE` is fixed
to `postgresql`; do not set `DB_NAME`, `DB_USER`, `DB_PASSWORD`, or `DB_HOST`.
If the database reference is broken, the application must fail rather than
fall back to SQLite.

The Static Site requires these keys:

```text
API_BASE_URL
ENABLE_FIREBASE_PUSH
FIREBASE_WEB_API_KEY
FIREBASE_WEB_APP_ID
FIREBASE_WEB_MESSAGING_SENDER_ID
FIREBASE_WEB_PROJECT_ID
FIREBASE_WEB_AUTH_DOMAIN
FIREBASE_WEB_STORAGE_BUCKET
FIREBASE_WEB_MEASUREMENT_ID
FIREBASE_WEB_VAPID_KEY
FIREBASE_WEB_SDK_VERSION
```

`API_BASE_URL` must be the final API HTTPS origin plus `/api`, and the API
`CORS_ALLOWED_ORIGINS` must contain the final PWA HTTPS origin. Firebase Web
configuration and the VAPID public key are client-visible build inputs. The
Firebase service-account JSON belongs only in the backend
`FIREBASE_SERVICE_ACCOUNT_JSON` secret and must never be supplied to the
Static Site.

## Safe deployment order

1. Create the staging Blueprint from `render.staging.yaml`; it has no Cron Job
   and must use only its staging HTTPS origins and staging Postgres.
2. Verify `/healthz`, then apply reviewed migrations against the staging
   PostgreSQL URL. Confirm `DATABASE_URL` is present, `DB_ENGINE=postgresql`,
   and Firebase push remains disabled.
3. Perform a PostgreSQL backup and restore rehearsal. Verify row counts and
   application smoke tests against the restored staging database without
   changing production data or sending notifications.
4. Validate the staging application without enabling a scheduler or Firebase
   push. Confirm notification code paths remain disabled.
5. **PRODUCTION CUTOVER — DELIBERATE DATA OPERATION:** Only after staging
   validation, create the production resources from
   `render.production-bootstrap.yaml`, take the final SQLite backup,
   confirm the provisioned production PostgreSQL database is empty, and set
   `DATABASE_URL` from that database. Deliberately run the reviewed production
   migrations and import the approved SQLite data. Verify the imported data
   and `/healthz` before enabling production traffic. This is not an
   automatic Blueprint migration step.
6. Deploy the API, then the Static Site with the final API origin while push
   remains disabled. Verify production login, API behavior, Android APK
   behavior, and iPhone PWA behavior while the scheduler is still absent.
7. **FIREBASE/PUSH ENABLEMENT:** Only after cutover data, traffic, and device
   verification pass, add the approved Firebase web values, VAPID key, backend
   Firebase project, and service-account secret. Set both push flags to true,
   rebuild the PWA, and verify push delivery deliberately.
8. **FINAL SCHEDULER STEP:** After Firebase/push verification and all production
   data and traffic checks pass,
   synchronize the existing production Blueprint against `render.yaml`. Review
   the Render change preview and proceed only if the only new resource is
   `phi-plus-daily-notifications`; the existing PWA, API, and Postgres names
   must match the bootstrap resources. Enter the Cron secret values when
   prompted, confirm its `DATABASE_URL` references `phi-plus-postgres`, and
   then allow its `0 7 * * *` UTC schedule to run. Do not perform this sync
   before the data cutover and verification are complete.

Never run migrations in `backend/build.sh`, never run the scheduler locally
against a production URL, and never deploy with an empty `DATABASE_URL`.
Before enabling the Cron Job, confirm no other scheduler is active and that
the notification source-key uniqueness/idempotency behavior is intact.

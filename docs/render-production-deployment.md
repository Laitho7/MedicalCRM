# PHI+ CRM Render production deployment

`render.yaml` describes exactly one Static Site, one Django Web Service, one
managed PostgreSQL database, and one daily Cron Job. It contains names and
environment-variable keys only; values must be entered in Render.

## Service settings

| Service | Root directory | Build command | Runtime command or publish directory |
| --- | --- | --- | --- |
| `phi-plus-pwa` Static Site | `frontend` | `bash render-build.sh` | `build/web` |
| `phi-plus-api` Web Service | `backend` | `./build.sh` | `gunicorn config.wsgi:application` |
| `phi-plus-daily-notifications` Cron | `backend` | `pip install -r requirements.txt` | `python manage.py generate_due_notifications` |

The Static Site build downloads and uses Flutter `3.44.4` (Dart `3.12.2`),
matching the verified project SDK. It invokes that downloaded SDK's `flutter`
and `dart` binaries directly.

The cron schedule is `0 7 * * *` (07:00 UTC, 10:00 Asia/Damascus). It is the
only scheduler. Do not also create a Render Cron Job, host cron, Task
Scheduler task, or manual recurring process against production.

The API readiness endpoint is `GET /healthz`. It returns only `{"status":"ok"}`
after a `SELECT 1` database check, or `{"status":"unavailable"}` with HTTP
503. It never returns database contents or exception details.

## Environment variables

Set the backend keys from `render.yaml`. Set `DATABASE_URL` only from the
managed PostgreSQL connection string. Do not set `DB_ENGINE`, `DB_NAME`,
`DB_USER`, `DB_PASSWORD`, or `DB_HOST` on the production Web Service; leaving
`DATABASE_URL` empty would allow the application to select SQLite.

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

1. Create a staging Static Site, Web Service, PostgreSQL database, and exactly
   one staging Cron Job. Use staging HTTPS origins and non-production secrets.
2. Verify `/healthz`, then rehearse `python manage.py migrate` against the
   staging PostgreSQL URL. Confirm the service has `DATABASE_URL` and does not
   contain production `DB_*` overrides.
3. Perform a PostgreSQL backup and restore rehearsal. Verify row counts and
   application smoke tests against the restored staging database without
   changing production data.
4. Validate web push with the staging Firebase Web app and VAPID key. Confirm
   one scheduler only, idempotent notification source keys, and no duplicate
   sends.
5. For final cutover, create/restore the production managed PostgreSQL
   database, set `DATABASE_URL` from that database, run the reviewed migration
   command once as a controlled deployment operation, and verify `/healthz`.
6. Deploy the API, then the Static Site with the final API origin and Firebase
   build values. Enable the single production Cron Job only after API and
   database checks pass.

Never run migrations in `backend/build.sh`, never run the scheduler locally
against a production URL, and never deploy with an empty `DATABASE_URL`.
Before enabling the Cron Job, confirm no other scheduler is active and that
the notification source-key uniqueness/idempotency behavior is intact.

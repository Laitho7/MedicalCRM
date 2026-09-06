# MedicalCRM backend

## Local development

Create and activate a virtual environment, then run:

```text
pip install -r requirements.txt
python manage.py migrate
python manage.py runserver
```

Development defaults to `DEBUG=True` and `backend/db.sqlite3`. Copy
`.env.example` to `.env` when local overrides are needed.

## Production

Set the variables documented in `.env.example`, using real hostnames and a long,
random `SECRET_KEY`. PostgreSQL is selected with `DB_ENGINE=postgresql`; SQLite
remains the default when `DB_ENGINE` is omitted.

Run preparation and start the WSGI server from `backend/`:

```text
python manage.py migrate
python manage.py collectstatic --noinput
gunicorn config.wsgi:application
```

Configure the hosting platform or HTTPS reverse proxy to serve
`backend/staticfiles/` at `/static/` after `collectstatic`. Production must be
behind HTTPS.
`SECURE_HSTS_SECONDS` defaults to `0`; increase it only after HTTPS and proxy
headers have been verified. `USE_X_FORWARDED_PROTO` defaults to `False`. Set it
to `True` only when the application is behind a trusted proxy or load balancer
that correctly overwrites, rather than appends to, `X-Forwarded-Proto`.

Externally schedule this command once daily after the application calendar date
changes:

```text
python manage.py generate_due_notifications
```

It generates routine gift, recurring-gift, birthday, and private-event
notifications. Leave notifications are created synchronously by the leave API
and do not depend on the schedule.

## Render deployment

Create the Render Web Service manually with these settings:

```text
Root Directory: backend
Build Command: ./build.sh
Start Command: gunicorn config.wsgi:application
```

Set `DEBUG=False`, a securely generated `SECRET_KEY`, and the internal Render
PostgreSQL URL as `DATABASE_URL`. Render supplies `RENDER_EXTERNAL_HOSTNAME`,
which is safely added to `ALLOWED_HOSTS`; use `ALLOWED_HOSTS` for any additional
or custom hostnames. Set `CORS_ALLOWED_ORIGINS` to the frontend HTTPS origin and
set `CSRF_TRUSTED_ORIGINS` to trusted HTTPS origins when needed.

Set `USE_X_FORWARDED_PROTO=True` on Render because the service is behind
Render's trusted HTTPS proxy. It remains `False` by default and is not enabled
through provider detection. Keep `SECURE_SSL_REDIRECT`, `SESSION_COOKIE_SECURE`,
and `CSRF_COOKIE_SECURE` enabled in production. Leave `SECURE_HSTS_SECONDS=0`
initially, increasing it only after HTTPS and proxy behavior are verified.

Run database migrations as a separate deployment operation, such as a Render
pre-deploy command when available or a controlled manual step:

```text
python manage.py migrate
```

Do not run migrations in the build script. After deployment, schedule this as
a Render Cron Job:

```text
python manage.py generate_due_notifications
```

Gift, recurring-gift, birthday, and private-event notifications depend on this
command. Leave notifications remain synchronous. Render Cron schedules use UTC,
so choose the production schedule deliberately.

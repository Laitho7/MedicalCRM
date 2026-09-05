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

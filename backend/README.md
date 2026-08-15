# MedicalCRM backend

Schedule `python manage.py generate_notifications` once daily with cron or the
hosting platform scheduler. Notification creation is idempotent for a given
recipient, reminder, and event date. Leave notifications are created immediately
through the API and do not depend on this scheduled command.

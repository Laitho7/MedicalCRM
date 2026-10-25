"""Standalone local test runner: in-memory migrated SQLite, no .env or project settings."""
import sys
from pathlib import Path
def main():
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'backend'))
    from django.conf import settings
    settings.configure(SECRET_KEY='local-tests-only', USE_TZ=True,
        INSTALLED_APPS=['django.contrib.auth', 'django.contrib.contenttypes', 'crm'],
        DATABASES={'default': {'ENGINE': 'django.db.backends.sqlite3', 'NAME': ':memory:'}},
        DEFAULT_AUTO_FIELD='django.db.models.BigAutoField')
    import django
    django.setup()
    from django.test.runner import DiscoverRunner
    return bool(DiscoverRunner(verbosity=2).run_tests(['crm.test_consolidated_creation']))

if __name__ == '__main__':
    raise SystemExit(main())

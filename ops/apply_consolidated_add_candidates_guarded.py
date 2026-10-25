"""ORM apply entry point. Retry disabled pending review of post-attempt evidence."""
import getpass
import hashlib
import json
import os
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlparse
from consolidated_contract import (
    ROOT, PREFLIGHT, REVISED_PREFLIGHT, REVISED_APPROVED_SHA256,
    REVISED_CONFIRMATION, load_approved,
)

# Enabled only for the explicitly approved immutable revised 30-row plan below.
RETRY_AUTHORIZED_AFTER_VERIFIER_REVIEW = True

def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

def configure(url):
    if urlparse(url).scheme not in {'postgres', 'postgresql'} or not urlparse(url).hostname:
        raise ValueError('PostgreSQL URL required')
    sys.path.insert(0, str(ROOT / 'backend'))
    from django.conf import settings
    import dj_database_url
    settings.configure(SECRET_KEY='isolated-creation-workflow', USE_TZ=True,
                       INSTALLED_APPS=['django.contrib.auth', 'django.contrib.contenttypes', 'crm'],
                       DATABASES={'default': dj_database_url.parse(url, conn_max_age=0)}, DEFAULT_AUTO_FIELD='django.db.models.BigAutoField')
    import django
    django.setup()

def validate_backup():
    archive = Path(os.environ['CONSOLIDATED_BACKUP_ARCHIVE'])
    manifest = json.loads(Path(os.environ['CONSOLIDATED_BACKUP_MANIFEST']).read_text(encoding='utf-8-sig'))
    age = datetime.now(timezone.utc).timestamp() - archive.stat().st_mtime
    recorded_age = (datetime.now(timezone.utc) - datetime.fromisoformat(manifest['timestamp'])).total_seconds()
    if (manifest['filename'] != archive.name or manifest['size_bytes'] != archive.stat().st_size
        or manifest['sha256'].lower() != sha(archive) or not 0 <= age <= 86400 or not 0 <= recorded_age <= 86400):
        raise ValueError('Backup archive/manifest invalid or stale')
    subprocess.run([os.environ.get('PG_RESTORE_EXE', 'pg_restore'), '--list', str(archive)],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def main():
    preflight_path = Path(os.environ.get('CONSOLIDATED_PREFLIGHT_JSON', PREFLIGHT))
    expected_preflight_sha256 = os.environ.get('CONSOLIDATED_PREFLIGHT_SHA256', '').lower()
    if not expected_preflight_sha256:
        raise ValueError('Exact approved preflight hash required')
    if preflight_path.resolve() != REVISED_PREFLIGHT.resolve() or expected_preflight_sha256 != REVISED_APPROVED_SHA256:
        raise ValueError('Only the approved revised 30-row preflight is permitted')
    data, rows = load_approved(preflight_path, expected_sha256=expected_preflight_sha256)
    if not RETRY_AUTHORIZED_AFTER_VERIFIER_REVIEW:
        raise SystemExit('STOP: read-only post-attempt verifier must be reviewed before any retry is enabled.')
    if data.get('apply_confirmation') != REVISED_CONFIRMATION or os.environ.get('CONSOLIDATED_APPLY_CONFIRMATION') != REVISED_CONFIRMATION:
        raise ValueError('Exact 30-record confirmation required')
    validate_backup()
    configure(getpass.getpass('PostgreSQL DATABASE_URL (hidden): '))
    from crm.consolidated_creation import create_atomic, protected_snapshot
    from django.core.exceptions import ValidationError
    from django.db import connection, transaction
    from django.apps import apps
    output = ROOT / 'reconciliation/consolidated-add-candidate-apply-verification'
    output.mkdir(parents=True, exist_ok=True)
    def persist_before(snapshot):
        stamp = datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S%fZ')
        with (output / f'before-{stamp}.json').open('x', encoding='utf-8') as stream:
            json.dump({'preflight_sha256': expected_preflight_sha256, 'snapshot': snapshot}, stream)
    try:
        before, created = create_atomic(rows, before_write=persist_before)
        with transaction.atomic():
            with connection.cursor() as cursor:
                cursor.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY')
            if protected_snapshot({(r['model'], r['id']) for r in created}) != before:
                raise RuntimeError('Post-commit preservation verification failed')
            for r in created:
                obj = apps.get_model(r['model']).objects.get(pk=r['id'])
                if any(getattr(obj, k) != v for k, v in r['fields'].items()):
                    raise RuntimeError('Post-commit creation verification failed')
        (output / 'verification.json').write_text(json.dumps({'preflight_sha256': expected_preflight_sha256, 'created': created,
            'existing_records_verified_unchanged': True}, ensure_ascii=False, default=str, indent=2), encoding='utf-8')
    except ValidationError as exc:
        (output / 'creation-exclusions.json').write_text(json.dumps({'preflight_sha256': expected_preflight_sha256,
            'excluded_reason': exc.messages, 'apply_aborted': True}, ensure_ascii=False, indent=2), encoding='utf-8')
        raise SystemExit('STOP: creation validation excluded rows. Review creation-exclusions.json; do not retry.') from None
    except Exception:
        raise SystemExit('STOP: failed or uncertain commit outcome. Do not retry. Run the read-only verifier and review evidence.') from None
    finally:
        connection.close()

if __name__ == '__main__':
    main()

"""Exercise the guarded consolidated apply against one disposable local DB."""
from __future__ import annotations

import argparse
import json
import os
import time
import traceback
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ARCHIVE = Path(r'C:\Users\laith\Documents\MedicalCRM-Backups\archives\MedicalCRM-20261025-121308.dump')
MANIFEST = Path(r'C:\Users\laith\Documents\MedicalCRM-Backups\manifests\MedicalCRM-20261025-121308.dump.json')
PG_RESTORE = Path(r'C:\Program Files\PostgreSQL\18\bin\pg_restore.exe')
PREFLIGHT = ROOT / 'reconciliation/consolidated-add-candidate-preflight/consolidated-add-candidate-preflight.json'
OUTPUT = ROOT / 'reconciliation/consolidated-add-candidate-apply-verification'


def configure_once(module, url):
    original = module.configure
    state = {'configured': False}

    def wrapper(value):
        if not state['configured']:
            original(value)
            state['configured'] = True

    module.configure = wrapper
    wrapper(url)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--database-url', default=os.environ.get('LOCAL_COMPARE_DATABASE_URL'))
    parser.add_argument('--mode', choices=('success', 'rollback'), required=True)
    parser.add_argument('--diagnostic', type=Path)
    parser.add_argument('--preflight', type=Path, default=Path(os.environ.get('CONSOLIDATED_PREFLIGHT_JSON', PREFLIGHT)))
    parser.add_argument('--preflight-sha256', default=os.environ.get('CONSOLIDATED_PREFLIGHT_SHA256'))
    parser.add_argument('--confirmation', default=os.environ.get('CONSOLIDATED_APPLY_CONFIRMATION'))
    parser.add_argument('--expected-doctors', type=int, default=25)
    parser.add_argument('--expected-pharmacies', type=int, default=5)
    args = parser.parse_args()
    if not args.database_url:
        raise SystemExit('LOCAL_COMPARE_DATABASE_URL is required')

    def mark(phase, **details):
        event = {'timestamp': time.time(), 'phase': phase, **details}
        if args.diagnostic:
            args.diagnostic.parent.mkdir(parents=True, exist_ok=True)
            with args.diagnostic.open('a', encoding='utf-8') as stream:
                stream.write(json.dumps(event, ensure_ascii=False) + '\n')
        print(json.dumps(event, ensure_ascii=False), flush=True)

    mark('start', mode=args.mode)
    os.environ.update({
        'CONSOLIDATED_BACKUP_ARCHIVE': str(ARCHIVE),
        'CONSOLIDATED_BACKUP_MANIFEST': str(MANIFEST),
        'CONSOLIDATED_PREFLIGHT_JSON': str(args.preflight),
        'CONSOLIDATED_PREFLIGHT_SHA256': args.preflight_sha256 or '',
        'CONSOLIDATED_APPLY_CONFIRMATION': args.confirmation or '',
        'PG_RESTORE_EXE': str(PG_RESTORE),
    })
    import sys
    sys.path.insert(0, str(ROOT / 'ops'))
    import apply_consolidated_add_candidates_guarded as guarded
    guarded.RETRY_AUTHORIZED_AFTER_VERIFIER_REVIEW = True
    original_validate_backup = guarded.validate_backup
    def validate_backup_with_trace():
        mark('guarded_validate_backup_start')
        result = original_validate_backup()
        mark('guarded_validate_backup_complete')
        return result
    guarded.validate_backup = validate_backup_with_trace
    configure_once(guarded, args.database_url)
    mark('django_configured')
    guarded.getpass.getpass = lambda _prompt: args.database_url
    import crm.consolidated_creation as creation
    original_create_atomic = creation.create_atomic
    def create_atomic_with_trace(*create_args, **create_kwargs):
        mark('create_atomic_start')
        try:
            result = original_create_atomic(*create_args, **create_kwargs)
            mark('create_atomic_complete')
            return result
        except BaseException as exc:
            mark('create_atomic_error', exception_type=type(exc).__name__, exception=str(exc)[:500])
            raise
    creation.create_atomic = create_atomic_with_trace
    from crm.consolidated_creation import protected_snapshot
    from crm.models import Doctor, Pharmacy
    from django.db import connection
    from unittest.mock import patch

    mark('protected_snapshot_before_start')
    before = protected_snapshot()
    mark('protected_snapshot_before_complete')
    if args.mode == 'rollback':
        injection = {'called': False}

        pharmacy_saves = {'count': 0}
        original_pharmacy_save = Pharmacy.save
        def fail_after_first_pharmacy(obj, *save_args, **save_kwargs):
            if pharmacy_saves['count'] >= 1:
                injection['called'] = True
                raise RuntimeError('INJECTED_LOCAL_ROLLBACK_FAILURE_AFTER_INSERTION')
            result = original_pharmacy_save(obj, *save_args, **save_kwargs)
            pharmacy_saves['count'] += 1
            return result

        with patch.object(Pharmacy, 'save', fail_after_first_pharmacy):
            try:
                mark('guarded_main_start')
                guarded.main()
            except SystemExit as exc:
                mark('guarded_main_system_exit', code=str(exc.code), injection_called=injection['called'])
                if exc.code == 0:
                    raise AssertionError('Guarded apply unexpectedly succeeded during rollback test')
        mark('protected_snapshot_after_rollback_start')
        after = protected_snapshot()
        mark('protected_snapshot_after_rollback_complete')
        if after != before:
            raise AssertionError('Injected failure did not roll back all inserted records')
        if not injection['called']:
            raise AssertionError('Injected failure was never reached; rollback was not tested after insertion')
        print(json.dumps({'mode': 'rollback', 'rolled_back': True,
                          'doctor_count': Doctor.objects.count(), 'pharmacy_count': Pharmacy.objects.count()}))
        connection.close()
        return

    mark('guarded_main_start')
    guarded.main()
    mark('guarded_main_complete')
    verification = json.loads((OUTPUT / 'verification.json').read_text(encoding='utf-8'))
    created = verification.get('created') or []
    doctors = [row for row in created if row['model'] == 'crm.doctor']
    pharmacies = [row for row in created if row['model'] == 'crm.pharmacy']
    if len(created) != args.expected_doctors + args.expected_pharmacies or len(doctors) != args.expected_doctors or len(pharmacies) != args.expected_pharmacies:
        raise AssertionError(f'Unexpected creation counts: {len(created)}/{len(doctors)}/{len(pharmacies)}')
    after_existing = protected_snapshot({(row['model'], row['id']) for row in created})
    if after_existing != before:
        raise AssertionError('Existing customer or operational rows changed during local apply')
    print(json.dumps({'mode': 'success', 'created': len(created), 'doctors': len(doctors), 'pharmacies': len(pharmacies),
                      'existing_rows_unchanged': True}))
    connection.close()


if __name__ == '__main__':
    try:
        main()
    except BaseException as exc:
        print(json.dumps({'phase': 'fatal', 'exception_type': type(exc).__name__,
                          'exception': str(exc)[:500],
                          'traceback': traceback.format_exc(limit=12)}, ensure_ascii=False), flush=True)
        raise

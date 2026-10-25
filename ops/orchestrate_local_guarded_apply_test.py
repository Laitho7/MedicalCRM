"""Bounded local-only orchestration for the real guarded apply integration test."""
from __future__ import annotations

import json
import hashlib
import os
import re
import secrets
import shutil
import socket
import subprocess
import tempfile
import time
import traceback
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PG = Path(r'C:\Program Files\PostgreSQL\18\bin')
ARCHIVE = Path(r'C:\Users\laith\Documents\MedicalCRM-Backups\archives\MedicalCRM-20261025-121308.dump')
PYTHON = ROOT / 'backend/venv/Scripts/python.exe'
RUNNER = ROOT / 'ops/run_guarded_apply_local_postgres_test.py'
BUILDER = ROOT / 'ops/build_revised_local_consolidated_plan.py'
REPORT = ROOT / 'reconciliation/consolidated-add-candidate-apply-verification/local-revised-30-guarded-apply-test.json'
REVISED_PREFLIGHT = ROOT / 'reconciliation/consolidated-add-candidate-preflight/revised-local-30-preflight.json'


def port_in_use():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.settimeout(0.5)
        return sock.connect_ex(('127.0.0.1', 55432)) == 0


def sanitized(text, password=''):
    if isinstance(text, bytes):
        text = text.decode('utf-8', errors='replace')
    value = text or ''
    if password:
        value = value.replace(password, '<REDACTED>')
    return re.sub(r'postgres(?:ql)?://[^\s\'\"]+', '<LOCAL_DATABASE_URL_REDACTED>', value)


def save_status(events, results=None, conclusion='RUNNING'):
    REPORT.parent.mkdir(parents=True, exist_ok=True)
    REPORT.write_text(json.dumps({'artifact_type': 'local_postgres_guarded_apply_test',
                                  'production_accessed': False, 'temporary_instance_only': True,
                                  'conclusion': conclusion, 'results': results or {},
                                  'events': events}, ensure_ascii=False, indent=2), encoding='utf-8')


def run_phase(name, command, env, timeout, events, capture=True):
    started = time.time()
    events.append({'phase': name, 'status': 'started'})
    save_status(events)
    try:
        kwargs = {'env': env, 'text': True, 'timeout': timeout}
        if capture:
            kwargs.update({'capture_output': True})
        else:
            kwargs.update({'stdout': subprocess.DEVNULL, 'stderr': subprocess.DEVNULL})
        result = subprocess.run(command, **kwargs)
    except subprocess.TimeoutExpired as exc:
        events.append({'phase': name, 'status': 'timeout', 'timeout_seconds': timeout,
                       'stdout': sanitized(exc.stdout), 'stderr': sanitized(exc.stderr)})
        save_status(events, conclusion='BLOCKED_OR_FAILED')
        raise RuntimeError(f'{name} timed out after {timeout} seconds') from None
    event = {'phase': name, 'status': 'completed', 'exit_code': result.returncode,
             'duration_seconds': round(time.time() - started, 3),
             'stdout': sanitized(result.stdout) if capture else '',
             'stderr': sanitized(result.stderr) if capture else ''}
    events.append(event)
    save_status(events)
    if result.returncode != 0:
        raise RuntimeError(f'{name} failed with exit code {result.returncode}')
    return result


def main():
    # Use the OS temporary location explicitly; it is isolated and avoids the
    # managed workspace ACL that can deny runtime-created files.
    run_root = Path(tempfile.mkdtemp(prefix='medicalcrm-guarded-diagnostic-', dir=r'C:\Windows\Temp'))
    data = run_root / 'data'
    log = run_root / 'postgres.log'
    pwfile = run_root / 'password.txt'
    password = secrets.token_hex(32)
    pwfile.write_text(password, encoding='ascii')
    events = []
    results = {}
    instance_started = False
    env = os.environ.copy()
    env['PGPASSWORD'] = password
    env['PGCLIENTENCODING'] = 'UTF8'
    try:
        if port_in_use():
            raise RuntimeError('Port 55432 is already in use')
        run_phase('initdb', [str(PG / 'initdb.exe'), '--pgdata', str(data), '--username', 'compare_admin',
                             '--pwfile', str(pwfile), '--encoding', 'UTF8', '--auth-local', 'scram-sha-256',
                             '--auth-host', 'scram-sha-256'], env, 120, events)
        run_phase('pg_ctl_start', [str(PG / 'pg_ctl.exe'), '-D', str(data), '-l', str(log),
                                   '-o', '-p 55432 -h 127.0.0.1', 'start'], env, 60, events, capture=False)
        instance_started = True
        for _ in range(60):
            if port_in_use():
                break
            time.sleep(0.5)
        else:
            raise RuntimeError('Temporary PostgreSQL did not listen on 127.0.0.1:55432')

        suffix = secrets.token_hex(5)
        for mode in ('success', 'rollback'):
            database = f'crm_guarded_{mode}_{suffix}'
            run_phase(f'createdb_{mode}', [str(PG / 'createdb.exe'), '--no-password', '--host', '127.0.0.1',
                                           '--port', '55432', '--username', 'compare_admin', '--owner',
                                           'compare_admin', database], env, 60, events)
            run_phase(f'pg_restore_{mode}', [str(PG / 'pg_restore.exe'), '--exit-on-error', '--no-password',
                                             '--no-owner', '--no-privileges', '--host', '127.0.0.1', '--port',
                                             '55432', '--username', 'compare_admin', '--dbname', database,
                                             str(ARCHIVE)], env, 180, events)
            if mode == 'success':
                local_url = f'postgresql://compare_admin:{password}@127.0.0.1:55432/{database}'
                run_phase('build_revised_local_30_plan', [str(PYTHON), str(BUILDER), '--database-url', local_url],
                          env, 120, events)
                plan_sha256 = hashlib.sha256(REVISED_PREFLIGHT.read_bytes()).hexdigest()
                plan = json.loads(REVISED_PREFLIGHT.read_text(encoding='utf-8'))
                if plan.get('counts', {}).get('eligible') != 30:
                    raise RuntimeError('Revised local plan did not contain exactly 30 eligible rows')
            else:
                plan_sha256 = hashlib.sha256(REVISED_PREFLIGHT.read_bytes()).hexdigest()
                plan = json.loads(REVISED_PREFLIGHT.read_text(encoding='utf-8'))
            child_env = env.copy()
            child_env['LOCAL_COMPARE_DATABASE_URL'] = f'postgresql://compare_admin:{password}@127.0.0.1:55432/{database}'
            child_env['CONSOLIDATED_PREFLIGHT_JSON'] = str(REVISED_PREFLIGHT)
            child_env['CONSOLIDATED_PREFLIGHT_SHA256'] = plan_sha256
            child_env['CONSOLIDATED_APPLY_CONFIRMATION'] = plan['apply_confirmation']
            diagnostic = ROOT / f'reconciliation/consolidated-add-candidate-apply-verification/local-{mode}-diagnostic.jsonl'
            diagnostic.unlink(missing_ok=True)
            try:
                result = run_phase(f'guarded_apply_{mode}', [str(PYTHON), str(RUNNER), '--mode', mode,
                                                               '--diagnostic', str(diagnostic), '--preflight', str(REVISED_PREFLIGHT),
                                                               '--preflight-sha256', plan_sha256, '--confirmation', plan['apply_confirmation'],
                                                               '--expected-doctors', '25', '--expected-pharmacies', '5'], child_env, 180, events)
                results[mode] = {'status': 'passed', 'exit_code': result.returncode,
                                 'diagnostic': str(diagnostic)}
            except RuntimeError as exc:
                results[mode] = {'status': 'failed', 'error': str(exc), 'diagnostic': str(diagnostic)}

        REPORT.parent.mkdir(parents=True, exist_ok=True)
        report = {'artifact_type': 'local_postgres_guarded_apply_test', 'production_accessed': False,
                  'temporary_instance_only': True, 'results': results, 'events': events,
                  'conclusion': 'PASSED' if all(v['status'] == 'passed' for v in results.values()) else 'FAILED_OR_INCONCLUSIVE'}
        REPORT.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
        print(json.dumps({'conclusion': report['conclusion'], 'report': str(REPORT), 'results': results}, ensure_ascii=False))
    except Exception as exc:
        report = {'artifact_type': 'local_postgres_guarded_apply_test', 'production_accessed': False,
                  'temporary_instance_only': True, 'results': results, 'events': events,
                  'conclusion': 'BLOCKED_OR_FAILED', 'exception_type': type(exc).__name__,
                  'exception': str(exc), 'traceback': traceback.format_exc(limit=12)}
        REPORT.parent.mkdir(parents=True, exist_ok=True)
        REPORT.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
        print(json.dumps({'conclusion': report['conclusion'], 'report': str(REPORT),
                          'exception': str(exc)}, ensure_ascii=False))
        raise
    finally:
        if instance_started:
            subprocess.run([str(PG / 'pg_ctl.exe'), '-D', str(data), 'stop', '-m', 'fast'],
                           env=env, capture_output=True, text=True, timeout=60)
        if port_in_use():
            raise RuntimeError('Temporary PostgreSQL listener remained after cleanup')
        pwfile.unlink(missing_ok=True)
        shutil.rmtree(run_root, ignore_errors=False)


if __name__ == '__main__':
    main()

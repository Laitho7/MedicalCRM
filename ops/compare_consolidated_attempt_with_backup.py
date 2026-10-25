"""Compare the read-only attempt evidence with a fresh isolated local restore.

This workflow accepts only a localhost PostgreSQL admin URL. It never reads the
production URL, never connects to a remote host, and drops only the uniquely
generated temporary local database after comparison.
"""
from __future__ import annotations
import argparse, getpass, json, os, subprocess, uuid
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import unquote, urlparse
import psycopg2
from psycopg2 import sql

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_ARCHIVE = Path(r'C:\Users\laith\Documents\MedicalCRM-Backups\archives\MedicalCRM-20261025-121308.dump')
DEFAULT_MANIFEST = Path(r'C:\Users\laith\Documents\MedicalCRM-Backups\manifests\MedicalCRM-20261025-121308.dump.json')
DEFAULT_VERIFICATION = ROOT / 'reconciliation/consolidated-add-candidate-apply-verification/post-attempt-read-only.json'
DEFAULT_PREFLIGHT = ROOT / 'reconciliation/consolidated-add-candidate-preflight/consolidated-add-candidate-preflight.json'
PG_RESTORE = Path(r'C:\Program Files\PostgreSQL\18\bin\pg_restore.exe')

def digest(path):
    import hashlib
    h = hashlib.sha256()
    with Path(path).open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()

def validate_backup(archive, manifest_path):
    manifest = json.loads(Path(manifest_path).read_text(encoding='utf-8-sig'))
    stat = Path(archive).stat()
    age = datetime.now(timezone.utc).timestamp() - stat.st_mtime
    if (manifest.get('filename') != Path(archive).name or int(manifest.get('size_bytes', -1)) != stat.st_size
            or str(manifest.get('sha256', '')).lower() != digest(archive) or not 0 <= age <= 86400):
        raise ValueError('Archive/manifest filename, size, SHA-256, or freshness validation failed.')
    return manifest

def local_admin(url):
    parsed = urlparse(url)
    if parsed.scheme.lower() not in {'postgres', 'postgresql'} or parsed.hostname not in {'127.0.0.1', 'localhost', '::1'}:
        raise ValueError('Only a localhost PostgreSQL URL is accepted for restore.')
    database = unquote(parsed.path.lstrip('/')) or 'postgres'
    user = unquote(parsed.username or '')
    password = unquote(parsed.password or '')
    return parsed, database, user, password

def conninfo(parsed, database):
    host = parsed.hostname or '127.0.0.1'
    port = parsed.port or 5432
    return f"host={host} port={port} dbname={database} user={unquote(parsed.username or '')} sslmode=disable"

def create_database(parsed, admin_db, user, password):
    name = f'medicalcrm_compare_{uuid.uuid4().hex[:16]}'
    conn = psycopg2.connect(conninfo(parsed, admin_db), password=password or None)
    conn.autocommit = True
    try:
        with conn.cursor() as cursor:
            cursor.execute('SELECT 1 FROM pg_database WHERE datname=%s', (name,))
            if cursor.fetchone():
                raise RuntimeError('Generated comparison database unexpectedly already exists.')
            cursor.execute(sql.SQL('CREATE DATABASE {} OWNER {}').format(sql.Identifier(name), sql.Identifier(user)))
    finally:
        conn.close()
    return name

def drop_database(parsed, admin_db, password, name):
    conn = psycopg2.connect(conninfo(parsed, admin_db), password=password or None)
    conn.autocommit = True
    try:
        with conn.cursor() as cursor:
            cursor.execute(sql.SQL('DROP DATABASE IF EXISTS {} WITH (FORCE)').format(sql.Identifier(name)))
    finally:
        conn.close()

def current_snapshot(verifier):
    return verifier.get('snapshot', {})

def compare():
    parser = argparse.ArgumentParser()
    parser.add_argument('--archive', type=Path, default=DEFAULT_ARCHIVE)
    parser.add_argument('--manifest', type=Path, default=DEFAULT_MANIFEST)
    parser.add_argument('--verification', type=Path, default=DEFAULT_VERIFICATION)
    parser.add_argument('--preflight', type=Path, default=DEFAULT_PREFLIGHT)
    parser.add_argument('--pg-restore', type=Path, default=PG_RESTORE)
    args = parser.parse_args()
    manifest = validate_backup(args.archive, args.manifest)
    verifier = json.loads(args.verification.read_text(encoding='utf-8-sig'))
    preflight = json.loads(args.preflight.read_text(encoding='utf-8-sig'))
    if verifier.get('preflight_sha256') != preflight.get('preflight_sha256', ''):
        raise ValueError('Verifier/preflight hash mismatch.')
    approved = (preflight.get('eligible_new_doctors') or []) + (preflight.get('eligible_new_pharmacies') or [])
    if len(approved) != 43 or verifier.get('rows_checked') != 43:
        raise ValueError('The comparison scope is not exactly the approved 43 rows.')
    if verifier.get('baseline_available'):
        raise ValueError('This workflow expects the verifier without a synthesized baseline.')
    if not args.pg_restore.exists():
        raise FileNotFoundError(f'Local pg_restore was not found: {args.pg_restore}')
    parsed, admin_db, user, password = local_admin(getpass.getpass('LOCAL PostgreSQL admin URL (hidden; localhost only): '))
    database = create_database(parsed, admin_db, user, password)
    report = None
    try:
        env = os.environ.copy()
        if password:
            env['PGPASSWORD'] = password
        local_dsn = conninfo(parsed, database)
        subprocess.run([str(args.pg_restore), '--exit-on-error', '--no-owner', '--no-privileges', '--dbname', local_dsn, str(args.archive)], check=True, env=env)
        os.environ['DATABASE_URL'] = f'postgresql://{parsed.username}:{parsed.password or ""}@{parsed.hostname}:{parsed.port or 5432}/{database}'
        import sys
        sys.path.insert(0, str(ROOT / 'ops'))
        from apply_consolidated_add_candidates_guarded import configure
        configure(os.environ['DATABASE_URL'])
        from crm.consolidated_creation import MODELS, possible_match, protected_snapshot
        backup_snapshot = protected_snapshot()
        current_records = {row['review_row_id']: row for row in verifier['rows']}
        identity_rows = []
        possible_new = []
        for source in approved:
            model = MODELS[source['customer_type']]
            backup = list(model.objects.values('id', 'name', 'phone', 'address', 'area__name', 'rating', 'representative_id', 'area_id'))
            backup_matches = [r for r in backup if possible_match(source, r)]
            current = current_records[source['review_row_id']]
            current_ids = {item['id'] for item in current.get('possible_existing_records', [])}
            absent_ids = sorted(current_ids - {r['id'] for r in backup})
            if absent_ids:
                possible_new.append(source['review_row_id'])
            identity_rows.append({'review_row_id': source['review_row_id'], 'customer_type': source['customer_type'],
                                  'backup_identity_matches': backup_matches, 'current_verifier_possible_records': current.get('possible_existing_records', []),
                                  'current_candidate_ids_absent_from_backup': absent_ids,
                                  'classification': 'POSSIBLE_NEW_OR_CONCURRENT_RECORD' if absent_ids else ('PREEXISTING_CANDIDATE_IN_BACKUP' if current_ids else 'NO_CURRENT_CANDIDATE_EVIDENCE')})
        differences = []
        for key in sorted(set(backup_snapshot) | set(current_snapshot(verifier))):
            before = backup_snapshot.get(key, {'count': 0, 'sha256': None})
            current = current_snapshot(verifier).get(key, {'count': None, 'sha256': None})
            if before.get('count') != current.get('count') or before.get('sha256') != current.get('sha256'):
                differences.append({'model': key, 'backup': before, 'current_read_only_verifier': current,
                                    'interpretation': 'DIFFERENCE_REQUIRES_REVIEW; may be normal concurrent app activity and is not presumed corruption'})
        report = {'artifact_type': 'consolidated_attempt_backup_comparison', 'archive_manifest': manifest,
                  'scope_rows': 43, 'backup_database': database, 'temporary_database_dropped_after_report': True,
                  'identity_comparisons': identity_rows, 'possible_new_or_concurrent_records': possible_new,
                  'newly_committed_determinable': False,
                  'customer_and_operational_data_differences': differences,
                  'conclusion': 'UNCERTAIN_REQUIRES_REVIEW' if verifier.get('outcome') != 'CONFIRMED_UNCHANGED' else 'COMPARISON_COMPLETE',
                  'historical_baseline_synthesized': False,
                  'explanation': 'Current verifier has no genuine pre-attempt snapshot. IDs absent from the backup are possible new or concurrent records, not proof of a committed apply.'}
    finally:
        try:
            drop_database(parsed, admin_db, password, database)
        finally:
            os.environ.pop('DATABASE_URL', None)
    out = ROOT / 'reconciliation/consolidated-add-candidate-apply-verification/backup-comparison.json'
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(report, ensure_ascii=False, indent=2, default=str), encoding='utf-8')
    print(json.dumps({'conclusion': report['conclusion'], 'possible_new_or_concurrent_records': len(possible_new), 'differences': len(differences), 'report': str(out)}))

if __name__ == '__main__':
    compare()

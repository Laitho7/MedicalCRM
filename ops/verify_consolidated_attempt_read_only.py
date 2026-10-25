"""Exact approved 43-row verifier; no creation and no rollback assertions from absence alone."""
import argparse
import getpass
import hashlib
import json
from pathlib import Path
from consolidated_contract import ROOT, PREFLIGHT, APPROVED_SHA256, load_approved
from apply_consolidated_add_candidates_guarded import configure

def classify(snapshot, before, matches):
    if before is not None and snapshot == before and not matches:
        return 'CONFIRMED_UNCHANGED'
    return 'UNCERTAIN_REQUIRES_REVIEW'

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--preflight', type=Path, default=PREFLIGHT)
    parser.add_argument('--before-snapshot', type=Path, help='Only a genuine snapshot captured before this attempt')
    args = parser.parse_args()
    _, approved = load_approved(args.preflight)
    baseline = None
    if args.before_snapshot:
        baseline = json.loads(args.before_snapshot.read_text(encoding='utf-8-sig'))
        if baseline['preflight_sha256'] != APPROVED_SHA256:
            raise ValueError('Baseline belongs to another preflight')
    configure(getpass.getpass('PostgreSQL DATABASE_URL (hidden, read-only verification): '))
    from django.db import connection, transaction
    from crm.consolidated_creation import MODELS, possible_match, protected_snapshot
    results = []
    try:
        with transaction.atomic():
            with connection.cursor() as cursor:
                cursor.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY')
                cursor.execute('SHOW transaction_read_only')
                if cursor.fetchone()[0] != 'on':
                    raise RuntimeError('Read-only transaction was not enforced')
            for row in approved:
                candidates = []
                for live in MODELS[row['customer_type']].objects.values('id', 'name', 'phone', 'address', 'area__name', 'rating', 'representative_id', 'area_id'):
                    if possible_match(row, live):
                        candidates.append({'id': live['id'], 'rating': live['rating'],
                                           'frozen_references_match': live['representative_id'] == row['representative_id'] and live['area_id'] == row['area_id']})
                results.append({'review_row_id': row['review_row_id'], 'customer_type': row['customer_type'], 'possible_existing_records': candidates})
            current = protected_snapshot()
            transaction.set_rollback(True)
    finally:
        connection.close()
    found = any(r['possible_existing_records'] for r in results)
    result = {'preflight_sha256': APPROVED_SHA256, 'rows_checked': len(results), 'rows': results,
              'outcome': classify(current, baseline['snapshot'] if baseline else None, found),
              'baseline_available': baseline is not None, 'snapshot': current, 'production_read_only': True,
              'explanation': 'Absent candidate matches alone cannot prove rollback or preservation. No historical snapshot is synthesized. Sequence gaps do not prove committed inserts. Review before any retry.'}
    out = ROOT / 'reconciliation/consolidated-add-candidate-apply-verification/post-attempt-read-only.json'
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding='utf-8')
    print(json.dumps({'outcome': result['outcome'], 'rows_checked': len(results), 'report': str(out)}))

if __name__ == '__main__':
    main()

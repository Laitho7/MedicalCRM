"""Offline immutable approval contract; no database imports or connections."""
import hashlib
import json
from pathlib import Path

APPROVED_SHA256 = 'b22469e511dbf639327639ac347fb2916c435dc5883a0d2aa4272c1c28cba431'
ROOT = Path(__file__).resolve().parents[1]
PREFLIGHT = ROOT / 'reconciliation/consolidated-add-candidate-preflight/consolidated-add-candidate-preflight.json'

def load_approved(path=PREFLIGHT):
    raw = Path(path).read_bytes()
    if hashlib.sha256(raw).hexdigest() != APPROVED_SHA256:
        raise ValueError('Approved preflight hash changed; renewed review required.')
    data = json.loads(raw)
    rows = data['eligible_new_doctors'] + data['eligible_new_pharmacies']
    excluded = sum((data.get(k, []) for k in ('excluded_possible_existing', 'excluded_missing_required_fields', 'excluded_non_unique_reference', 'excluded_duplicate_source')), [])
    ids = {r['review_row_id'] for r in rows}
    excluded_ids = {r['review_row_id'] for r in excluded}
    if (len(rows) != 43 or len(ids) != 43 or len(excluded) != 20 or len(excluded_ids) != 20
        or ids & excluded_ids or ids & {'U0217', 'U0244', 'U0226'}
        or not {'U0217', 'U0244'} <= excluded_ids
        or sum(r['customer_type'] == 'doctor' for r in rows) != 27
        or sum(r['customer_type'] == 'pharmacy' for r in rows) != 16):
        raise ValueError('Approved scope/exclusions invalid.')
    for group in data.get('duplicate_source_candidates', []):
        selected = ids.intersection(group['review_row_ids'])
        if len(selected) > 1 or (group.get('action') == 'EXCLUDE_WHOLE_CONFLICTING_GROUP' and selected):
            raise ValueError('Duplicate-group exclusion violated.')
    return data, rows

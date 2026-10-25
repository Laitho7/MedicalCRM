"""Offline immutable approval contract; no database imports or connections."""
import hashlib
import json
from pathlib import Path

APPROVED_SHA256 = 'b22469e511dbf639327639ac347fb2916c435dc5883a0d2aa4272c1c28cba431'
ROOT = Path(__file__).resolve().parents[1]
PREFLIGHT = ROOT / 'reconciliation/consolidated-add-candidate-preflight/consolidated-add-candidate-preflight.json'
REVISED_PREFLIGHT = ROOT / 'reconciliation/consolidated-add-candidate-preflight/revised-local-30-preflight.json'
REVISED_APPROVED_SHA256 = 'c3d59c8e590e4f4f26d4b22c5cc58789122b1976d985765dcf0bd4bd160ba07d'
REVISED_CONFIRMATION = 'CREATE_EXACTLY_30_FINAL_ADD_CANDIDATES_APPROVED'

def load_approved(path=PREFLIGHT, expected_sha256=None):
    raw = Path(path).read_bytes()
    actual_sha256 = hashlib.sha256(raw).hexdigest()
    if expected_sha256 is None and Path(path).resolve() == PREFLIGHT.resolve():
        expected_sha256 = APPROVED_SHA256
    if expected_sha256 and actual_sha256 != expected_sha256.lower():
        raise ValueError('Approved preflight hash changed; renewed review required.')
    data = json.loads(raw)
    rows = data['eligible_new_doctors'] + data['eligible_new_pharmacies']
    excluded = sum((data.get(k, []) for k in (
        'excluded_possible_existing', 'excluded_missing_required_fields',
        'excluded_non_unique_reference', 'excluded_duplicate_source',
        'excluded_identity_guard_review')), [])
    ids = {r['review_row_id'] for r in rows}
    excluded_ids = {r['review_row_id'] for r in excluded}
    counts = data.get('counts') or {}
    if (len(rows) != len(ids)
        or len(excluded) != len(excluded_ids)
        or ids & excluded_ids
        or counts.get('eligible') != len(rows)
        or counts.get('eligible_doctors') != sum(r['customer_type'] == 'doctor' for r in rows)
        or counts.get('eligible_pharmacies') != sum(r['customer_type'] == 'pharmacy' for r in rows)
        or counts.get('eligible_doctors', 0) + counts.get('eligible_pharmacies', 0) != len(rows)):
        raise ValueError('Approved scope/exclusions invalid.')
    for row in rows:
        if type(row.get('representative_id')) is not int or type(row.get('area_id')) is not int:
            raise ValueError('Frozen representative_id and area_id required for every eligible row.')
        if not row.get('rating') or row.get('rating') != row.get('proposed_rating'):
            raise ValueError('Frozen rating required for every eligible row.')
    for group in data.get('duplicate_source_candidates', []):
        selected = ids.intersection(group['review_row_ids'])
        if len(selected) > 1 or (group.get('action') == 'EXCLUDE_WHOLE_CONFLICTING_GROUP' and selected):
            raise ValueError('Duplicate-group exclusion violated.')
    return data, rows

import json
import unittest
from pathlib import Path

class ConsolidatedScopeTests(unittest.TestCase):
    def test_representative_lookup_qualifies_id_and_preserves_read_only_gate(self):
        script = (Path(__file__).resolve().parents[1] / 'ops/consolidated_add_candidate_preflight.py').read_text(encoding='utf-8')
        self.assertIn('SELECT r.id,concat_ws', script)
        self.assertNotIn('SELECT id,concat_ws', script)
        self.assertIn("SET TRANSACTION READ ONLY", script)
        self.assertNotIn('INSERT INTO', script)
        self.assertNotIn('UPDATE ', script)
        self.assertNotIn('DELETE ', script)

    def test_approved_scope_is_63_and_excludes_u0226(self):
        p=Path(__file__).resolve().parents[1]/'reconciliation/rating-resolution/rating-resolution.json'
        rows=json.loads(p.read_text(encoding='utf-8'))['rows']
        proposed=[r for r in rows if r['group']!='RECLASSIFIED_EXISTING_MATCH']
        self.assertEqual(len(proposed),63)
        self.assertNotIn('U0226',[r['review_row_id'] for r in proposed])
        self.assertEqual(sum(r['group']=='UNRATED' for r in proposed),53)
        self.assertEqual(sum(r['group'] in {'EXPLICIT_SOURCE_RESOLVED','B_PLUS_MAPPED_TO_B'} for r in proposed),10)

    def test_duplicate_group_requires_conflict_exclusion_or_single_identical_retention(self):
        script = (Path(__file__).resolve().parents[1] / 'ops/consolidated_add_candidate_preflight.py').read_text(encoding='utf-8')
        self.assertIn('EXCLUDE_WHOLE_CONFLICTING_GROUP', script)
        self.assertIn('RETAIN_ONE_IDENTICAL_SOURCE_ROW', script)
        self.assertIn('excluded_duplicate_source', script)
        self.assertIn('duplicate_groups_definition', script)

    def test_apply_guard_requires_current_scope_and_exclusions(self):
        script = (Path(__file__).resolve().parents[1] / 'ops/apply_consolidated_add_candidates_guarded.py').read_text(encoding='utf-8')
        self.assertIn("len(eligible)!=43", script)
        self.assertIn("sum(r.get('customer_type')=='doctor' for r in eligible)!=27", script)
        self.assertIn("sum(r.get('customer_type')=='pharmacy' for r in eligible)!=16", script)
        self.assertIn("{'U0217','U0244'} & eligible_ids", script)
        self.assertIn("not {'U0217','U0244'} <= excluded_ids", script)
        self.assertIn('Post-commit existing-record snapshot changed', script)

if __name__=='__main__': unittest.main()

import json
import unittest
from pathlib import Path

class ConsolidatedScopeTests(unittest.TestCase):
    def test_approved_scope_is_63_and_excludes_u0226(self):
        p=Path(__file__).resolve().parents[1]/'reconciliation/rating-resolution/rating-resolution.json'
        rows=json.loads(p.read_text(encoding='utf-8'))['rows']
        proposed=[r for r in rows if r['group']!='RECLASSIFIED_EXISTING_MATCH']
        self.assertEqual(len(proposed),63)
        self.assertNotIn('U0226',[r['review_row_id'] for r in proposed])
        self.assertEqual(sum(r['group']=='UNRATED' for r in proposed),53)
        self.assertEqual(sum(r['group'] in {'EXPLICIT_SOURCE_RESOLVED','B_PLUS_MAPPED_TO_B'} for r in proposed),10)

if __name__=='__main__': unittest.main()

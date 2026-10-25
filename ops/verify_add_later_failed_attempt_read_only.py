"""Credential-gated read-only verifier for the failed add-later attempt."""
from __future__ import annotations
import getpass,json
from datetime import datetime,timezone
from pathlib import Path
from urllib.parse import urlparse
import psycopg2
ROOT=Path(__file__).resolve().parents[1]; PREF=ROOT/'reconciliation/add-later-preflight/add-later-preflight.json'; OUT=ROOT/'reconciliation/add-later-apply-verification'
def main():
 d=json.loads(PREF.read_text(encoding='utf-8-sig')); rows=(d.get('eligible_new_doctors') or [])+(d.get('eligible_new_pharmacies') or []); url=getpass.getpass('Production PostgreSQL DATABASE_URL (hidden): ').strip(); p=urlparse(url)
 if p.scheme.lower() not in {'postgres','postgresql'} or not p.hostname: raise SystemExit('Refused: PostgreSQL URL required.')
 conn=psycopg2.connect(url); conn.autocommit=False; found=[]
 try:
  with conn.cursor() as c:
   c.execute('SET TRANSACTION READ ONLY'); c.execute('SHOW transaction_read_only')
   if c.fetchone()[0]!='on': raise RuntimeError('Database did not confirm READ ONLY.')
   for r in rows:
    table='crm_doctor' if r['customer_type']=='doctor' else 'crm_pharmacy'
    c.execute(f'SELECT id,name FROM {table} WHERE name=%s',(r['source_name'],))
    found += [{'review_row_id':r['review_row_id'],'customer_type':r['customer_type'],'id':x[0],'name':x[1]} for x in c.fetchall()]
  conn.rollback(); conn.close()
 except Exception:
  try: conn.rollback(); conn.close()
  except Exception: pass
  raise
 OUT.mkdir(parents=True,exist_ok=True); payload={'artifact_type':'add_later_failed_attempt_read_only_verification','generated_at_utc':datetime.now(timezone.utc).replace(microsecond=0).isoformat(),'preflight_json':str(PREF.resolve()),'eligible_rows_checked':len(rows),'exact_name_records_found':found,'failed_attempt_created_zero_records':len(found)==0,'database':{'transaction':'READ ONLY','writes':False,'url_redacted':True},'safety':{'updates':False,'deletes':False,'merges':False,'reports_changed':False}}
 (OUT/'failed-attempt-read-only-verification.json').write_text(json.dumps(payload,ensure_ascii=False,indent=2)+'\n',encoding='utf8'); print(json.dumps({'eligible_rows_checked':len(rows),'exact_name_records_found':len(found),'failed_attempt_created_zero_records':len(found)==0},ensure_ascii=True))
if __name__=='__main__': main()

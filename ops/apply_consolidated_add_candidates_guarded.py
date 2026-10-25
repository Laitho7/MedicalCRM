"""Guarded atomic apply for only the frozen consolidated preflight eligible set."""
from __future__ import annotations
import getpass, hashlib, json, os, re
from datetime import datetime
from pathlib import Path
from urllib.parse import urlparse
import psycopg2

ROOT=Path(__file__).resolve().parents[1]; VALID={'A+','A','B','C','UNRATED'}
def sha(p): return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def manifest(p): return json.loads(Path(p).read_text(encoding='utf-8-sig'))
def norm(v): return ' '.join(re.sub(r'[^\w\u0600-\u06ff]+',' ',str(v or '').casefold().translate(str.maketrans({'أ':'ا','إ':'ا','آ':'ا','ى':'ي','ة':'ه'}))).split())
def phone(v): return re.sub(r'\D','',str(v or ''))
def snapshot(c, exclude_ids=()):
 c.execute("SELECT 'doctor',id,name,rating FROM crm_doctor UNION ALL SELECT 'pharmacy',id,name,rating FROM crm_pharmacy ORDER BY 1,2")
 excluded=set(exclude_ids); rows=[row for row in c.fetchall() if (row[0],row[1]) not in excluded]
 return hashlib.sha256(json.dumps(rows,ensure_ascii=False,separators=(',',':')).encode()).hexdigest()
def main():
 p=Path(os.environ.get('CONSOLIDATED_PREFLIGHT_JSON','reconciliation/consolidated-add-candidate-preflight/consolidated-add-candidate-preflight.json')); d=json.loads(p.read_text(encoding='utf-8')); c=d['counts']; eligible=(d.get('eligible_new_doctors') or [])+(d.get('eligible_new_pharmacies') or []); excluded=(d.get('excluded_possible_existing') or [])+(d.get('excluded_missing_required_fields') or [])+(d.get('excluded_non_unique_reference') or [])+(d.get('excluded_duplicate_source') or []); eligible_ids={r.get('review_row_id') for r in eligible}; excluded_ids={r.get('review_row_id') for r in excluded}
 if int(c.get('source_proposed_new',-1))!=63 or len(eligible)!=43 or len(eligible)!=int(c.get('eligible',-1)) or sum(r.get('customer_type')=='doctor' for r in eligible)!=27 or sum(r.get('customer_type')=='pharmacy' for r in eligible)!=16 or len(eligible)+len(excluded)!=63 or any(r.get('review_row_id')=='U0226' for r in eligible) or {'U0217','U0244'} & eligible_ids or not {'U0217','U0244'} <= excluded_ids: raise SystemExit('Refused: frozen consolidated preflight scope/counts/exclusions invalid.')
 if any(len(g.get('review_row_ids',[]))>1 and g.get('action')=='RETAIN_ONE_IDENTICAL_SOURCE_ROW' and g.get('retained_review_row_id') not in [r.get('review_row_id') for r in eligible] for g in d.get('duplicate_source_candidates',[])): raise SystemExit('Refused: duplicate group retained row is not eligible.')
 if os.environ.get('CONSOLIDATED_PREFLIGHT_SHA256','').lower()!=sha(p): raise SystemExit('Refused: preflight hash mismatch.')
 expected=f"CREATE_EXACTLY_{len(eligible)}_FINAL_ADD_CANDIDATES_APPROVED"
 if os.environ.get('CONSOLIDATED_APPLY_CONFIRMATION')!=expected: raise SystemExit('Refused: exact confirmation mismatch.')
 archive=Path(os.environ['CONSOLIDATED_BACKUP_ARCHIVE']); mf=Path(os.environ['CONSOLIDATED_BACKUP_MANIFEST']); m=manifest(mf)
 if m.get('filename')!=archive.name or int(m.get('size_bytes',-1))!=archive.stat().st_size or str(m.get('sha256','')).lower()!=sha(archive) or datetime.now().timestamp()-archive.stat().st_mtime>86400: raise SystemExit('Refused: backup archive/manifest invalid or stale.')
 url=os.environ.get('DATABASE_URL') or getpass.getpass('DATABASE_URL (hidden): '); q=urlparse(url)
 if q.scheme.lower() not in {'postgres','postgresql'}: raise SystemExit('Refused: PostgreSQL-only.')
 conn=psycopg2.connect(url); conn.set_session(isolation_level='SERIALIZABLE',autocommit=False); created=[]
 try:
  with conn.cursor() as cur:
   before=snapshot(cur); cur.execute('LOCK TABLE crm_doctor, crm_pharmacy IN SHARE MODE')
   cur.execute('SELECT id FROM crm_representative'); rep_ids={x[0] for x in cur.fetchall()}; cur.execute('SELECT id FROM crm_area'); area_ids={x[0] for x in cur.fetchall()}
   for s in eligible:
    if s.get('representative_id') not in rep_ids or s.get('area_id') not in area_ids or s.get('rating') not in VALID: raise RuntimeError(f'Frozen reference/rating invalid for {s.get("review_row_id")}')
    table='crm_doctor' if s['customer_type']=='doctor' else 'crm_pharmacy'; cur.execute(f'SELECT id,name,phone FROM {table}')
    for existing_id,name,live_phone in cur.fetchall():
     if norm(name)==norm(s.get('source_name')) or (phone(s.get('source_phone')) and phone(live_phone) and phone(s.get('source_phone'))[-9:]==phone(live_phone)[-9:]): raise RuntimeError(f'Live duplicate revalidation failed for {s["review_row_id"]}: {existing_id}')
    values=(s['source_name'],s['area_id'],s['representative_id'],s.get('source_address') or None,s.get('source_phone') or None,s.get('rating'))
    cur.execute(f"INSERT INTO {table} (name,area_id,representative_id,address,phone,rating,operational_status) VALUES (%s,%s,%s,%s,%s,%s,'ACTIVE') RETURNING id",values)
    created.append({'review_row_id':s['review_row_id'],'customer_type':s['customer_type'],'id':cur.fetchone()[0]})
   if len(created)!=len(eligible): raise RuntimeError('Created-count mismatch before commit')
   expected_existing=before
   created_keys={(x['customer_type'],x['id']) for x in created}
   if snapshot(cur, created_keys)!=before: raise RuntimeError('Existing-record snapshot changed before commit')
  conn.commit()
 except Exception: conn.rollback(); raise
 finally: conn.close()
 verify=psycopg2.connect(url); verify.set_session(readonly=True,autocommit=False)
 try:
  with verify.cursor() as cur:
   cur.execute('SET TRANSACTION READ ONLY')
   if snapshot(cur, {(x['customer_type'],x['id']) for x in created})!=expected_existing: raise RuntimeError('Post-commit existing-record snapshot changed')
 finally: verify.rollback(); verify.close()
 out=ROOT/'reconciliation/consolidated-add-candidate-apply-verification'; out.mkdir(parents=True,exist_ok=True); (out/'verification.json').write_text(json.dumps({'created':created,'counts':{'created':len(created),'doctors':sum(x['customer_type']=='doctor' for x in created),'pharmacies':sum(x['customer_type']=='pharmacy' for x in created)},'existing_snapshot_before':expected_existing,'safety':{'existing_records_altered':False,'deletions':False,'merges':False,'reports_changed':False}},ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
if __name__=='__main__': main()

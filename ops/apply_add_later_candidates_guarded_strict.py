"""Strict guarded atomic apply for exactly 41 doctors and 7 pharmacies."""
from __future__ import annotations
import hashlib,json,os,re,subprocess,unicodedata
from datetime import datetime
from pathlib import Path
from urllib.parse import urlparse
import psycopg2
ROOT=Path(__file__).resolve().parents[1]; PREF=ROOT/'reconciliation/add-later-preflight/add-later-preflight.json'; OUT=ROOT/'reconciliation/add-later-apply-verification'; MAP=str.maketrans({'أ':'ا','إ':'ا','آ':'ا','ٱ':'ا','ى':'ي','ة':'ه','ئ':'ي','ؤ':'و','ڤ':'ف'}); DIG=str.maketrans('٠١٢٣٤٥٦٧٨٩','0123456789')
def norm(v):
 s=unicodedata.normalize('NFKC',str(v or '')).casefold().translate(MAP); s=''.join(c for c in s if unicodedata.category(c) not in {'Mn','Cf'}); return ' '.join(re.sub(r'[^\w\u0600-\u06ff]+',' ',s).split())
def toks(v): return {x[2:] if x.startswith('ال') and len(x)>3 else x for x in norm(v).split() if x not in {'دكتور','د','صيدلية','صيدليه','pharmacy','doctor','dr'}}
def ns(a,b):
 x,y=toks(a),toks(b); return max((len(x&y)/len(x|y),len(x&y)/min(len(x),len(y))*.94) if x and y else (0,))
def ph(v): return re.sub(r'\D','',str(v or '').translate(DIG))
def digest(p): return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rows(c): return [dict(zip([d.name for d in c.description],r)) for r in c.fetchall()]
def live(c):
 out=[]
 for q in ["SELECT d.id,'doctor' customer_type,d.name,a.name area,d.address,d.phone FROM crm_doctor d LEFT JOIN crm_area a ON a.id=d.area_id","SELECT p.id,'pharmacy' customer_type,p.name,a.name area,p.address,p.phone FROM crm_pharmacy p LEFT JOIN crm_area a ON a.id=p.area_id"]:
  c.execute(q); out+=rows(c)
 return out
def match(s,x):
 a,b=ph(s.get('source_phone')),ph(x.get('phone')); phone=bool(a and b and (a[-9:]==b[-9:] or a[-7:]==b[-7:])); name=ns(s.get('source_name'),x.get('name')); addr=ns(s.get('source_address'),x.get('address')); area=ns(s.get('source_area'),x.get('area')); return phone or name>=.90 or (name>=.75 and (addr>=.70 or area>=.85))
def main():
 d=json.loads(PREF.read_text(encoding='utf8')); eligible=d.get('eligible_new_doctors',[])+d.get('eligible_new_pharmacies',[])
 if len(eligible)!=48 or len(d.get('eligible_new_doctors',[]))!=41 or len(d.get('eligible_new_pharmacies',[]))!=7: raise SystemExit('Refused: scope is not exactly 41 doctors and 7 pharmacies.')
 if d.get('excluded_possible_existing') or d.get('excluded_missing_required_fields'): raise SystemExit('Refused: exclusions or missing fields are present.')
 if os.getenv('ADD_LATER_PREFLIGHT_SHA256','').lower()!=digest(PREF): raise SystemExit('Refused: preflight hash mismatch.')
 if os.getenv('ADD_LATER_CONFIRMATION')!='CREATE_EXACTLY_48_APPROVED_NEW_CUSTOMERS': raise SystemExit('Refused: confirmation mismatch.')
 arc=Path(os.environ['ADD_LATER_BACKUP_ARCHIVE']); man=Path(os.environ['ADD_LATER_BACKUP_MANIFEST']); m=json.loads(man.read_text(encoding='utf8'))
 if m.get('filename')!=arc.name or int(m.get('size_bytes',-1))!=arc.stat().st_size or str(m.get('sha256','')).lower()!=digest(arc) or (datetime.now().timestamp()-arc.stat().st_mtime)>86400: raise SystemExit('Refused: backup archive/manifest is invalid or stale.')
 url=os.environ['ADD_LATER_DATABASE_URL']; p=urlparse(url)
 if p.scheme.lower() not in {'postgres','postgresql'} or not p.hostname: raise SystemExit('Refused: PostgreSQL URL required.')
 conn=psycopg2.connect(url); conn.set_session(isolation_level='SERIALIZABLE',autocommit=False); created=[]
 try:
  with conn.cursor() as c:
   c.execute('LOCK TABLE crm_doctor, crm_pharmacy IN SHARE MODE'); existing=live(c)
   for s in eligible:
    if any(x['customer_type']==s['customer_type'] and match(s,x) for x in existing): raise RuntimeError(f'Refused: live possible match for {s["review_row_id"]}')
   for s in eligible:
    c.execute("SELECT r.id FROM crm_representative r JOIN auth_user u ON u.id=r.user_id WHERE lower(trim(concat_ws(' ',u.first_name,u.last_name)))=lower(trim(%s)) LIMIT 2",(s['representative_name'],)); reps=c.fetchall(); c.execute('SELECT id FROM crm_area WHERE lower(trim(name))=lower(trim(%s)) LIMIT 2',(s['source_area'],)); areas=c.fetchall()
    if len(reps)!=1 or len(areas)!=1: raise RuntimeError(f'Refused: non-unique representative/area for {s["review_row_id"]}')
    v=(s['source_name'],areas[0][0],reps[0][0],s.get('source_address','') or '',s.get('source_phone','') or None)
    if s['customer_type']=='doctor': c.execute("INSERT INTO crm_doctor (name,area_id,representative_id,address,phone,operational_status) VALUES (%s,%s,%s,%s,%s,'active') RETURNING id",v); new_id=c.fetchone()[0]
    else: c.execute("INSERT INTO crm_pharmacy (name,area_id,representative_id,address,phone,operational_status) VALUES (%s,%s,%s,%s,%s,'active') RETURNING id",v); new_id=c.fetchone()[0]
    created.append({'review_row_id':s['review_row_id'],'customer_type':s['customer_type'],'id':new_id})
  conn.commit()
 except Exception: conn.rollback(); raise
 finally: conn.close()
 if len(created)!=48 or sum(x['customer_type']=='doctor' for x in created)!=41 or sum(x['customer_type']=='pharmacy' for x in created)!=7: raise RuntimeError('Post-commit verification failed.')
 OUT.mkdir(parents=True,exist_ok=True); (OUT/'add-later-apply-verification.json').write_text(json.dumps({'artifact_type':'add_later_atomic_apply_verification','created':created,'counts':{'created':48,'doctors':41,'pharmacies':7,'existing_ids_altered':0},'preflight_sha256':digest(PREF),'safety':{'deletions':False,'updates':False,'merges':False,'reports_changed':False,'operational_data_changed':False}},ensure_ascii=False,indent=2)+'\n',encoding='utf8'); subprocess.run(['node',str(ROOT/'ops'/'build_add_later_apply_verification_workbook.mjs')],cwd=ROOT,check=True)
if __name__=='__main__': main()

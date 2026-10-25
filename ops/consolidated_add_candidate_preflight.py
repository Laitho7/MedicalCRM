"""Read-only post-migration preflight for the approved 63 proposed new records."""
from __future__ import annotations
import getpass, hashlib, json, re, unicodedata
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlparse
import psycopg2

ROOT=Path(__file__).resolve().parents[1]; PLAN=ROOT/'reconciliation/rating-resolution/rating-resolution.json'; OUT=ROOT/'reconciliation/consolidated-add-candidate-preflight'; VALID={'A+','A','B','C','UNRATED'}
def norm(v):
 s=unicodedata.normalize('NFKC',str(v or '')).casefold().translate(str.maketrans({'أ':'ا','إ':'ا','آ':'ا','ى':'ي','ة':'ه'})); s=re.sub(r'[ًٌٍَُِّْـ]','',s); return ' '.join(re.sub(r'[^\w\u0600-\u06ff]+',' ',s).split())
def phone(v): return re.sub(r'\D','',str(v or ''))
def score(a,b):
 name=norm(a.get('source_name'))==norm(b.get('name')); ph=bool(phone(a.get('source_phone')) and phone(b.get('phone')) and phone(a.get('source_phone'))[-9:]==phone(b.get('phone'))[-9:]); addr=bool(set(norm(a.get('source_address')).split()) & set(norm(b.get('address')).split())); area=norm(a.get('source_area'))==norm(b.get('area')); return name,ph,addr,area
def main():
 plan=json.loads(PLAN.read_text(encoding='utf-8')); src=[r for r in plan['rows'] if r['group']!='RECLASSIFIED_EXISTING_MATCH'];
 if len(src)!=63 or any(r['review_row_id']=='U0226' for r in src): raise SystemExit('Refused: approved 63-row scope or U0226 exclusion is invalid.')
 url=getpass.getpass('Production PostgreSQL DATABASE_URL (hidden): '); p=urlparse(url)
 if p.scheme.lower() not in {'postgres','postgresql'}: raise SystemExit('Refused: PostgreSQL-only.')
 conn=psycopg2.connect(url); conn.set_session(readonly=True,autocommit=False)
 try:
  with conn.cursor() as c:
   c.execute('SET TRANSACTION READ ONLY')
   live=[]
   for typ,table in [('doctor','crm_doctor'),('pharmacy','crm_pharmacy')]:
    c.execute(f"SELECT x.id,x.name,x.phone,x.address,a.name,r.id,concat_ws(' ',u.first_name,u.last_name) FROM {table} x LEFT JOIN crm_area a ON a.id=x.area_id LEFT JOIN crm_representative r ON r.id=x.representative_id LEFT JOIN auth_user u ON u.id=r.user_id")
    live += [{'id':r[0],'customer_type':typ,'name':r[1],'phone':r[2],'address':r[3],'area':r[4],'representative_id':r[5],'representative':r[6]} for r in c.fetchall()]
   c.execute("SELECT r.id,concat_ws(' ',u.first_name,u.last_name) FROM crm_representative r LEFT JOIN auth_user u ON u.id=r.user_id"); reps=c.fetchall(); c.execute('SELECT a.id,a.name FROM crm_area a'); areas=c.fetchall()
  eligible=[]; excluded=[]; nonunique=[]; missing=[]
  for r in src:
   rating=r.get('proposed_rating'); rm=[x for x in reps if norm(x[1])==norm(r.get('source_representative'))]; am=[x for x in areas if norm(x[1])==norm(r.get('source_area'))]
   if not rating in VALID or not r.get('source_name') or not r.get('source_representative') or not r.get('source_area'):
    missing.append({**r,'reason':'missing or invalid frozen creation field'}); continue
   if len(rm)!=1 or len(am)!=1:
    nonunique.append({**r,'reason':'representative or area is missing/non-unique','representative_matches':rm,'area_matches':am}); continue
   candidates=[]
   for x in live:
    if x['customer_type']!=r['customer_type']: continue
    name,ph,addr,area=score(r,x)
    if ph or name and (addr or area): candidates.append({'existing_id':x['id'],'name':x['name'],'area':x['area'],'representative':x['representative'],'phone_match':ph,'address_match':addr,'area_match':area})
   if candidates: excluded.append({**r,'reason':'possible live existing match','candidates':candidates[:5]})
   else: eligible.append({**r,'representative_id':rm[0][0],'area_id':am[0][0],'rating':rating,'frozen_creation_fields':{'customer_type':r['customer_type'],'name':r['source_name'],'representative_id':rm[0][0],'area_id':am[0][0],'rating':rating,'phone':r.get('source_phone',''),'address':r.get('source_address',''),'specialty':r.get('source_specialty','')}})
  keys=defaultdict(list)
  for r in src: keys[(r['customer_type'],norm(r['source_name']),phone(r.get('source_phone'))[-9:])].append(r['review_row_id'])
  dup=[{'key':str(k),'review_row_ids':v} for k,v in keys.items() if len(v)>1]
  payload={'artifact_type':'consolidated_add_candidate_read_only_preflight','scope_rows':63,'excluded_review_row_ids':['U0226'],'eligible_new_doctors':[x for x in eligible if x['customer_type']=='doctor'],'eligible_new_pharmacies':[x for x in eligible if x['customer_type']=='pharmacy'],'excluded_possible_existing':excluded,'excluded_missing_required_fields':missing,'excluded_non_unique_reference':nonunique,'duplicate_source_candidates':dup,'counts':{'source_proposed_new':63,'eligible':len(eligible),'eligible_doctors':sum(x['customer_type']=='doctor' for x in eligible),'eligible_pharmacies':sum(x['customer_type']=='pharmacy' for x in eligible),'excluded_possible_existing':len(excluded),'excluded_missing_required_fields':len(missing),'excluded_non_unique_reference':len(nonunique),'duplicate_groups':len(dup)},'read_only':True,'writes':False,'generated_at_utc':datetime.now(timezone.utc).replace(microsecond=0).isoformat()}
  OUT.mkdir(parents=True,exist_ok=True); (OUT/'consolidated-add-candidate-preflight.json').write_text(json.dumps(payload,ensure_ascii=False,indent=2,default=str)+'\n',encoding='utf-8'); print(json.dumps({'counts':payload['counts'],'output':str((OUT/'consolidated-add-candidate-preflight.json').resolve())},ensure_ascii=False))
 finally: conn.rollback(); conn.close()
if __name__=='__main__': main()

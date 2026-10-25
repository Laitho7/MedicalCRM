"""Read-only production preflight for exactly the 64 ADD_LATER candidates."""
from __future__ import annotations
import getpass, hashlib, json, re, subprocess, sys, unicodedata
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlparse
import psycopg2

ROOT=Path(__file__).resolve().parents[1]; OUT=ROOT/'reconciliation/add-later-preflight'
AUTO=ROOT/'reconciliation/auto-reconciliation/auto-reconciliation.json'; DEEP=ROOT/'reconciliation/deep-auto-reconciliation/deep-auto-reconciliation.json'
MAP=str.maketrans({'أ':'ا','إ':'ا','آ':'ا','ٱ':'ا','ى':'ي','ة':'ه','ئ':'ي','ؤ':'و','ڤ':'ف'}); DIG=str.maketrans('٠١٢٣٤٥٦٧٨٩','0123456789')
DROP={'دكتور','د','دكتوره','صيدليه','صيدلية','pharmacy','doctor','dr','السيد','السيده','مستوصف','مركز','عياده','عيادة','ال'}
def norm(v):
 s=unicodedata.normalize('NFKC',str(v or '')).casefold().translate(MAP); s=''.join(c for c in s if unicodedata.category(c) not in {'Mn','Cf'}); s=re.sub(r'[^\w\u0600-\u06ff]+',' ',s); return ' '.join(s.split())
def toks(v):
 o=[]
 for t in norm(v).split():
  if t in DROP: continue
  if t.startswith('ال') and len(t)>3:t=t[2:]
  o.append(t)
 return set(o)
def phone(v): return re.sub(r'\D','',str(v or '').translate(DIG))
def pstrong(a,b):
 x,y=phone(a),phone(b); return bool(x and y and (x[-9:]==y[-9:] or x[-7:]==y[-7:]))
def tscore(a,b):
 x,y=toks(a),toks(b)
 if not x or not y:return 0
 return max(len(x&y)/len(x|y),len(x&y)/min(len(x),len(y))*.94)
def atscore(a,b): return tscore(a,b)
VALID_RATINGS={'A+','A','B','C'}
def normalize_rating(value):
 raw=str(value or '').strip().upper().replace('＋','+')
 return raw if raw in VALID_RATINGS else None
def unique_reference_matches(value, references):
 return [x for x in references if norm(x.get('name'))==norm(value)]
def url():
 v=getpass.getpass('Production PostgreSQL DATABASE_URL (hidden): ').strip(); p=urlparse(v)
 if p.scheme.lower() not in {'postgres','postgresql'} or not p.hostname: raise SystemExit('Refused: PostgreSQL DATABASE_URL required.')
 return v
def add_rows():
 rows=[]
 for p in [AUTO,DEEP]:
  d=json.loads(p.read_text(encoding='utf8')); rows += [r for r in d.get('rows',[]) if r.get('automatic_classification')=='ADD_LATER_CANDIDATE']
 if len(rows)!=64: raise SystemExit(f'Refused: expected exactly 64 ADD_LATER_CANDIDATE rows, found {len(rows)}.')
 return rows
def fetch(conn):
 out=[]; references={'representatives':[],'areas':[]}
 sqls=[("doctor",'''SELECT d.id,'doctor' customer_type,d.name,a.name area,d.area_id,d.address,d.phone,d.specialty,r.id representative_id,concat_ws(' ',u.first_name,u.last_name) representative FROM crm_doctor d LEFT JOIN crm_area a ON a.id=d.area_id LEFT JOIN crm_representative r ON r.id=d.representative_id LEFT JOIN auth_user u ON u.id=r.user_id'''),("pharmacy",'''SELECT p.id,'pharmacy' customer_type,p.name,a.name area,p.area_id,p.address,p.phone,p.pharmacist_name specialty,r.id representative_id,concat_ws(' ',u.first_name,u.last_name) representative FROM crm_pharmacy p LEFT JOIN crm_area a ON a.id=p.area_id LEFT JOIN crm_representative r ON r.id=p.representative_id LEFT JOIN auth_user u ON u.id=r.user_id''')]
 with conn.cursor() as cur:
  for typ,sql in sqls:
   cur.execute(sql); cols=[x.name for x in cur.description]
   out += [dict(zip(cols,row)) for row in cur.fetchall()]
  cur.execute("SELECT r.id,concat_ws(' ',u.first_name,u.last_name) name FROM crm_representative r LEFT JOIN auth_user u ON u.id=r.user_id")
  references['representatives']=[dict(zip([x.name for x in cur.description],row)) for row in cur.fetchall()]
  cur.execute('SELECT id,name FROM crm_area')
  references['areas']=[dict(zip([x.name for x in cur.description],row)) for row in cur.fetchall()]
 return out,references
def main():
 src=add_rows(); OUT.mkdir(parents=True,exist_ok=True); conn=psycopg2.connect(url()); conn.autocommit=False
 try:
  with conn.cursor() as cur: cur.execute('SET TRANSACTION READ ONLY'); cur.execute('SHOW transaction_read_only'); assert cur.fetchone()[0]=='on'
  live,references=fetch(conn); conn.rollback(); conn.close()
 except Exception as e:
  try: conn.rollback(); conn.close()
  except Exception: pass
  print(f'Preflight failed: {type(e).__name__}: sanitized.',file=sys.stderr); return 2
 bytype=defaultdict(list)
 for x in live: bytype[x['customer_type']].append(x)
 eligible=[]; ex=[]; missing=[]; nonunique=[]
 for r in src:
  required={k:r.get(k,'') for k in ['customer_type','source_name','representative_name','source_area']}; missing_fields=[k for k,v in required.items() if not str(v or '').strip()]
  rating=normalize_rating(r.get('rating_classification'))
  if not rating: missing_fields.append('rating_classification')
  if missing_fields:
   reason='rating_classification is missing or invalid; expected one of A+, A, B, C; received '+repr(r.get('rating_classification','')) if not rating else 'other required field is missing'
   missing.append({**r,'missing_required_fields':missing_fields,'missing_required_reasons':[reason]}); continue
  rep_matches=unique_reference_matches(r.get('representative_name'),references['representatives'])
  area_matches=unique_reference_matches(r.get('source_area'),references['areas'])
  if len(rep_matches)!=1 or len(area_matches)!=1:
   nonunique.append({**r,'exclusion_reason':'representative or area is missing/non-unique in live production','representative_matches':rep_matches,'area_matches':area_matches}); continue
  cands=[]
  for x in bytype[r['customer_type']]:
   ns=tscore(r.get('source_name'),x.get('name')); ps=pstrong(r.get('source_phone'),x.get('phone')); ads=atscore(r.get('source_address'),x.get('address')); areas=tscore(r.get('source_area'),x.get('area')); rs=tscore(r.get('representative_name'),x.get('representative'))
   if ps or ns>=.90 or (ns>=.75 and (ads>=.70 or areas>=.85)): cands.append({'existing_id':x['id'],'name':x['name'],'area':x.get('area',''),'representative':x.get('representative',''),'name_similarity':round(ns,3),'phone_match':pstrong(r.get('source_phone'),x.get('phone')),'address_similarity':round(ads,3),'area_similarity':round(areas,3),'representative_similarity':round(rs,3),'reason':'strong normalized identity, phone, or name plus address/area evidence'})
  if cands: ex.append({**r,'exclusion_reason':'possible existing production match','possible_existing_candidates':sorted(cands,key=lambda c:(-c['name_similarity'],-c['address_similarity'],-c['area_similarity']))[:5]}); continue
  eligible.append({**r,'rating':rating,'representative_id':rep_matches[0]['id'],'area_id':area_matches[0]['id'],'exact_creation_preview':{'customer_type':r['customer_type'],'name':r.get('source_name',''),'representative':r.get('representative_name',''),'representative_id':rep_matches[0]['id'],'area':r.get('source_area',''),'area_id':area_matches[0]['id'],'rating':rating,'phone':r.get('source_phone','') or '','address':r.get('source_address','') or '','specialty':r.get('source_specialty','') or ''},'proposed_action':'CREATE_ONLY_AFTER_FRESH_APPLY_CONFIRMATION'})
 groups=defaultdict(list)
 for r in src:
  key=(r['customer_type'],norm(r.get('source_name')),phone(r.get('source_phone'))[-9:] or norm(r.get('source_area')))
  groups[key].append(r['review_row_id'])
 dup=[{'duplicate_key':str(k),'review_row_ids':v,'row_count':len(v)} for k,v in groups.items() if len(v)>1]
 payload={'artifact_type':'add_later_production_read_only_preflight','generated_at_utc':datetime.now(timezone.utc).replace(microsecond=0).isoformat(),'source_files':[str(AUTO.resolve()),str(DEEP.resolve())],'scope_rows':64,'eligible_new_doctors':[r for r in eligible if r['customer_type']=='doctor'],'eligible_new_pharmacies':[r for r in eligible if r['customer_type']=='pharmacy'],'excluded_possible_existing':ex,'excluded_missing_required_fields':missing,'excluded_non_unique_reference':nonunique,'duplicate_source_candidates':dup,'counts':{'source_add_later':64,'eligible':len(eligible),'eligible_doctors':sum(r['customer_type']=='doctor' for r in eligible),'eligible_pharmacies':sum(r['customer_type']=='pharmacy' for r in eligible),'excluded_possible_existing':len(ex),'excluded_missing_required_fields':len(missing),'excluded_non_unique_reference':len(nonunique),'duplicate_groups':len(dup)},'production':{'read_only_transaction':True,'writes':False,'rollback':True},'safety':{'existing_records_changed':False,'operational_data_changed':False,'deletions':False,'copy_rating_status_clinic_hours_relationships_reports_gifts_notes':False,'never_delete_linked_record':True},'apply_gate':{'prepared_only':True,'must_verify_fresh_backup':True,'must_confirm_exact_preflight_hash':True,'must_recheck_source_hash':True,'must_verify_after_apply':True}}
 (OUT/'add-later-preflight.json').write_text(json.dumps(payload,ensure_ascii=False,indent=2,default=str)+'\n',encoding='utf8'); subprocess.run(['node',str(ROOT/'ops'/'build_add_later_preflight_workbook.mjs')],cwd=ROOT,check=True); print(json.dumps({'counts':payload['counts'],'json':str((OUT/'add-later-preflight.json').resolve())},ensure_ascii=True)); return 0
if __name__=='__main__': raise SystemExit(main())

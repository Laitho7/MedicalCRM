"""Local-only audit of rating-like source columns for the 64 ADD_LATER rows."""
from __future__ import annotations
import json,re,unicodedata,subprocess
from collections import Counter,defaultdict
from pathlib import Path
from openpyxl import load_workbook

ROOT=Path(__file__).resolve().parents[1]; OUT=ROOT/'reconciliation/rating-source-audit'; AUTO=ROOT/'reconciliation/auto-reconciliation/auto-reconciliation.json'; DEEP=ROOT/'reconciliation/deep-auto-reconciliation/deep-auto-reconciliation.json'
FILES={'Alaa alashkar 2026-8.xlsx','Alaa sleman 2026-8.xlsx','majd 2026-8.xlsx',"Ghaida'a 2026-8.xlsx",'lynn 2026-8.xlsx','Rama 2026-8.xlsx','Rand 2026-8.xlsx'}
MAP=str.maketrans({'أ':'ا','إ':'ا','آ':'ا','ٱ':'ا','ى':'ي','ة':'ه','ئ':'ي','ؤ':'و'})
KEYWORDS={'rating','rate','grade','classification','class','category','tier','importance','priority','level','rating_classification','تصنيف','تقييم','فئه','فئة','طبقه','طبقة','مستوي','مستوى','اهميه','اهمية','اولوية','اولوية','درجه','درجة'}
UNKNOWN={'','x','unknown','n/a','na','غير معروف','مجهول','لا يوجد','none','-','—'}
def norm(v):
 s=unicodedata.normalize('NFKC',str(v or '')).casefold().translate(MAP); s=re.sub(r'[^\w\u0600-\u06ff+]+',' ',s); return ' '.join(s.split())
def rating(v):
 x=norm(v).replace(' ','').upper().replace('＋','+')
 return x if x in {'A+','A','B','C'} else None
def rating_like(header):
 h=norm(header)
 return any(k in h for k in KEYWORDS)
def load_add_rows():
 out=[]
 for path in [AUTO,DEEP]:
  d=json.loads(path.read_text(encoding='utf8'))
  out += [r for r in d.get('rows',[]) if r.get('automatic_classification')=='ADD_LATER_CANDIDATE']
 if len(out)!=64: raise ValueError(f'Expected 64 ADD_LATER rows, found {len(out)}')
 return out
def main():
 rows=load_add_rows(); results=[]; header_stats=defaultdict(lambda:{'rows':0,'nonempty':0,'valid':0,'unknown':0,'unrelated':0,'values':Counter()})
 for source in rows:
  if source['source_file'] not in FILES: raise ValueError(f"Unexpected source file: {source['source_file']}")
  wb=load_workbook(ROOT/'doctor-workbooks'/source['source_file'],read_only=True,data_only=True); ws=wb[source['source_sheet']]
  vals=list(ws.iter_rows(min_row=source['source_row'],max_row=source['source_row'],values_only=True))[0]; headers=list(ws.iter_rows(min_row=1,max_row=1,values_only=True))[0]
  candidates=[]
  for i,(h,v) in enumerate(zip(headers,vals),start=1):
   if h is None or v is None or not str(v).strip() or not rating_like(h): continue
   raw=str(v).strip(); mapped=rating(raw); n=norm(raw); kind='VALID_EXPLICIT_RATING' if mapped else 'X_OR_UNKNOWN' if n in UNKNOWN else 'UNRELATED_CLASSIFICATION'
   item={'column_index':i,'header':str(h),'raw_value':raw,'normalized_value':n,'classification':kind,'safe_rating':mapped or ''}; candidates.append(item)
   st=header_stats[str(h)]; st['rows']+=1; st['nonempty']+=1; st['values'][raw]+=1; st['valid']+=kind=='VALID_EXPLICIT_RATING'; st['unknown']+=kind=='X_OR_UNKNOWN'; st['unrelated']+=kind=='UNRELATED_CLASSIFICATION'
  wb.close()
  cats={x['classification'] for x in candidates}; valid_values={x['safe_rating'] for x in candidates if x['safe_rating']}; overall='CONFLICTING_EXPLICIT_RATINGS' if len(valid_values)>1 else 'EXPLICIT_SAFE_RATING' if 'VALID_EXPLICIT_RATING' in cats else 'X_OR_UNKNOWN' if 'X_OR_UNKNOWN' in cats else 'UNRELATED_CLASSIFICATION' if 'UNRELATED_CLASSIFICATION' in cats else 'NO_RATING_LIKE_SOURCE_VALUE'
  results.append({'review_row_id':source['review_row_id'],'source_file':source['source_file'],'source_sheet':source['source_sheet'],'source_row':source['source_row'],'customer_type':source['customer_type'],'source_name':source['source_name'],'original_rating_classification':source.get('rating_classification',''),'overall_rating_source_status':overall,'rating_like_columns':candidates,'all_nonempty_source_columns':source.get('full_source_row_context','')})
 mappings=[]
 for h,st in sorted(header_stats.items(),key=lambda kv:(-kv[1]['valid'],-kv[1]['nonempty'],kv[0])):
  mappings.append({'original_header':h,'proposed_canonical_field':'rating_classification' if st['valid'] or any(k in norm(h) for k in {'rating','تقييم','تصنيف','درجة','درجه'}) else 'review_only_classification','row_count':st['rows'],'nonempty_count':st['nonempty'],'valid_explicit_count':st['valid'],'x_unknown_count':st['unknown'],'unrelated_count':st['unrelated'],'observed_values':dict(st['values']),'evidence':'Header is rating/classification/category/tier/importance-like; only A+, A, B, C are safely mappable ratings.'})
 counts=Counter(r['overall_rating_source_status'] for r in results); payload={'artifact_type':'add_later_rating_source_audit','read_only':True,'production_access':False,'writes':False,'source_reports':[str(AUTO.resolve()),str(DEEP.resolve())],'source_workbooks':sorted(str((ROOT/'doctor-workbooks'/x).resolve()) for x in FILES),'input_rows':64,'counts':dict(counts),'rows':results,'proposed_parser_header_mappings':mappings,'method':{'valid_ratings':['A+','A','B','C'],'invalid_or_unknown':['X','unknown','blank and similar markers'],'non_inference':'No rating was inferred from specialty, notes, activity, status, or unrelated fields.'}}
 OUT.mkdir(parents=True,exist_ok=True); (OUT/'rating-source-audit.json').write_text(json.dumps(payload,ensure_ascii=False,indent=2,default=str)+'\n',encoding='utf8'); subprocess.run(['node',str(ROOT/'ops'/'build_rating_source_audit_workbook.mjs')],cwd=ROOT,check=True); print(json.dumps({'counts':dict(counts),'json':str((OUT/'rating-source-audit.json').resolve())},ensure_ascii=True))
if __name__=='__main__': main()

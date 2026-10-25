"""Local-only Arabic report for the duplicate source group in the consolidated preflight."""
import json
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
PREF=ROOT/'reconciliation/consolidated-add-candidate-preflight/consolidated-add-candidate-preflight.json'
PLAN=ROOT/'reconciliation/rating-resolution/rating-resolution.json'
OUT=ROOT/'reconciliation/consolidated-add-candidate-preflight'
def main():
    pre=json.loads(PREF.read_text(encoding='utf-8')); plan={r['review_row_id']:r for r in json.loads(PLAN.read_text(encoding='utf-8'))['rows']}
    groups=pre.get('duplicate_source_candidates',[])
    if len(groups)!=1: raise SystemExit(f'Expected exactly one duplicate group, found {len(groups)}')
    group=groups[0]; rows=[plan[i] for i in group['review_row_ids']]
    fields=['customer_type','source_name','source_representative','source_area','source_phone','source_address','proposed_rating','source_specialty','source_file','source_sheet','source_row']
    meaningful=['customer_type','source_name','source_representative','source_area','source_phone','source_address','proposed_rating','source_specialty']
    signatures={tuple(str(r.get(f,'')).strip().casefold() for f in meaningful) for r in rows}
    identical=len(signatures)==1
    differing=[f for f in meaningful if len({str(r.get(f,'')).strip().casefold() for r in rows})>1]
    payload={'artifact_type':'consolidated_duplicate_source_group_report','read_only':True,'production_access':False,'group':group,'rows':[{f:r.get(f,'') for f in fields} for r in rows],'meaningful_fields_identical':identical,'differing_meaningful_fields':differing,'recommendation':'RETAIN_EXACTLY_ONE_SOURCE_ROW' if identical else 'EXCLUDE_WHOLE_GROUP','recommendation_reason':'All creation fields are identical.' if identical else 'Meaningful creation fields conflict; do not create either row.','fields_compared':meaningful}
    OUT.mkdir(parents=True,exist_ok=True); (OUT/'duplicate-group-ar.json').write_text(json.dumps(payload,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    labels={'customer_type':'النوع','source_name':'الاسم','source_representative':'المندوب','source_area':'المنطقة','source_phone':'الهاتف','source_address':'العنوان','proposed_rating':'التصنيف','source_specialty':'الاختصاص','source_file':'الملف','source_sheet':'الورقة','source_row':'صف المصدر'}
    lines=['تقرير مجموعة الصفوف المكررة','',f"عدد الصفوف: {len(rows)}",f"النتيجة: {'تطابق تام في حقول الإنشاء' if identical else 'اختلاف في حقول ذات معنى'}",f"التوصية: {'الاحتفاظ بصف مصدر واحد فقط' if identical else 'استبعاد المجموعة كاملة وعدم إنشاء أي سجل'}",'']
    for r in rows:
        lines.append(f"المعرف: {r['review_row_id']}")
        for f in fields: lines.append(f"{labels[f]}: {r.get(f,'')}")
        lines.append('')
    if not identical:
        lines.append('الحقول المختلفة فعلياً: ' + ', '.join(differing))
        lines.append('الحقول المختلفة: المنطقة و/أو العنوان و/أو الهاتف/التصنيف/الاختصاص حسب المقارنة؛ لا يوجد قرار آمن لدمج الصفين.')
    (OUT/'duplicate-group-ar.txt').write_text('\n'.join(lines)+'\n',encoding='utf-8')
    print(json.dumps({'rows':len(rows),'identical':identical,'recommendation':payload['recommendation']},ensure_ascii=False))
if __name__=='__main__': main()

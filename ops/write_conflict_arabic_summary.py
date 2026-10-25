import json
from pathlib import Path

root = Path(__file__).resolve().parents[1]
payload = json.loads((root / 'reconciliation/rating-resolution/rating-resolution.json').read_text(encoding='utf-8'))
row = next(x for x in payload['rows'] if x['source_status'] == 'CONFLICTING_EXPLICIT_RATINGS')
lines = [
    '\u062a\u0642\u0631\u064a\u0631 \u062a\u0639\u0627\u0631\u0636 \u0627\u0644\u062a\u0635\u0646\u064a\u0641', '',
    '\u0647\u0630\u0647 \u0627\u0644\u062d\u0627\u0644\u0629 \u0645\u0633\u062a\u0628\u0639\u062f\u0629 \u0648\u0644\u0645 \u064a\u062a\u0645 \u0627\u0633\u062a\u0646\u062a\u0627\u062c \u062d\u0644 \u0644\u0647\u0627.',
    f"\u0627\u0644\u0645\u0639\u0631\u0641: {row['review_row_id']}", f"\u0627\u0644\u0645\u0644\u0641: {row['source_file']}",
    f"\u0627\u0644\u0648\u0631\u0642\u0629: {row['source_sheet']}", f"\u0627\u0644\u0635\u0641: {row['source_row']}",
    f"\u0627\u0644\u0646\u0648\u0639: {row['customer_type']}", f"\u0627\u0644\u0627\u0633\u0645: {row['source_name']}",
    f"\u0627\u0644\u0645\u0646\u062f\u0648\u0628: {row['source_representative']}", f"\u0627\u0644\u0645\u0646\u0637\u0642\u0629: {row['source_area']}",
    '\u0627\u0644\u0623\u062f\u0644\u0629 \u0627\u0644\u062e\u0627\u0645:'
]
for item in row['evidence']:
    lines.append(f"- \u0627\u0644\u0639\u0645\u0648\u062f: {item.get('header')} | \u0627\u0644\u0642\u064a\u0645\u0629: {item.get('raw_value')} | \u0627\u0644\u062a\u0635\u0646\u064a\u0641: {item.get('classification')}")
lines.append('\u0627\u0644\u0645\u0631\u0634\u062d\u0648\u0646 \u0627\u0644\u0633\u0627\u0628\u0642\u0648\u0646:')
for candidate in row['existing_candidates']:
    lines.append(f"- ID {candidate.get('existing_id')} | \u0627\u0644\u0627\u0633\u0645 {candidate.get('name')} | \u0627\u0644\u0645\u0646\u062f\u0648\u0628 {candidate.get('representative_name')} | \u0627\u0644\u0645\u0646\u0637\u0642\u0629 {candidate.get('area')} | \u0627\u0644\u062f\u0644\u064a\u0644 {candidate.get('evidence')}")
lines.append('\u0627\u0644\u0642\u0631\u0627\u0631: \u0644\u0627 \u064a\u0648\u062c\u062f \u062a\u0635\u0646\u064a\u0641 \u0645\u0642\u062a\u0631\u062d\u061b \u064a\u0644\u0632\u0645 \u0642\u0631\u0627\u0631 \u0644\u0627\u062d\u0642.')
(root / 'reconciliation/rating-resolution/conflicting-rating-summary-ar.txt').write_text('\n'.join(lines) + '\n', encoding='utf-8')

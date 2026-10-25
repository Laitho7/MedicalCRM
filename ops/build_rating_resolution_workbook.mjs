import fs from 'node:fs/promises';
import { SpreadsheetFile, Workbook } from '@oai/artifact-tool';
const dir='C:/Users/laith/Desktop/MedicalCRM/reconciliation/rating-resolution';
const d=JSON.parse(await fs.readFile(`${dir}/rating-resolution.json`,'utf8'));
const w=Workbook.create();
const sheets=['Summary','Explicit/source-resolved','B+ mapped to B','UNRATED','Reclassified existing','Still unresolved'];
const sh=Object.fromEntries(sheets.map(n=>[n,w.worksheets.add(n)]));
const head={fill:'#1F4E78',font:{name:'Arial',size:10,bold:true,color:'#FFFFFF'},wrapText:true}; const font={name:'Arial',size:10,color:'#1F2937'};
sh.Summary.getRange('A1:B1').values=[['Local rating-resolution plan','']];
sh.Summary.getRange('A3:B10').values=[['Group','Count'],['All candidates',d.input_rows],['Explicit/source-resolved',d.counts.EXPLICIT_SOURCE_RESOLVED||0],['B+ mapped to B',d.counts.B_PLUS_MAPPED_TO_B||0],['UNRATED',d.counts.UNRATED||0],['Reclassified existing',d.counts.RECLASSIFIED_EXISTING_MATCH||0],['Still unresolved/conflicting',d.counts.STILL_UNRESOLVED_CONFLICTING||0],['Production reads / writes','Not run / none']];
sh.Summary.getRange('A3:B3').format=head; sh.Summary.getRange('A12:B15').values=[['Rule','Result'],['B+','Mapped to B'],['X/unknown','Mapped to UNRATED (غير مقيّم)'],['No source rating','Pending separate read-only identity/rating resolver']]; sh.Summary.getRange('A12:B12').format=head; sh.Summary.getRange('A1:B15').format.font=font; sh.Summary.getRange('A:A').format.columnWidth=34; sh.Summary.getRange('B:B').format.columnWidth=72; sh.Summary.showGridLines=false;
const cols=['Review row ID','Source file','Sheet','Row','Type','Source name','Group','Proposed rating','Source status','Evidence','Reason','Approved override','Approved existing match','Production resolution'];
function write(sheet, rows){ sheet.showGridLines=false; sheet.getRangeByIndexes(0,0,1,cols.length).values=[cols]; if(rows.length) sheet.getRangeByIndexes(1,0,rows.length,cols.length).values=rows.map(r=>[r.review_row_id,r.source_file,r.source_sheet,r.source_row,r.customer_type,r.source_name,r.group,r.proposed_rating,r.source_status,(r.evidence||[]).map(x=>`${x.header}: ${x.raw_value}`).join(' | '),r.reason,JSON.stringify(r.approved_override||{}),JSON.stringify(r.approved_existing_match||{}),r.production_resolution]); const n=Math.max(1,rows.length+1); sheet.getRangeByIndexes(0,0,n,cols.length).format.font=font; sheet.getRangeByIndexes(0,0,1,cols.length).format=head; sheet.getRangeByIndexes(0,0,n,cols.length).format.wrapText=true; sheet.freezePanes.freezeRows(1); sheet.getRangeByIndexes(0,0,n,cols.length).format.autofitColumns(); }
write(sh['Explicit/source-resolved'], d.rows.filter(r=>r.group==='EXPLICIT_SOURCE_RESOLVED'));
write(sh['B+ mapped to B'], d.rows.filter(r=>r.group==='B_PLUS_MAPPED_TO_B'));
write(sh.UNRATED, d.rows.filter(r=>r.group==='UNRATED'));
write(sh['Reclassified existing'], d.rows.filter(r=>r.group==='RECLASSIFIED_EXISTING_MATCH'));
write(sh['Still unresolved'], d.rows.filter(r=>r.group==='STILL_UNRESOLVED_CONFLICTING'));
w.recalculate(); await fs.mkdir(`${dir}/previews`,{recursive:true});
for(const n of sheets){const p=await w.render({sheetName:n,range:n==='Summary'?'A1:B15':'A1:L20',scale:1,format:'png'}); await fs.writeFile(`${dir}/previews/${n.replace(/[^A-Za-z0-9]+/g,'_')}.png`,new Uint8Array(await p.arrayBuffer()));}
const i=await w.inspect({kind:'sheet,table',maxChars:8000,tableMaxRows:5,tableMaxCols:12}); await fs.writeFile(`${dir}/rating-resolution.xlsx.inspect.ndjson`,i.ndjson??String(i),'utf8');
const out=await SpreadsheetFile.exportXlsx(w); await out.save(`${dir}/rating-resolution.xlsx`); console.log(JSON.stringify({xlsx:`${dir}/rating-resolution.xlsx`,counts:d.counts}));

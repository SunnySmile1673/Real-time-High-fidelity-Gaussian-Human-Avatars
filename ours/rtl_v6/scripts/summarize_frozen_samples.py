from pathlib import Path
import json,hashlib
R=Path(__file__).resolve().parents[1]
captures={};provenance={}
original_captures={}
for p in (R/'build/candidate-v4').rglob('sample_errors.json'):
 rec=json.loads((p.parent/'run.json').read_text(encoding='utf-8'))
 if not rec.get('functional_passed') or rec.get('backpressure_seed') or rec.get('cancel_restart'):continue
 data=json.loads(p.read_text(encoding='utf-8'));group=data['group']
 for row in data['samples']:
  key=(group,row['pixel_index'])
  if key in captures:assert captures[key]['DUT_RGBA']==row['DUT_RGBA'],key
  captures[key]=row;provenance[key]=str(p)
 original_path=p.parent/'original_golden_errors.json'
 if original_path.exists():
  for row in json.loads(original_path.read_text(encoding='utf-8'))['samples']:original_captures[(group,row['pixel_index'])]=row
out=[]
for policy in ['development_frozen96.json','ordinary_holdout_v7_192.json']:
 path=R/'verification'/policy;pol=json.loads(path.read_text(encoding='utf-8'))
 for group,g in pol['groups'].items():
  ids=g['pixel_ids'];rows=[captures[(group,i)] for i in ids if (group,i) in captures]
  channels={}
  if rows:
   for k,n in enumerate(['R','G','B','Alpha']):
    vals=[r['relative_error_RGBA'][k] for r in rows if r['relative_error_RGBA'][k] is not None]
    channels[n]={'mean_relative_error':sum(vals)/len(vals) if vals else None,'max_absolute_error':max(r['absolute_error_RGBA'][k] for r in rows),'max_relative_error':max(vals) if vals else None,'worst_pixel':max(rows,key=lambda r:r['relative_error_RGBA'][k] or 0)['pixel_index']}
  out.append({'policy':policy,'policy_sha256':hashlib.sha256(path.read_bytes()).hexdigest(),'group':group,'expected':len(ids),'captured':len(rows),'channels':channels,'passed':len(rows)==len(ids) and all(c['mean_relative_error'] is None or c['mean_relative_error']<=.025 for c in channels.values()),'samples':rows})
(R/'reports/fixed384_frozen_summary.json').write_text(json.dumps(out,indent=2))
original_out=[]
for item in out:
 policy=json.loads((R/'verification'/item['policy']).read_text(encoding='utf-8'));ids=policy['groups'][item['group']]['pixel_ids']
 rows=[original_captures[(item['group'],i)] for i in ids if (item['group'],i) in original_captures]
 entry={k:v for k,v in item.items() if k not in ['channels','samples','passed','captured']};entry['captured']=len(rows);entry['channels']={};entry['samples']=rows
 if rows:
  for k,n in enumerate(['R','G','B','Alpha']):
   vals=[r['relative_error_RGBA'][k] for r in rows if r['relative_error_RGBA'][k] is not None]
   entry['channels'][n]={'mean_relative_error':sum(vals)/len(vals) if vals else None,'max_absolute_error':max(r['absolute_error_RGBA'][k] for r in rows),'max_relative_error':max(vals) if vals else None,'worst_pixel':max(rows,key=lambda r:r['relative_error_RGBA'][k] or 0)['pixel_index']}
 entry['passed']=len(rows)==len(ids) and all(c['mean_relative_error'] is None or c['mean_relative_error']<=.025 for c in entry['channels'].values());original_out.append(entry)
(R/'reports/original_golden_frozen_summary.json').write_text(json.dumps(original_out,indent=2))
print('Frozen sample sets:',[(x['group'],x['policy'],x['captured'],x['expected'],x['passed']) for x in out])

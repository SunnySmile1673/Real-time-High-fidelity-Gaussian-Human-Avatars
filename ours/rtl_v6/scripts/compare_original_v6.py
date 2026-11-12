from pathlib import Path
import json,struct,hashlib,collections
import numpy as np
R=Path(__file__).resolve().parents[1];summary=[]
frozen=json.loads((R/'reports_v6/v5_before.json').read_text())
for p in (R/'build/candidate-v6').rglob('run.json'):
 rec=json.loads(p.read_text(encoding='utf8'))
 if not rec.get('functional_passed'):continue
 if rec['selected_design_sha256']!=json.loads((R/'source_manifest.json').read_text())['files']:continue
 d=p.parent;ref=R/'verification/reference'/(rec['group']+'_image.npz');rows=[]
 assert hashlib.sha256(ref.read_bytes()).hexdigest()==frozen[ref.relative_to(R).as_posix()], 'Original Golden changed'
 case=json.loads((d/'executed_case.json').read_text(encoding='utf8'));expected=[s['pixel_index'] for s in case['samples']]
 with np.load(ref) as z:
  rgb_raw=z['rgb_raw'];alpha=z['alpha']
  for line in (d/'actual_samples.txt').read_text().splitlines():
   idx,bits,_=line.split();idx=int(idx);y,x=divmod(idx,1500)
   actual=struct.unpack('<4e',int(bits,16).to_bytes(8,'little'));gold=[float(v) for v in rgb_raw[y,x]]+[float(alpha[y,x])]
   ae=[abs(a-b) for a,b in zip(actual,gold)];re=[a/abs(b) if b!=0 else None for a,b in zip(ae,gold)]
   rows.append(dict(pixel_index=idx,DUT_RGBA=actual,Golden_RGBA=gold,absolute_error_RGBA=ae,relative_error_RGBA=re))
 assert collections.Counter(x['pixel_index'] for x in rows)==collections.Counter(expected)
 stats={}
 for k,n in enumerate(['R','G','B','Alpha']):
  rel=[x['relative_error_RGBA'][k] for x in rows if x['relative_error_RGBA'][k] is not None]
  stats[n]=dict(mean_relative_error=sum(rel)/len(rel) if rel else None,max_relative_error=max(rel) if rel else None,max_absolute_error=max(x['absolute_error_RGBA'][k] for x in rows),worst_pixel=max(rows,key=lambda x:x['relative_error_RGBA'][k] or 0)['pixel_index'],zero_reference_nonzero_DUT=sum(x['Golden_RGBA'][k]==0 and x['DUT_RGBA'][k]!=0 for x in rows))
 data=dict(group=rec['group'],ordinary_policy=rec.get('ordinary_policy'),sample_count=len(rows),fixed_reference_passed=rec.get('numerical_sample_gate_passed'),run_directory=str(d),backpressure=rec['backpressure_seed'],cancel=rec['cancel_restart'],reference_sha256=hashlib.sha256(ref.read_bytes()).hexdigest(),capture_sha256=hashlib.sha256((d/'actual_samples.txt').read_bytes()).hexdigest(),threshold=.025,epsilon=None,channels=stats,samples=rows)
 data['passed']=all((x['mean_relative_error'] is None or x['mean_relative_error']<=.025) and x['zero_reference_nonzero_DUT']==0 for x in stats.values())
 (d/'original_golden_errors.json').write_text(json.dumps(data,indent=2));summary.append({k:v for k,v in data.items() if k!='samples'})
(R/'reports/original_golden_summary_v6.json').write_text(json.dumps(summary,indent=2));print('Original Golden cases',len(summary),'passed',sum(x['passed'] for x in summary))

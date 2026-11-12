"""Portable external vendor/GLS scoreboard; references stay in this package."""
from pathlib import Path
import argparse,subprocess,sys,json,re,hashlib
import numpy as np
R=Path(__file__).resolve().parents[1]
ap=argparse.ArgumentParser();ap.add_argument('--stage',type=Path,required=True);ap.add_argument('--simulation-log',type=Path,required=True);ap.add_argument('--timing',action='store_true');a=ap.parse_args()
log=a.simulation_log.read_text(errors='replace')
assert re.search(r'(?m)^(?:# )?PASS (?:CASE_CHAIN real10 confirmed all configured outputs|EXTERNAL_CASE all configured pixels)',log),'Missing functional completion marker'
assert not re.search(r'(?m)^(?:# )?(?:FAIL|ERROR)\b|\*\* (?:Error|Fatal):',log),'Simulation protocol/compiler failure'
timing_lines=[line for line in log.splitlines() if re.search(r'timing violation|\$(?:setup|hold|setuphold|recovery|recrem|width)\(',line,re.I)]
if a.timing:assert not timing_lines,'Timing checks require review; no timing PASS with unexplained violations'
case=json.loads((a.stage/'executed_case.json').read_text(encoding='utf-8'))
case['reference']=str((R/'verification/fixed384_reference'/f"{case['group']}.npz").resolve())
rebased=a.stage/'executed_case_rebased.json';rebased.write_text(json.dumps(case,ensure_ascii=False,indent=2),encoding='utf-8')
capture=a.stage/'actual_samples.txt'
p=subprocess.run([sys.executable,str(R/'verification/scripts/compare_cases.py'),'--case',str(rebased),'--capture',str(capture)])
fixed=json.loads((a.stage/'sample_errors.json').read_text(encoding='utf-8'))
(a.stage/'fixed384_errors.json').write_text(json.dumps(fixed,indent=2),encoding='utf-8')
ref=R/'verification/reference'/f"{case['group']}_image.npz"
provenance=json.loads((R/'verification/reference/manifest.json').read_text(encoding='utf-8'))
expected=next(x['sha256'] for x in provenance if x['group']==case['group'])
assert hashlib.sha256(ref.read_bytes()).hexdigest()==expected
rows=[]
with np.load(ref) as z:
 rgb=z['rgb_raw'];alpha=z['alpha']
 for row in fixed['samples']:
  i=row['pixel_index'];y,x=divmod(i,1500);target=[float(v) for v in rgb[y,x]]+[float(alpha[y,x])]
  actual=row['DUT_RGBA'];ae=[abs(v-g) for v,g in zip(actual,target)]
  rows.append(dict(pixel_index=i,x=x,y=y,DUT_RGBA=actual,Golden_RGBA=target,absolute_error_RGBA=ae,relative_error_RGBA=[v/abs(g) if g!=0 else None for v,g in zip(ae,target)]))
channels={}
for k,n in enumerate(['R','G','B','Alpha']):
 values=[r['relative_error_RGBA'][k] for r in rows if r['relative_error_RGBA'][k] is not None]
 channels[n]={'mean_absolute_error':sum(r['absolute_error_RGBA'][k] for r in rows)/len(rows),'max_absolute_error':max(r['absolute_error_RGBA'][k] for r in rows),'mean_relative_error':sum(values)/len(values) if values else None,'max_relative_error':max(values) if values else None,'zero_reference_count':sum(r['Golden_RGBA'][k]==0 for r in rows),'zero_reference_nonzero_DUT':sum(r['Golden_RGBA'][k]==0 and r['DUT_RGBA'][k]!=0 for r in rows),'worst_pixel':max(rows,key=lambda r:r['relative_error_RGBA'][k] or 0)['pixel_index']}
out={'group':case['group'],'reference_sha256':expected,'epsilon':None,'channels':channels,'samples':rows,'fixed384_passed':fixed['numerical_sample_gate_passed'],'timing_log_review_requested':a.timing,'timing_lines':timing_lines,'original_2_5_percent_comparison_passed':all(v['mean_relative_error'] is None or v['mean_relative_error']<=.025 for v in channels.values())}
(a.stage/'original_golden_errors.json').write_text(json.dumps(out,indent=2),encoding='utf-8')
print('External protocol/captures checked; fixed384:',fixed['numerical_sample_gate_passed'],'original55 (separate 2.5% comparison):',out['original_2_5_percent_comparison_passed'])
sys.exit(p.returncode)

from pathlib import Path
import json,time,sys,subprocess,re
r=Path(__file__).resolve().parents[1]
last=None
while True:
 source=json.loads((r/'source_manifest.json').read_text())['files'];cases={}
 for p in sorted((r/'build/candidate-v6').rglob('run.json')):
  try:d=json.loads(p.read_text())
  except (ValueError,OSError):continue
  if d.get('selected_design_sha256')!=source:continue
  key=(d['group'],d.get('ordinary_policy'),d.get('backpressure_seed'),d['cancel_restart']);cases[key]=(p,d)
 complete=sum(d.get('functional_passed') is not None for p,d in cases.values())
 if complete!=last:print('Completed current-source system cases',complete,'/14',flush=True);last=complete
 if len(cases)==14 and complete==14:break
 time.sleep(20)
for name in ['compare_original_v6.py','compare_latency_v6.py','verify_v5_v6.py','summarize_v6.py']:
 print('Running',name,flush=True);subprocess.run([sys.executable,str(r/'scripts'/name)],cwd=r,check=True)
summary=json.loads((r/'reports_v6/regression_summary.json').read_text())
if not all(x['compile'] and x['functional'] and x['existing_numerical_gate'] and x['original_golden_passed'] for x in summary):
 print('VALIDATION_FAILURE_REQUIRES_INVESTIGATION',flush=True);sys.exit(1)
subprocess.run([sys.executable,str(r/'scripts/package_v6.py')],cwd=r,check=True)
print('FINAL_PACKAGE_AND_REGRESSION_COMPLETE',flush=True)

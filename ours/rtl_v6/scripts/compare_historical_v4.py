from pathlib import Path
import json,re,struct
R=Path(__file__).resolve().parents[1];B=R.parent/'SkeGS_RTL_final_v4_sram_r01';m=json.loads((R/'source_manifest.json').read_text())
def key(x):return (x['group'],x.get('ordinary_policy'),x.get('backpressure_seed'),x.get('cancel_restart'))
def collect(root,final=False):
 d={}
 for p in sorted(root.rglob('run.json')):
  x=json.loads(p.read_text(encoding='utf8'))
  if x.get('functional_passed') and (not final or x['selected_design_sha256']==m['files']):d[key(x)]=p.parent
 return d
def samples(p):return {int(i):bits for i,bits,_ in (s.split() for s in (p/'actual_samples.txt').read_text().splitlines())}
def cycles(p):
 s=(p/'step_3.log').read_text(errors='replace');v=re.search(r'PASS CASE_CHAIN.*cycles=\s*(\d+)',s);return int(v.group(1)) if v else None
base=collect(B/'build/candidate-v4');new=collect(R/'build/candidate-v5',True);rows=[]
for k,p in new.items():
 if k not in base:continue
 q=base[k];a,b=cycles(p),cycles(q)
 rows.append({'key':k,'DUT_output_bits_same_as_historical_v4':samples(p)==samples(q),'v5_cycles':a,'historical_v4_cycles':b,'cycle_change':a-b if a is not None and b is not None else None,'v5_directory':str(p),'v4_directory':str(q)})
(R/'reports/historical_v4_comparison.json').write_text(json.dumps({'scope':'supplement only; historical v4 is not fresh v5 evidence or original Golden','cases':rows},indent=2));print('Compared',len(rows),'cases')

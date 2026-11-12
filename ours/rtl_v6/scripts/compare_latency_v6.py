from pathlib import Path
import json,re
r=Path(__file__).resolve().parents[1];source=json.loads((r/'source_manifest.json').read_text())['files'];base=json.loads((r/'reports_v6/v5_latency_reference.json').read_text());result={}
for p in sorted((r/'build/candidate-v6').rglob('run.json')):
 d=json.loads(p.read_text())
 if d.get('selected_design_sha256')!=source or not d.get('all_requested_steps_passed'):continue
 label='cancel' if d['cancel_restart'] else 'backpressure' if d['backpressure_seed'] else 'holdout' if d.get('ordinary_policy') else 'development';key=d['group']+'/'+label
 perf=dict(re.findall(r'PERF (\w+)=(\d+)',(p.parent/'performance.txt').read_text()))
 cycles=int(perf['total_cycles']);old=base.get(key,{}).get('total_cycles')
 result[key]={'v6_cycles':cycles,'v5_cycles':old,'delta_cycles':cycles-old if old is not None else None}
(r/'reports_v6/latency_comparison.json').write_text(json.dumps(result,indent=2));print(result)

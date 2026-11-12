from pathlib import Path
import json,re
r=Path(__file__).resolve().parents[1];v5=r.parent/'SkeGS_RTL_final_v5';frozen=json.loads((r/'reports_v6/v5_before.json').read_text());rows={}
for p in sorted((v5/'build/candidate-v5').rglob('run.json')):
 d=json.loads(p.read_text())
 if not d.get('all_requested_steps_passed'):continue
 if not all(frozen.get(n)==h for n,h in d['selected_design_sha256'].items()):continue
 label='cancel' if d['cancel_restart'] else 'backpressure' if d['backpressure_seed'] else 'holdout' if d.get('ordinary_policy') else 'development'
 q=p.parent/'performance.txt'
 if not q.exists():continue
 perf=dict(re.findall(r'PERF (\w+)=(\d+)',q.read_text()))
 rows[d['group']+'/'+label]={'source':str(p.relative_to(v5)),'total_cycles':int(perf['total_cycles']),'samples':int(perf['captured_samples'])}
(r/'reports_v6/v5_latency_reference.json').write_text(json.dumps(rows,indent=2));print(rows)

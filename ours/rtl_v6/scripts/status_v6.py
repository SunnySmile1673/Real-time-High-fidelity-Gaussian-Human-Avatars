from pathlib import Path
import json
r=Path(__file__).resolve().parents[1];m=json.loads((r/'source_manifest.json').read_text())['files'];counts={};latest={}
for p in (r/'build/candidate-v6').rglob('run.json'):
 d=json.loads(p.read_text());
 if d.get('selected_design_sha256')!=m:continue
 key=(d['group'],d.get('ordinary_policy'),d.get('backpressure_seed'),d.get('cancel_restart'))
 latest[key]=(p,d)
for k,(p,d) in latest.items():
 log=p.parent/'step_3.log';lines=log.read_text(errors='replace').splitlines() if log.exists() else []
 progress=[s for s in lines if 'PROGRESS cycle=' in s]
 print(k,'compiled',d['compilation_passed'],'functional',d['functional_passed'],'numeric',d['numerical_sample_gate_passed'],progress[-1] if progress else '')

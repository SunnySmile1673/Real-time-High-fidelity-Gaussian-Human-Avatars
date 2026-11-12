from pathlib import Path
import json,hashlib
r=Path(__file__).resolve().parents[1]
a=json.loads((r/'reports_v6/v5_before.json').read_text());b={p.relative_to(r.parent/'SkeGS_RTL_final_v5').as_posix():hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted((r.parent/'SkeGS_RTL_final_v5').rglob('*')) if p.is_file()}
assert a==b,'v5 changed'
(r/'reports_v6/v5_after.json').write_text(json.dumps(b,indent=2))
(r/'reports_v6/baseline_unchanged.json').write_text(json.dumps({'unchanged':True,'file_count':len(a),'added':[],'removed':[],'modified':[]},indent=2));print('PASS v5 unchanged',len(a),'files')

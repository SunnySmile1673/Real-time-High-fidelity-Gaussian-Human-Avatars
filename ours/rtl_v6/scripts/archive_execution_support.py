"""Keep generated fixture support in the package, independent of system TEMP."""
from pathlib import Path
import json,hashlib,shutil
R=Path(__file__).resolve().parents[1];rows=[]
for design in ['baseline-v3','candidate-v4']:
 for p in (R/'build'/design).rglob('run.json'):
  x=json.loads(p.read_text(encoding='utf-8'));temp=Path(x['temporary_workspace']);out=p.parent/'execution_support';out.mkdir(exist_ok=True)
  snapshot=json.loads((p.parent/'executed_manifest.json').read_text(encoding='utf-8'))
  files={}
  for src in list(temp.glob('*.vh'))+[temp/n for n in ['sample_ids.hex','sample_refs.hex','frame_bases.hex']]:
   if not src.exists():continue
   h=hashlib.sha256(src.read_bytes()).hexdigest();assert h==snapshot['files'][src.name],src
   shutil.copy2(src,out/src.name);files[src.name]=h
  rows.append({'run':str(p.parent),'support_sha256':files,'base_inputs':f"verification/cases/{x['group']}",'source':'fresh executed snapshot; generated support copied without alteration'})
(R/'reports/execution_support_archive.json').write_text(json.dumps(rows,indent=2),encoding='utf-8')
print('Archived execution support for',len(rows),'fresh runs')

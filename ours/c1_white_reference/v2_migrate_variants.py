from pathlib import Path
import json,shutil,hashlib
r=Path('/tmp/v2_eval_20261101');old=r/'white_jacket';a40=r/'white_jacket_a40'
assert old.is_dir() and not a40.exists()
assert json.loads((old/'protocol.json').read_text())['profile']=='medium_a40'
assert hashlib.sha256((r/'white_jacket_a128_student.pt').read_bytes()).hexdigest()=='5eb6d291cf5ab9d56785993191bb74e469a7b3ad8a741757565f8a88a28d0c7e'
old.rename(a40)
shutil.copy2(r/'white_jacket_student.pt',r/'white_jacket_a40_student.pt')
shutil.copy2(r/'white_jacket_a128_student.pt',r/'white_jacket_student.pt')
def relabel(o):
 if isinstance(o,dict):
  return {k:('white_jacket_a40' if k=='subject' and v=='white_jacket' else relabel(v)) for k,v in o.items()}
 if isinstance(o,list):return [relabel(v) for v in o]
 return o
for p in a40.glob('*.json'):
 obj=relabel(json.loads(p.read_text()));p.write_text(json.dumps(obj,ensure_ascii=False,indent=2))
old.mkdir()
base=json.loads((a40/'Original.json').read_text());base['subject']='white_jacket'
for row in base['quality']:row['subject']='white_jacket'
base['shared_baseline_record']='Original is the identical 20k white checkpoint and same input/camera/backend for both student widths; this one measured Original is shared, not counted as independent replication'
(old/'Original.json').write_text(json.dumps(base,ensure_ascii=False,indent=2))
print('VARIANTS_MIGRATED; original shared; a40 supplementary; a128 main')

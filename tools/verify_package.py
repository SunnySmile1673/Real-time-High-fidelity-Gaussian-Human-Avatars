from pathlib import Path
import hashlib,json,sys
r=Path(__file__).resolve().parents[1]
manifest=json.loads((r/'MANIFEST.sha256.json').read_text('utf-8'))
errors=[]
for x in manifest:
 p=r/x['path']
 if not p.is_file():errors.append(x['path']+': missing');continue
 h=hashlib.sha256()
 with p.open('rb') as f:
  for b in iter(lambda:f.read(4194304),b''):h.update(b)
 if h.hexdigest()!=x['sha256']:errors.append(x['path']+': hash mismatch')
print(json.dumps({'files':len(manifest),'errors':errors,'passed':not errors},ensure_ascii=False,indent=2))
sys.exit(bool(errors))

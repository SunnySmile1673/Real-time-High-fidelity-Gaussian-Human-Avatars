from pathlib import Path
import json,hashlib
r=Path(__file__).resolve().parents[1]
m=json.loads((r/'source_manifest.json').read_text())
for section in ['files','baseline_files','parent_files','verification_support_sha256','verification_script_sha256','package_support_sha256']:
 for n in list(m.get(section,{})):
  if not (r/n).exists():del m[section][n];continue
  m[section][n]=hashlib.sha256((r/n).read_bytes()).hexdigest()
(r/'source_manifest.json').write_text(json.dumps(m,indent=2))


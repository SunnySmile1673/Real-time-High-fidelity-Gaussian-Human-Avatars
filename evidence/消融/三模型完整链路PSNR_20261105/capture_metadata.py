from pathlib import Path
import hashlib,json,platform,sys,subprocess,tarfile
import torch,numpy as np,gsplat
O=Path('/tmp/full_psnr_20261105');O.mkdir(exist_ok=True)
roots=[Path('/tmp/avat3r_three_20261105/runtime'),Path('/root/autodl-tmp/code/baseline')]
files=[p for root in roots for p in root.rglob('*') if p.is_file() and p.suffix in ['.py','.cu','.cuh']]
files+=[Path('/tmp/evaluate_full.py')]
info=dict(hostname=platform.node(),python=sys.version,torch=str(torch.__version__),numpy=np.__version__,gsplat=gsplat.__version__,gpu=subprocess.check_output(['nvidia-smi','--query-gpu=name,driver_version','--format=csv,noheader'],text=True).strip(),source_sha256={str(p):hashlib.sha256(p.read_bytes()).hexdigest() for p in files})
(O/'environment.json').write_text(json.dumps(info,indent=2))
with tarfile.open(O/'evaluation_sources.tar.gz','w:gz') as t:
 for p in files:t.add(p,arcname=str(p).lstrip('/'))
print('CAPTURED',info['hostname'],flush=True)

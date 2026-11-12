from pathlib import Path
import hashlib,json,tarfile,sys,platform,subprocess
import torch,numpy,scipy,gsplat
root=Path('/tmp/temporal_only_k_20261103');assert root.resolve()==Path('/tmp/temporal_only_k_20261103') and (root/'complete.json').is_file()
env=dict(python=sys.version,platform=platform.platform(),torch=str(torch.__version__),numpy=numpy.__version__,scipy=scipy.__version__,gsplat=gsplat.__version__,cuda=torch.version.cuda,gpu=subprocess.check_output(['nvidia-smi','--query-gpu=name,driver_version','--format=csv,noheader'],text=True).strip())
(root/'environment.json').write_text(json.dumps(env,indent=2))
archive=root/'temporal_only_evidence.tar.gz'
with tarfile.open(archive,'w:gz') as tf:
 for p in sorted(root.rglob('*')):
  if p.is_file() and p!=archive and '__pycache__' not in p.parts:tf.add(p,arcname=str(p.relative_to(root)))
with tarfile.open(archive) as tf:members=len(tf.getmembers())
receipt=dict(sha256=hashlib.sha256(archive.read_bytes()).hexdigest(),members=members,bytes=archive.stat().st_size)
(root/'archive_receipt.json').write_text(json.dumps(receipt,indent=2));print(json.dumps(receipt))

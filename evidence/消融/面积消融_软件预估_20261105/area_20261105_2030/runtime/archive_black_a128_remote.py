from pathlib import Path
import hashlib,json,tarfile
root=Path('/tmp/black_a128_20261103');code=Path('/root/autodl-tmp/code/v11')
assert root.resolve()==Path('/tmp/black_a128_20261103') and code.is_dir()
after=root/'v11_after_black_a128.tar.gz'
with tarfile.open(after,'w:gz') as tf:
 for p in sorted(code.rglob('*')):
  if p.is_file() and '__pycache__' not in p.parts:tf.add(p,arcname='v11/'+str(p.relative_to(code)))
output=root/'black_a128_remote_evidence.tar.gz'
with tarfile.open(output,'w:gz') as tf:
 for p in sorted(root.rglob('*')):
  if p.is_file() and p!=output and '__pycache__' not in p.parts:tf.add(p,arcname='measurement/'+str(p.relative_to(root)))
 train=Path('/root/autodl-tmp/experiment_data/models/avrex_lbn1_full/a128_training_20261103')
 for p in sorted(train.rglob('*')):
  if p.is_file() and p.suffix in ['.json','.log']:tf.add(p,arcname='training/'+str(p.relative_to(train)))
digest=hashlib.sha256(output.read_bytes()).hexdigest()
with tarfile.open(output) as tf:count=len(tf.getmembers())
receipt=dict(archive=output.name,sha256=digest,bytes=output.stat().st_size,members=count,code_snapshot_after_includes_final_LF_launcher=True)
(root/'archive_receipt.json').write_text(json.dumps(receipt,indent=2))
print(json.dumps(receipt))

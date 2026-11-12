from pathlib import Path
import hashlib,json,shutil
r=Path.cwd(); src=r/'SkeGS_RTL_final_v5'; dst=r/'SkeGS_RTL_final_v6'
def hashes(root):
 return {str(p.relative_to(root)).replace('\\','/'):hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(root.rglob('*')) if p.is_file()}
(dst/'reports_v6').mkdir(exist_ok=True)
(dst/'reports_v6/v5_before.json').write_text(json.dumps(hashes(src),indent=2))
for p in src.iterdir():
 if p.name in ['build','reports','reports_r01']:continue
 if p.is_dir():shutil.copytree(p,dst/p.name,dirs_exist_ok=True)
 else:shutil.copy2(p,dst/p.name)
print('Frozen and copied v5')

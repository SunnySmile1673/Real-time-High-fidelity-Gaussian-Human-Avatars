from pathlib import Path
import hashlib,json,tarfile,shutil
R=Path(__file__).resolve().parent
assert (R/'formal/测试报告.md').exists(),'postprocessing incomplete'
inputs=R/'inputs';inputs.mkdir(exist_ok=True)
for name in ['black_poses_0_1900.npz','black_calibration.json']:
 shutil.copy2(Path('/tmp/avat3r_three_20261105/input_traces')/name,inputs/name)
files=[p for p in R.rglob('*') if p.is_file() and 'reference_rgb' not in p.parts and '__pycache__' not in p.parts]
manifest={str(p.relative_to(R)):dict(bytes=p.stat().st_size,sha256=hashlib.sha256(p.read_bytes()).hexdigest()) for p in files}
m=R/'交付清单.json';m.write_text(json.dumps({'files':manifest,'omitted':'formal/reference_rgb/*.npy retained on server; can regenerate from baseline; no GT available'},indent=2));files.append(m)
archive=R.parent/(R.name+'_results.tar.gz')
with tarfile.open(archive,'w:gz') as tar:
 for p in files:tar.add(p,arcname=str(Path(R.name)/p.relative_to(R)),recursive=False)
print(str(archive),archive.stat().st_size,hashlib.sha256(archive.read_bytes()).hexdigest())

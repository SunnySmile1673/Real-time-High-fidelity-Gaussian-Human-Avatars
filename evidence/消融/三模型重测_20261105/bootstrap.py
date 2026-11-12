"""Create isolated, auditable runtime and adapt existing fixed training recipe."""
from pathlib import Path
import shutil, hashlib, json, ast
R=Path('/tmp/avat3r_three_20261105')
old=Path('/tmp/avat3r_power_20261105_01/runtime')
runtime=R/'runtime';runtime.mkdir(parents=True,exist_ok=True)
for p in old.iterdir():
    if p.is_file() and p.suffix in ('.py','.cu','.cuh','.json'):
        shutil.copy2(p,runtime/p.name)
(runtime/'results').mkdir(exist_ok=True)
source=(old/'train_black_a128_fixed.py').read_text()
source=source.replace("D=pathlib.Path('/root/autodl-tmp/experiment_data/models/avrex_lbn1_full/a128_training_20261103')", "D=pathlib.Path('/tmp/avat3r_three_20261105/zzr_training')")
source=source.replace("datasets/avatarrex_lbn1", "datasets/avatarrex_22010710")
source=source.replace("models/avrex_lbn1_full/chkpnt120000.pth", "models/avatarrex_22010710_20k/chkpnt120000.pth")
source=source.replace("source=D/'white_refinement/best_student.pt'", "source=pathlib.Path('/root/autodl-tmp/experiment_data/models/avrex_lbn1_full/frozen_v11_a128.pt')")
source=source.replace("assert saved['asset_sha256']==a['asset_sha256']", "initial_source_asset=saved['asset_sha256']")
source=source.replace("center=saved['offline_recenter_coeff']", "center=torch.cat([old.teacher_batch(a,seq['pose'][i:min(i+40,1901),3:66]) for i in range(0,1901,40)]).mean(0)")
source=source.replace("'parameter_count':sum", "'initialization_note':'cross-subject a128 warm start, then all fixed training stages on this subject; not reuse of other subject outputs', 'initial_source_asset_sha256':initial_source_asset, 'parameter_count':sum")
source=source.replace("old.dump(folder/'protocol.json',protocol)", "old.dump(folder/'protocol.json',protocol)")
target=runtime/'train_zzr_fixed.py';target.write_text(source)
(R/'bootstrap_manifest.json').write_text(json.dumps({'source_sha256':hashlib.sha256((old/'train_black_a128_fixed.py').read_bytes()).hexdigest(),'adapted_sha256':hashlib.sha256(target.read_bytes()).hexdigest(),'changes':['subject input paths','independent teacher recenter','explicit cross-subject a128 initialization; no test-based checkpoint selection'],'recipe':'20000 field +2000 gate +3000 render; fixed last checkpoint; full1901 trajectory teacher supervision, not independent test'},indent=2))
print(R,flush=True)

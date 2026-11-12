"""Input recovery, effective config and source snapshot audit; no historic counts."""
from pathlib import Path
import json,hashlib,subprocess,sys,platform
import numpy as np
import importlib.metadata as md
R=Path(__file__).resolve().parent;O=R/'formal';base=Path('/root/autodl-tmp/experiment_data/models/avrex_lbn1_full')
arch=Path('/tmp/avat3r_three_20261105/input_traces/black_poses_0_1900.npz')
x=np.load(arch);poses=json.loads((base/'poses.json').read_text());poses=sorted(poses,key=lambda r:r['frame_id'])
diff={k:float(np.max(np.abs(np.asarray([r[k] for r in poses],dtype='float32')-x[k]))) for k in ['pose','Rh','Th']}
original=Path('/root/autodl-tmp/golden_gate30_20261103/original/source_release/inputs/real/smpl_params.npz')
sm=np.load(original)
raw={'pose':np.concatenate([sm['global_orient'],sm['body_pose'],np.zeros((len(sm['body_pose']),9)),sm['left_hand_pose'],sm['right_hand_pose']],1).astype('float32')[:1901],
 'Th':sm['transl'][:1901].astype('float32'),'Rh':np.repeat(np.eye(3,dtype='float32')[None],1901,0)}
original_diff={k:float(np.max(np.abs(raw[k]-x[k]))) for k in raw}
assert all(v==0 for v in original_diff.values()),original_diff
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
snapshot={str(p.relative_to(R)):sha(p) for p in R.rglob('*') if p.is_file() and p.suffix in ['.py','.cu','.cuh','.v','.json'] and 'formal' not in p.parts and 'preflight' not in p.parts}
audit=dict(pose_recovery={'source':str(arch),'json_comparison':str(base/'poses.json'),'max_abs_vs_json':diff,'original_npz':str(original),'original_npz_sha256':sha(original),'max_abs_vs_original_npz':original_diff,'bit_exact_original_npz':True},
 gt_available=False,missing=['original avatarrex_lbn1 dataset directory / GT RGB and masks','28nm standard-cell and SRAM coefficients'],
 python=sys.version,platform=platform.platform(),source_sha256=snapshot,
 dependencies={name:md.version(name) for name in ['torch','numpy','scipy','numba','gsplat','torchmetrics','Pillow','opencv-python']},
 git_version='unavailable: local git worktree points at inaccessible original checkout; content SHA256 used',
 nvidia_smi=subprocess.check_output(['nvidia-smi','--query-gpu=name,driver_version,memory.total','--format=csv,noheader'],text=True))
(O/'环境与资产审计.json').write_text(json.dumps(audit,indent=2))
config=json.loads((R/'实验配置.json').read_text(encoding='utf-8-sig'));config['status']='executed_with_explicit_protocol_gaps'
config['actual_run_id']='area_20261105_2030';config['actual_input_archive']=str(arch)
config['deviations']=['GT absent','frozen K4 top2 motion retained; shared384 anchors only','partial pipeline resource coverage; no C3 hardware-format mapping','no area coefficients']
(O/'本次生效配置.json').write_text(json.dumps(config,ensure_ascii=False,indent=2))
print('INPUT_AUDIT_PASS',diff)

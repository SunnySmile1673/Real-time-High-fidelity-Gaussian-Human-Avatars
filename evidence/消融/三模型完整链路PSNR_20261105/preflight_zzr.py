from pathlib import Path
import numpy as np,json,hashlib
D=Path('/root/autodl-tmp/experiment_data/datasets/avatarrex_22010710')
sm=np.load(D/'smpl_params.npz')
pose=np.concatenate([sm['global_orient'],sm['body_pose'],np.zeros((len(sm['body_pose']),9)),sm['left_hand_pose'],sm['right_hand_pose']],1).astype('float32')
arch=np.load('/tmp/avat3r_three_20261105/input_traces/zzr_poses_0_1900.npz')
assert np.array_equal(arch['pose'],pose[:1901])
assert np.array_equal(arch['Th'],sm['transl'][:1901].astype('float32'))
frames=list(range(1400,1437))+list(range(1800,1901))
files=[D/'22010710'/sub/f'{i:08d}.jpg' for i in frames for sub in ['', 'mask/pha']]
assert all(p.is_file() and p.stat().st_size>0 for p in files)
cal=D/'calibration_full.json';ac=Path('/tmp/avat3r_three_20261105/input_traces/zzr_calibration.json')
assert json.loads(cal.read_text())==json.loads(ac.read_text())
print('PASS_ZZR_138_GT_AND_MASK_PAIRS_POSE_AND_CAMERA',flush=True)

from pathlib import Path
import sys,json,types
import torch,numpy as np
ROOT=Path('/tmp/v2_eval_20261101');D=Path('/root/autodl-tmp/experiment_data')
sys.path.insert(0,'/root/autodl-tmp/code/baseline')
from scene.net_vis import load_model
from utils.smpl_utils import init_smpl_pose
sys.path.insert(0,str(ROOT))
import v2_runner_final as e
from packed_components import install_packed_components
from recenter_assets import apply as recenter
import gsplat
torch.set_grad_enabled(False);init_smpl_pose();records=[]
for subject,model,camname in [('white_jacket','white_jacket_man_20k','cam00'),('black_skirt','avrex_lbn1_full','22010710')]:
 folder=D/'models'/model;a=e.core.RealAssetProvider(ROOT).load(folder/'chkpnt120000.pth','cuda')
 native=load_model(str(folder));rows=json.loads((folder/'poses.json').read_text());p=rows[1800]
 pose,rh,th=[torch.tensor(p[k],dtype=torch.float32,device='cuda') for k in ['pose','Rh','Th']]
 state=e.Front(a)(pose,rh,th)
 native.smpl_poses=pose.cpu();native.Rh=rh.cpu();native.Th=th.cpu()
 expected={'world_xyz':native.get_xyz,'world_covariance':native.get_covariance(),'opacity':native.get_opacity,'sh0':native.get_sh}
 errors={key:float((state[key].reshape(-1)-value.reshape(-1)).abs().max()) for key,value in expected.items()}
 assert max(errors.values())<2e-5,errors
 records.append(dict(subject=subject,check='actual_MMLPHuman_vs_independent_original_frontend',frames=[1800],max_absolute_errors=errors,tolerance=2e-5,passed=True))
 del native
for subject in ['white_jacket','black_skirt','white_jacket_a40']:
 model='white_jacket_man_20k' if subject.startswith('white') else 'avrex_lbn1_full'
 a=e.core.RealAssetProvider(ROOT).load(D/'models'/model/'chkpnt120000.pth','cuda');saved=torch.load(ROOT/(subject+'_student.pt'),map_location='cuda',weights_only=True)
 width=saved['state']['w1'].shape[1];e.network.PROFILES[saved['profile']]=([63,192,128],width)
 net=e.network.Student(300,saved['profile'],30,saved['state']['part_ids']).cuda();net.load_state_dict(saved['state']);net.threshold=saved['training']['thresholds'].get('deployed',saved['training']['thresholds'].get('0.475'))
 asset=dict(a)
 if 'offline_recenter_coeff' in saved:recenter(asset,saved['offline_recenter_coeff'],net)
 front=e.Front(asset,net);rows=json.loads((D/'models'/model/'poses.json').read_text());seq={key:torch.tensor(np.asarray([r[key] for r in rows[1400:1419]]),device='cuda',dtype=torch.float32) for key in ['pose','Rh','Th']}
 reference=front(*(seq[key][0] for key in ['pose','Rh','Th']));install_packed_components(net);candidate=front(*(seq[key][0] for key in ['pose','Rh','Th']))
 errors={key:float((candidate[key]-reference[key]).abs().max()) for key in ['world_xyz','world_covariance','opacity','sh0']};assert max(errors.values())<2e-5,errors
 records.append(dict(subject=subject,check='packed_shared_trunks_vs_original_equations',frames=[1400],max_absolute_errors=errors,tolerance=2e-5,passed=True))
 e.install(e.temporal,fit_k=4,ridge=.0005);Raw=e.temporal.Temporal;e.packed_temporal.install(e.temporal)
 bank=torch.load(ROOT/subject/'Full_K4_bank8.pt',map_location='cuda',weights_only=True)
 raw=Raw(front,seq,bank,4,lookahead=3);packed=e.temporal.Temporal(front,seq,bank,4,lookahead=3);maximum=0
 for i in range(19):
  r=raw.step(i);c=packed.step(i);maximum=max(maximum,float((r['world_xyz']-c['world_xyz']).abs().max()))
 assert maximum<1e-4,maximum
 records.append(dict(subject=subject,check='packed_temporal_vs_unpacked_V11',frames=[1400,1418],max_absolute_errors={'world_xyz':maximum},tolerance=1e-4,passed=True))
 print('PARITY_PASS',subject,maximum,flush=True)
(ROOT/'software_parity.json').write_text(json.dumps(records,indent=2))

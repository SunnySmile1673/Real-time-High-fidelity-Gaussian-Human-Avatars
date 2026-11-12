from pathlib import Path
import sys,json,time,argparse,hashlib
import torch,numpy as np
ROOT=Path('/tmp/v2_eval_20261101');sys.path.insert(0,str(ROOT))
import v2_runner_final as e
from packed_components import install_packed_components,install_static_all_on_forward
from recenter_assets import apply as recenter
p=argparse.ArgumentParser();p.add_argument('--section',choices=['b1','b2'],required=True);args=p.parse_args()
output=[]
for subject in ['white_jacket','black_skirt','white_jacket_a40']:
 model='white_jacket_man_20k' if subject.startswith('white') else 'avrex_lbn1_full'
 a=e.core.RealAssetProvider(ROOT).load(e.D/'models'/model/'chkpnt120000.pth','cuda');a.pop('optimizer_states',None);a.pop('scheduler_states',None)
 saved=torch.load(ROOT/(subject+'_student.pt'),map_location='cuda',weights_only=True);width=saved['state']['w1'].shape[1];profile=saved['profile'];e.network.PROFILES[profile]=([63,192,128],width)
 rows=json.loads((e.D/'models'/model/'poses.json').read_text())[1800:1901];seq={key:torch.tensor(np.asarray([r[key] for r in rows]),device='cuda',dtype=torch.float32) for key in ['pose','Rh','Th']}
 manifest={r['frame_id']:r for r in json.loads((ROOT/subject/'frame_manifest.json').read_text())}
 names=[c[0] for c in (e.CONFIGS[:7] if args.section=='b1' else e.CONFIGS[7:])]
 for name in names:
  data=json.loads((ROOT/subject/(name+'.json')).read_text());threshold=data['threshold'];k=data['K'];mode=data['mode'];net=None
  if data['network']=='original':front=e.Front(a)
  else:
   net=e.network.Student(300,profile,30,saved['state']['part_ids']).cuda();net.load_state_dict(saved['state']);net.threshold=threshold
   asset=dict(a)
   if 'offline_recenter_coeff' in saved:recenter(asset,saved['offline_recenter_coeff'],net)
   if threshold is None:install_static_all_on_forward(net)
   else:install_packed_components(net)
   identity=net.identity();net.identity=lambda:identity;front=e.Front(asset,net)
  front(*(seq[key][0] for key in ['pose','Rh','Th']))
  if mode=='temporal':
   e.install(e.temporal,fit_k=k,ridge=.0005);e.packed_temporal.install(e.temporal);bank=torch.load(ROOT/subject/(name+'_bank8.pt'),map_location='cuda',weights_only=True)
   eng=e.temporal.Temporal(front,seq,bank,k,lookahead=3 if k==4 else 2 if k==2 else 5)
  elif mode in ['hold','bone']:eng=e.HoldBone(front,seq,mode)
  else:eng=None
  reference={r['frame_id']:r for r in data['quality'] if r['split']=='test'}
  for j in range(101):
   before=front.inner.counts['full_frontend'];torch.cuda.synchronize();start=time.perf_counter()
   state=eng.step(j) if eng else front(*(seq[key][j] for key in ['pose','Rh','Th']))
   torch.cuda.synchronize();elapsed=time.perf_counter()-start
   gate_seconds=None
   if net is not None and threshold is not None:
    h=torch.stack([tr(seq['pose'][j,3:66]) for tr in net.trunks]);torch.cuda.synchronize();start=time.perf_counter()
    score=net.gate(torch.cat([net.summary(h)[net.part_ids],net.embedding.weight],-1)).squeeze(-1);ids=(score>=threshold).nonzero().flatten();torch.cuda.synchronize();gate_seconds=time.perf_counter()-start
   checksum=hashlib.sha256(state['world_xyz'].cpu().numpy().tobytes()).hexdigest()
   output.append(dict(subject=subject,configuration=name,frame_id=1800+j,kind='full' if j%k==0 else 'predicted',is_startup=j==0,motion_group=manifest[1800+j]['motion_group'],frontend_seconds=elapsed,gate_compaction_seconds=gate_seconds,full_frontend_calls=front.inner.counts['full_frontend']-before,xyz_hash_matches_quality=checksum==reference[1800+j]['xyz_sha256']))
  print('TEST_DIAGNOSTIC_COMPLETE',subject,name,flush=True)
  del eng,front,net
e.dump(ROOT/f'test_diagnostics_{args.section}.json',output)
print('DIAGNOSTIC_HASH_MISMATCHES',sum(not r['xyz_hash_matches_quality'] for r in output),flush=True)

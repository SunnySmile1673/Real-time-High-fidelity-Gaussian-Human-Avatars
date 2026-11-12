"""Pure technique-2 sweep: original 300 MLPs, no Student/Adapter/gating."""
from pathlib import Path
import argparse,datetime,gc,gzip,hashlib,io,json,os,sys,time
os.environ['TORCH_HOME']='/root/autodl-tmp/experiment_data/pretrained/torch'
ROOT=Path(__file__).resolve().parent;sys.path.insert(0,str(ROOT))
import v2_reference as e
from baseline_alignment import Alignment
torch,np,core=e.torch,e.np,e.core
torch.set_num_threads(4)
p=argparse.ArgumentParser();p.add_argument('--subject',choices=['black_skirt','white_jacket'],required=True);p.add_argument('--K',type=int,choices=[1,2,4,6,8,10],required=True);args=p.parse_args()
white=args.subject=='white_jacket';k=args.K;label=f'{args.subject}_K{k}'
folder=ROOT/'results';folder.mkdir(exist_ok=True);dest=folder/(label+'.json')
if dest.exists():print('SKIP_COMPLETE',label);sys.exit(0)
D=Path('/root/autodl-tmp/experiment_data');model=D/'models'/('white_jacket_man_20k' if white else 'avrex_lbn1_full');dataset=D/('datasets/thuman/subject02/subject02' if white else 'datasets/avatarrex_lbn1')
def forbidden_student(*a,**kw):raise AssertionError('Technique 1 is forbidden in this experiment')
e.network.Student=forbidden_student
a=core.RealAssetProvider(ROOT).load(model/'chkpnt120000.pth','cuda');a.pop('optimizer_states',None);a.pop('scheduler_states',None)
assert len(a['_xyz'])==20000 and a['iteration']==120000
sm=np.load(dataset/'smpl_params.npz');pose=np.concatenate([sm['global_orient'],sm['body_pose'],np.zeros((len(sm['body_pose']),9)),sm['left_hand_pose'],sm['right_hand_pose']],1).astype('float32')[:1901]
raw=dict(pose=pose,Rh=np.repeat(np.eye(3,dtype='float32')[None],1901,0),Th=sm['transl'][:1901].astype('float32'))
seq={key:torch.tensor(v,device='cuda') for key,v in raw.items()}
front=e.Front(a);assert front.inner.network is None if hasattr(front.inner,'network') else True
bank=None;bankpath=folder/(label+'_bank8.pt.gz')
if k>1:
 e.install(e.temporal,fit_k=k,ridge=.0005);e.packed_temporal.install(e.temporal)
 if bankpath.exists():bank=torch.load(io.BytesIO(gzip.decompress(bankpath.read_bytes())),map_location='cuda',weights_only=True)
 else:
  print('FIT_BANK',label,'frames0..1399 original MLP',flush=True)
  bank=e.temporal.fit_residual(front,{key:v[:1400] for key,v in seq.items()},8)
  with gzip.open(bankpath,'wb') as f:torch.save(e.pack(bank),f)
 assert bank['fit_anchor_interval']==k and bank['residual_bits']==8
 e.packed_temporal.prepare(front,bank)
def quantize(x,bits,scale,offset=0,signed=True):
 lo,hi=(-(1<<(bits-1)),(1<<(bits-1))-1) if signed else (0,(1<<bits)-1)
 return torch.round((x-offset)/scale).clamp(lo,hi).to(torch.int32),0
e.temporal.quantize=quantize
unfused=core.Frontend.__call__;alignment=Alignment(core,e.temporal,front.inner,seq,raw);fused=core.Frontend.__call__
lookahead=0 if k==1 else int(np.ceil(k/2+1))
class Full:
 def __init__(self,values):self.gate=e.temporal.InputGate(values,0)
 def step(self,i):self.gate.current=i;return front(*self.gate.read(i))
def engine(start,n):
 alignment.reset();values={key:v[start:start+n] for key,v in alignment.cpu_sequence.items()}
 return Full(values) if k==1 else e.temporal.Temporal(front,values,bank,k,lookahead)
camera='cam00' if white else '22010710';calpath=dataset/('calibration.json' if white else 'calibration_full.json');cal=json.loads(calpath.read_text())[camera]
K=np.asarray(cal['K'],dtype='float32').reshape(3,3);dist=np.asarray(cal['distCoeff'],dtype='float32')
view=np.eye(4,dtype='float32');view[:3,:3]=np.asarray(cal['R']).reshape(3,3);view[:3,3]=np.asarray(cal['T']).reshape(3)
def paths(i):return (dataset/'images'/camera/f'{i:08d}.jpg',dataset/'masks'/camera/f'{i:08d}.jpg') if white else (dataset/camera/f'{i:08d}.jpg',dataset/camera/'mask/pha'/f'{i:08d}.jpg')
W,H=e.Image.open(paths(1800)[0]).size;vp=torch.tensor(view,device='cuda')[None];kp=torch.tensor(K,device='cuda')[None];bg=torch.ones(1,3,device='cuda')
def render(s):
 return e.gsplat.rasterization(means=s['world_xyz'],quats=None,scales=None,opacities=s['opacity'],colors=(s['sh0'][:,0]*.28209479177387814+.5).clamp_min(0),viewmats=vp,Ks=kp,width=W,height=H,near_plane=.1,packed=False,backgrounds=bg,covars=s['world_covariance'])[0][0].clamp(0,1)
def gt(i):
 ip,mp=paths(i);im=e.cv2.cvtColor(e.cv2.imread(str(ip)),e.cv2.COLOR_BGR2RGB);mask=e.cv2.imread(str(mp),e.cv2.IMREAD_GRAYSCALE)
 if np.abs(dist).sum()>=1e-4:im=e.cv2.undistort(im,K,dist);mask=e.cv2.undistort(mask,K,dist)
 im=im.astype('float32')/255;im[mask<=128]=1
 return torch.tensor(im,device='cuda')
counts=[];core.Frontend.__call__=unfused
for split,start,n in [('validation',1400,37),('test',1800,101)]:
 eng=engine(start,n)
 for j in range(n):
  before=front.inner.counts.copy();meter=e.Counter()
  with meter:s=eng.step(j)
  assert not meter.unknown,dict(meter.unknown)
  full=front.inner.counts['full_frontend']-before['full_frontend'];bones=front.inner.counts['bone_solve']-before['bone_solve']
  flops=meter.total+bones*21668
  if k>1 and j%k:flops+=120*21*len(eng.trace[-1]['temporal_anchor_frames'])
  counts.append(dict(frame_id=start+j,split=split,kind='full' if j%k==0 else 'predicted',flop_equivalents=flops,matmul_mac=meter.mac,full_frontend_calls=full,bone_calls=bones,lookahead=max(0,eng.gate.max_read-j),xyz_reference=s['world_xyz'].cpu().numpy()))
core.Frontend.__call__=fused
native=None
if k==1:
 sys.path.insert(0,'/root/autodl-tmp/code/baseline')
 from utils.smpl_utils import init_smpl_pose
 init_smpl_pose()
 from scene.net_vis import load_model
 native=load_model(str(model));native.is_test=False;cam=dict(w2c=vp[0],K=kp[0],width=W,height=H)
def native_render(i):
 native.smpl_poses=torch.as_tensor(raw['pose'][i]);native.Rh=torch.as_tensor(raw['Rh'][i]);native.Th=torch.as_tensor(raw['Th'][i])
 return native.render(cam,background=bg[0])[0].clamp(0,1)
quality=[];index=0;maxdiff=0
for split,start,n in [('validation',1400,37),('test',1800,101)]:
 eng=engine(start,n)
 for j in range(n):
  s=eng.step(j);row=counts[index];maxdiff=max(maxdiff,float(np.abs(s['world_xyz'].cpu().numpy()-row.pop('xyz_reference')).max()))
  finite=all(bool(torch.isfinite(v).all()) for v in s.values() if isinstance(v,torch.Tensor));assert finite
  pred=native_render(start+j) if native is not None else render(s);mse=float((pred.double()-gt(start+j).double()).square().mean())
  row.update(psnr=-10*np.log10(max(mse,1e-30)),mse=mse,finite=finite,gaussians=20000,xyz_sha256=hashlib.sha256(s['world_xyz'].cpu().numpy().tobytes()).hexdigest())
  quality.append(row);index+=1
  if j%25==0:print('QUALITY',label,split,j,row['psnr'],flush=True)
assert maxdiff<=1e-4,maxdiff
stability=[];eng=engine(900,1001);before=front.inner.counts.copy()
for i in range(1001):
 s=eng.step(i);finite=all(bool(torch.isfinite(v).all()) for v in s.values() if isinstance(v,torch.Tensor));assert finite
 read=max(0,eng.gate.max_read-i);assert read<=lookahead
 stability.append(dict(frame_id=900+i,finite=finite,gaussians=20000,lookahead=read))
calls={key:front.inner.counts[key]-before[key] for key in ['full_frontend','bone_solve']}
assert calls['full_frontend']==1000//k+1,(calls,k)
params=sum(v.numel() for v in a['encoder_feat_params'].values());assert params==91017000
result=dict(protocol='TEMPORAL-ONLY-K-20261103-r1',subject=args.subject,K=k,network='original',innovation1_enabled=False,student_loaded=False,adapters_enabled=False,gate_enabled=False,original_network_parameters=params,gaussians=20000,iteration=120000,quality=quality,stability=stability,continuous_calls=calls,bank_fit_frames=[0,1399] if bank is not None else None,bank_fit_K=k if bank is not None else None,bank_file_sha256=core.file_hash(bankpath) if bank is not None else None,checkpoint_sha256=a['asset_sha256'],input_sha256={str(p):core.file_hash(p) for p in [dataset/'smpl_params.npz',calpath]},source_sha256={p.name:core.file_hash(p) for p in ROOT.glob('*.py')},baseline_source_sha256={name:core.file_hash(Path('/root/autodl-tmp/code/baseline')/name) for name in ['test.py','scene/gaussian_model.py','scene/mlp.py','utils/smpl_utils.py']},camera=camera,resolution=[W,H],precision='FP32 highest; TF32 off; INT8 residual bank, FP32 cache',threads=4,interop_threads=1,lookahead_limit=lookahead,max_xyz_counter_vs_aligned_m=maxdiff,counter_scope='common unfused equation FLOP; Numba FK21668/solve; residual SO3 120/joint/anchor; all frame costs including anchor precomputation; excludes RGB and GT metric',quality_scope='37 validation +101 development frames; original teacher trained on0..1900, bank fit0..1399; no GT-selected K',completed_utc=datetime.datetime.now(datetime.timezone.utc).isoformat())
e.dump(dest,result);print('COMPLETE',label,float(np.mean([q['psnr'] for q in quality if q['split']=='test'])),flush=True)

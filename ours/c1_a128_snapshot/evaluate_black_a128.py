"""Black a128 complete software evaluation with r3 execution and reference counts."""
from pathlib import Path
import argparse,collections,datetime,gc,gzip,hashlib,json,os,subprocess,sys,time,types
os.environ['TORCH_HOME']='/root/autodl-tmp/experiment_data/pretrained/torch'
ROOT=Path(__file__).resolve().parent;sys.path.insert(0,str(ROOT))
import v2_reference as e
torch,np,core,network=e.torch,e.np,e.core,e.network
torch.set_num_threads(4)
from baseline_alignment import Alignment
from torchmetrics.functional.image import structural_similarity_index_measure
from torchmetrics.image.lpip import LearnedPerceptualImagePatchSimilarity
parser=argparse.ArgumentParser();parser.add_argument('--case',required=True);args=parser.parse_args()
name,kind,k,q,mode=next(c for c in e.CONFIGS if c[0]==args.case)
folder=ROOT/'results';folder.mkdir(exist_ok=True);dest=folder/(name+'.json')
if dest.exists():print('SKIP_COMPLETE',name);sys.exit(0)
D=Path('/root/autodl-tmp/experiment_data');model=D/'models/avrex_lbn1_full';dataset=D/'datasets/avatarrex_lbn1'
a=core.RealAssetProvider(ROOT).load(model/'chkpnt120000.pth','cuda');a.pop('optimizer_states',None);a.pop('scheduler_states',None)
saved=torch.load(model/'frozen_v11_a128.pt',map_location='cuda',weights_only=True);assert saved['asset_sha256']==a['asset_sha256']
network.PROFILES[saved['profile']]=([63,192,128],128)
sm=np.load(dataset/'smpl_params.npz');pose=np.concatenate([sm['global_orient'],sm['body_pose'],np.zeros((len(sm['body_pose']),9)),sm['left_hand_pose'],sm['right_hand_pose']],1).astype('float32')
raw=dict(pose=pose[:1901],Rh=np.repeat(np.eye(3,dtype='float32')[None],1901,0),Th=sm['transl'][:1901].astype('float32'))
seq={key:torch.tensor(value,device='cuda') for key,value in raw.items()}
def new_student():
 n=network.Student(300,saved['profile'],30,saved['state']['part_ids']).cuda();n.load_state_dict(saved['state']);n.eval();return n
scan=new_student();scores=torch.stack([scan.components(x)[2] for x in seq['pose'][:1400,3:66]])
thresholds={str(v):float(torch.quantile(scores,v)) for v in [0.,.25,.475,.70]};thresholds['0.0']=float(scores.min())-1e-6
deployed=saved['training']['thresholds']['deployed'];del scan,scores
if kind=='original':front=e.Front(a);net=None;threshold=None;params=91017000
else:
 net=new_student();threshold=None if q is None else thresholds[str(q)] if name.startswith('Gate_q') else deployed;net.threshold=threshold
 asset=dict(a);e.recenter(asset,saved['offline_recenter_coeff'],net)
 if threshold is None:e.install_static_all_on_forward(net)
 else:e.install_packed_components(net)
 identity=net.identity();net.identity=lambda:identity;front=e.Front(asset,net);params=sum(x.numel() for x in net.parameters())
bank=None;bankpath=folder/(name+'_bank8.pt.gz')
if mode=='temporal':
 e.install(e.temporal,fit_k=k,ridge=.0005);e.packed_temporal.install(e.temporal)
 if bankpath.exists():bank=torch.load(__import__('io').BytesIO(gzip.decompress(bankpath.read_bytes())),map_location='cuda',weights_only=True)
 else:
  print('FIT_BANK',name,'0..1399',flush=True)
  if kind!='original':front.offline_teacher=core.Frontend(a)
  bank=e.temporal.fit_residual(front,{key:value[:1400] for key,value in seq.items()},8)
  with gzip.open(bankpath,'wb') as f:torch.save(e.pack(bank),f)
 e.packed_temporal.prepare(front,bank)
def quantize(x,bits,scale,offset=0,signed=True):
 lo,hi=(-(1<<(bits-1)),(1<<(bits-1))-1) if signed else (0,(1<<bits)-1)
 return torch.round((x-offset)/scale).clamp(lo,hi).to(torch.int32),0
e.temporal.quantize=quantize
unfused=core.Frontend.__call__
alignment=Alignment(core,e.temporal,front.inner,seq,raw)
fused=core.Frontend.__call__
class Full:
 def __init__(self,values):self.gate=e.temporal.InputGate(values,0)
 def step(self,i):self.gate.current=i;return front(*self.gate.read(i))
class Hold(e.HoldBone):
 def __init__(self,values):
  super().__init__(front,values,mode);self.gate=e.temporal.InputGate(values,0)
 def step(self,i):
  self.gate.current=i;p,r,t=self.gate.read(i)
  if i%4==0:
   self.cached=front(p,r,t)
   if mode=='bone':
    self.anchor_bones=front.bones(p,r,t);self.anchor_inverse=torch.linalg.inv(self.anchor_bones);xyz=self.cached['world_xyz'];self.homogeneous=torch.cat([xyz,torch.ones_like(xyz[:,:1])],1)
   return self.cached
  if mode=='hold':return self.cached
  rel=front.bones(p,r,t)@self.anchor_inverse
  moved=torch.einsum('nij,nj->ni',rel[self.top[:,0]],self.homogeneous)[:,:3];ids=self.boundary
  if len(ids):
   other=torch.einsum('nij,nj->ni',rel[self.top[ids,1]],self.homogeneous[ids])[:,:3];moved[ids]=self.alpha*moved[ids]+(1-self.alpha)*other
  return {**self.cached,'world_xyz':moved}
def engine(start,n,values=None):
 alignment.reset();values=values or {key:value[start:start+n] for key,value in alignment.cpu_sequence.items()}
 if mode=='temporal':return e.temporal.Temporal(front,values,bank,k,lookahead=3 if k==4 else 2 if k==2 else 5)
 return Hold(values) if mode in ['hold','bone'] else Full(values)
camera='22010710';cal=json.loads((dataset/'calibration_full.json').read_text())[camera]
K=np.asarray(cal['K'],dtype='float32').reshape(3,3);dist=np.asarray(cal['distCoeff'],dtype='float32')
view=np.eye(4,dtype='float32');view[:3,:3]=np.asarray(cal['R']).reshape(3,3);view[:3,3]=np.asarray(cal['T']).reshape(3)
W,H=map(int,cal['imgSize']);vp=torch.tensor(view,device='cuda')[None];kp=torch.tensor(K,device='cuda')[None];bg=torch.ones(1,3,device='cuda')
def render(state):
 return e.gsplat.rasterization(means=state['world_xyz'],quats=None,scales=None,opacities=state['opacity'],colors=(state['sh0'][:,0]*.28209479177387814+.5).clamp_min(0),viewmats=vp,Ks=kp,width=W,height=H,near_plane=.1,packed=False,backgrounds=bg,covars=state['world_covariance'])[0][0].clamp(0,1)
def gt(i):
 im=e.cv2.cvtColor(e.cv2.imread(str(dataset/camera/f'{i:08d}.jpg')),e.cv2.COLOR_BGR2RGB);mask=e.cv2.imread(str(dataset/camera/'mask/pha'/f'{i:08d}.jpg'),e.cv2.IMREAD_GRAYSCALE)
 if np.abs(dist).sum()>=1e-4:im=e.cv2.undistort(im,K,dist);mask=e.cv2.undistort(mask,K,dist)
 mask=mask>128;im=im.astype('float32')/255;im[~mask]=1
 return torch.tensor(im,device='cuda'),torch.tensor(mask,device='cuda')
rot=e.Rotation.from_rotvec(pose[:1901,:66].reshape(-1,3)).as_matrix().reshape(1901,22,3,3)
angles=e.Rotation.from_matrix((rot[1:]@rot[:-1].swapaxes(-1,-2)).reshape(-1,3,3)).magnitude().reshape(1900,22)
intensity=np.r_[0,np.rad2deg(np.sqrt((angles**2).mean(1)))];cut=np.quantile(intensity[1401:1437],[1/3,2/3]);groups=np.where(intensity<=cut[0],'low',np.where(intensity<=cut[1],'medium','high'))
# First pass counts a common, unfused equation decomposition. Numba FK is
# analytical, not visible to TensorDispatch; this is not a GPU instruction count.
counts=[];observed=[]
if net is not None and threshold is not None:
 old_adapter=net.adapter
 def adapter(selected,ids):observed.append(len(ids));return old_adapter(selected,ids)
 net.adapter=adapter
core.Frontend.__call__=unfused
for split,start,n in [('validation',1400,37),('test',1800,101)]:
 eng=engine(start,n)
 for j in range(n):
  observed.clear();before=front.inner.counts.copy();meter=e.Counter()
  with meter:s=eng.step(j)
  assert not meter.unknown,dict(meter.unknown)
  full=front.inner.counts['full_frontend']-before['full_frontend'];bones=front.inner.counts['bone_solve']-before['bone_solve']
  # 54 hierarchy, 55 inverse-bind and 55 root 4x4 products; 60/joint SO3 model.
  flops=meter.total+bones*(112*(54+55+55)+60*55)
  if mode=='temporal' and j%k:flops+=120*21*(2 if len(eng.trace[-1]['temporal_anchor_frames'])==2 else 1)
  active=300 if net is None or threshold is None else int((net.components(seq['pose'][start+j,3:66])[2]>=threshold).sum())
  adapter_evals=sum(observed) if observed else 300*full if net is not None and threshold is None else 0
  base=params if net is None else sum(v.numel() for key,v in net.named_parameters() if key not in ['w1','b1','w2','b2'])
  if net is not None and threshold is None:base-=3441
  weight_demand=(base*full+(128*128+128+30*128+30)*adapter_evals)*4 if net is not None else params*4*full
  leaves,_=e.tree_flatten((eng.cache if mode=='temporal' else getattr(eng,'cached',{}),alignment.bone_cache,getattr(eng.gate,'gpu_inputs',{})));cachebytes=sum({v.untyped_storage().data_ptr():v.untyped_storage().nbytes() for v in leaves if isinstance(v,torch.Tensor)}.values())+sum(v.nbytes for v in alignment.rotation_cache.values())
  counts.append(dict(frame_id=start+j,split=split,kind='full' if j%k==0 or k==1 else 'predicted',flop_equivalents=flops,matmul_mac=meter.mac,logical_operator_read_bytes=meter.read_bytes,logical_operator_write_bytes=meter.write_bytes,active_adapters=active,full_frontend_calls=full,bone_calls=bones,mlp_weight_demand_bytes=weight_demand,cache_tensor_bytes=cachebytes,xyz_reference=s['world_xyz'].cpu().numpy()))
if net is not None and threshold is not None:net.adapter=old_adapter
core.Frontend.__call__=fused
native=None
if name=='Original':
 sys.modules.pop('scene',None);sys.modules.pop('scene.mlp',None);sys.path.insert(0,'/root/autodl-tmp/code/baseline')
 from utils.smpl_utils import init_smpl_pose
 init_smpl_pose()
 from scene.net_vis import load_model
 native=load_model(str(model));native.is_test=False
 native_cam=dict(w2c=vp[0],K=kp[0],width=W,height=H)
def native_step(i,rgb):
 native.smpl_poses=torch.as_tensor(raw['pose'][i]);native.Th=torch.as_tensor(raw['Th'][i]);native.Rh=torch.as_tensor(raw['Rh'][i])
 if rgb:return native.render(native_cam,background=bg[0])[0].clamp(0,1)
 sh=native.get_sh;cov=native.get_covariance();color=native.get_color(torch.linalg.inv_ex(vp[0])[0][:3,3]);xyz=native.get_xyz;opacity=native.get_opacity
 return dict(world_xyz=xyz,world_covariance=cov,sh0=sh,opacity=opacity)

lpips=LearnedPerceptualImagePatchSimilarity(net_type='vgg',normalize=True).cuda().eval()
quality=[];index=0;maxdiff=0
for split,start,n in [('validation',1400,37),('test',1800,101)]:
 eng=engine(start,n)
 for j in range(n):
  s=eng.step(j);row=counts[index];maxdiff=max(maxdiff,float(np.max(np.abs(s['world_xyz'].cpu().numpy()-row.pop('xyz_reference')))))
  assert all(torch.isfinite(v).all() for v in s.values() if isinstance(v,torch.Tensor))
  pred=native_step(start+j,True) if native is not None else render(s);target,mask=gt(start+j);err=(pred.double()-target.double()).square();mse=float(err.mean());fg=float(err[mask].mean())
  p4=pred.permute(2,0,1)[None];g4=target.permute(2,0,1)[None]
  row.update(subject='black_skirt_a128',configuration=name,psnr=-10*np.log10(max(mse,1e-30)),foreground_psnr=-10*np.log10(max(fg,1e-30)),mse=mse,ssim=float(structural_similarity_index_measure(p4,g4,data_range=1.)),lpips=float(lpips(p4,g4)),gaussian_count=20000,motion_deg=float(intensity[start+j]),motion_group=str(groups[start+j]),xyz_sha256=hashlib.sha256(s['world_xyz'].cpu().numpy().tobytes()).hexdigest())
  lpips.reset();quality.append(row);index+=1
  if j%25==0:print('QUALITY',name,split,j,row['psnr'],flush=True)
assert maxdiff<=1e-4,maxdiff
del lpips;gc.collect();torch.cuda.empty_cache()
# Native official baseline is timed intact; other configurations use aligned
# canonical equations with genuine CPU input upload inside InputGate.read.
timing={};powerdata={}
original_coeff=core.original_coeff
if net is not None:
 def forbidden_teacher(*a,**kw):raise AssertionError('Teacher fallback forbidden during student timing')
 core.original_coeff=forbidden_teacher
for boundary in ['frontend','rgb']:
 rounds=[];csv=folder/(name+'_'+boundary+'_power.csv');handle=None;power=None
 for rep in range(7):
  if rep==2:
   handle=csv.open('w');power=subprocess.Popen(['nvidia-smi','--query-gpu=timestamp,power.draw,utilization.gpu','--format=csv,noheader,nounits','-lms','100'],stdout=handle,stderr=subprocess.DEVNULL)
  torch.cuda.synchronize();before=front.inner.counts.copy();started=time.time();tick=time.perf_counter();eng=engine(900,1001)
  with torch.inference_mode():
   for i in range(1001):
    state=native_step(900+i,boundary=='rgb') if native is not None else eng.step(i)
    if boundary=='rgb':frame=((state if native is not None else render(state)).clamp(0,1)*255).byte().contiguous()
  torch.cuda.synchronize();seconds=time.perf_counter()-tick
  if rep>=2:rounds.append(dict(round=rep-2,frames=1001,seconds=seconds,fps=1001/seconds,start_unix=started,end_unix=time.time(),full_frontend_calls=1001 if native is not None else front.inner.counts['full_frontend']-before['full_frontend'],bone_calls=1001 if native is not None else front.inner.counts['bone_solve']-before['bone_solve']))
  print('TIMING',name,boundary,rep,seconds,flush=True)
 power.terminate();power.wait();handle.close();samples=[]
 for line in csv.read_text().splitlines():
  ts,w,u=[v.strip() for v in line.split(',')];stamp=datetime.datetime.strptime(ts,'%Y/%m/%d %H:%M:%S.%f').timestamp()
  if any(t['start_unix']<=stamp<=t['end_unix'] for t in rounds):samples.append(dict(timestamp=ts,watts=float(w),gpu_utilization=float(u)))
 assert samples
 timing[boundary]=dict(rounds=rounds,fps_median=1001/float(np.median([r['seconds'] for r in rounds])),warmups=2,frames=1001)
 powerdata[boundary]=dict(samples=samples,mean_watts=float(np.mean([x['watts'] for x in samples])))
core.original_coeff=original_coeff
stability=[];latencies=[];eng=engine(900,1001);long_reference=e.Front(a)
for i in range(1001):
 torch.cuda.synchronize();tick=time.perf_counter();s=eng.step(i);torch.cuda.synchronize();latencies.append(dict(frame_id=900+i,kind='full' if i%k==0 else 'predicted',seconds=time.perf_counter()-tick))
 finite=all(bool(torch.isfinite(v).all()) for v in s.values() if isinstance(v,torch.Tensor));assert finite
 ref=long_reference(*(seq[key][900+i] for key in ['pose','Rh','Th']));error=(s['world_xyz']-ref['world_xyz']).norm(dim=-1)
 stability.append(dict(frame_id=900+i,gaussians=20000,finite=True,lookahead=max(0,eng.gate.max_read-i),xyz_rmse_vs_original_m=float(error.square().mean().sqrt()),xyz_max_vs_original_m=float(error.max()),motion_group=str(groups[900+i])))
supplemental=[]
if name=='Full_K4':
 cases={p:dict(np.load(ROOT/'controlled'/(p+'.npz'))) for p in ['torso','head','left_leg','left_arm','right_leg','right_arm']}
 cases['stationary_tail19']={key:np.repeat(v[1400:1401],19,0) for key,v in raw.items()};cases['natural_tail19']={key:v[1400:1419] for key,v in raw.items()}
 for label,values in cases.items():
  # Register controlled inputs without computing their outputs in advance.
  tensors={key:torch.as_tensor(value) for key,value in values.items()}
  for key,v in tensors.items():
   for i in range(len(v)):alignment.cpu[v[i].data_ptr()]=values[key][i]
  eng=engine(0,len(tensors['pose']),tensors);reference=e.Front(a)
  for i in range(len(tensors['pose'])):
   s=eng.step(i);finite=all(bool(torch.isfinite(v).all()) for v in s.values() if isinstance(v,torch.Tensor));assert finite
   ref=reference(*(torch.as_tensor(values[key][i],device='cuda') for key in ['pose','Rh','Th']));error=(s['world_xyz']-ref['world_xyz']).norm(dim=-1)
   supplemental.append(dict(case=label,frame=i,frames=len(tensors['pose']),gaussians=20000,finite=True,lookahead=max(0,eng.gate.max_read-i),GT_available=False,xyz_rmse_vs_original_m=float(error.square().mean().sqrt()),xyz_max_vs_original_m=float(error.max())))
result=dict(protocol='BLACK-A128-20261103-r1',subject='black_skirt_a128',configuration=name,profile=saved['profile'],adapter_width=128,network=kind,K=k,mode=mode,threshold=threshold,quantile_scan=q if name.startswith('Gate_q') else None,deployed_training_quantile=.25,gaussians=20000,iteration=120000,checkpoint_sha256=a['asset_sha256'],student_sha256=core.file_hash(model/'frozen_v11_a128.pt'),parameter_count=params,parameter_bytes_fp32=params*4,quality=quality,timing=timing,power=powerdata,stability=stability,latency_diagnostics=latencies,supplemental=supplemental,bank_file_sha256=core.file_hash(bankpath) if bank is not None else None,bank_fit_frames=[0,1399] if bank is not None else None,bank_fit_K=k if bank is not None else None,bank_logical_bytes=sum(v.numel()*v.element_size() for key,v in bank.items() if isinstance(v,torch.Tensor) and not key.startswith('_')) if bank is not None else 0,bank_runtime_bytes=sum({v.untyped_storage().data_ptr():v.untyped_storage().nbytes() for v in bank.values() if isinstance(v,torch.Tensor)}.values()) if bank is not None else 0,bank_packing=bank.get('_deployment_packing') if bank is not None else None,max_xyz_diff_counter_vs_aligned_m=maxdiff,resolution=[W,H],camera=camera,motion_cut_deg=cut.tolist(),precision='FP32 highest; TF32 off',threads=4,interop_threads=1,reference_scope='development retest; student and teacher supervised on all1901 poses; bank fit0..1399',counter_scope='unfused common mathematical equation decomposition, Numba FK analytical21668/solve, SO3 residual120/joint/anchor; not GPU instruction or physical DRAM counts',input_scope='raw NPZ CPU inputs; real on-demand input and bone uploads timed',timing_scope='whole sequence synchronized wallclock,2warm+5timed, first/tail included, RGB8 GPU resident for rgb; no file IO/encoding/display/GT metrics',source_sha256={p.name:core.file_hash(p) for p in ROOT.glob('*.py')},completed_utc=datetime.datetime.now(datetime.timezone.utc).isoformat())
e.dump(dest,result);print('COMPLETE_CONFIG',name,timing['rgb']['fps_median'],flush=True)

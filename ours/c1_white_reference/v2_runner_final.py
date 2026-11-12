"""Frozen V11 two-subject evaluation. Server scratch only; results copied locally."""
import os,sys,json,time,csv,types,copy,hashlib,subprocess,datetime,ast,collections,gc,argparse
from pathlib import Path
os.environ['TORCH_HOME']='/root/autodl-tmp/experiment_data/pretrained/torch'
os.environ['TORCH_EXTENSIONS_DIR']='/root/.cache/torch_extensions'
os.environ['PATH']='/root/miniconda3/envs/mmlphuman/bin:'+os.environ.get('PATH','')
import codecs,numpy as np,torch,cv2
from scipy.spatial.transform import Rotation
from PIL import Image
sys.path.insert(0,str(Path(__file__).parent))
import core,network,temporal,packed_temporal
from dual_precision_v11 import install
from packed_components import install_packed_components,install_static_all_on_forward
from recenter_assets import apply as recenter
from flop_accounting import ArithmeticCounter
from torch.utils._pytree import tree_flatten
from torchmetrics.image.lpip import LearnedPerceptualImagePatchSimilarity
from torchmetrics.functional.image import structural_similarity_index_measure
import gsplat
torch.serialization.add_safe_globals([codecs.encode,np.core.multiarray.scalar,np.dtype,type(np.dtype('float32')),type(np.dtype('float64'))])
torch.set_num_threads(8);torch.set_num_interop_threads(1);torch.set_grad_enabled(False)
torch.backends.cuda.matmul.allow_tf32=False;torch.backends.cudnn.allow_tf32=False
torch.set_float32_matmul_precision('highest');torch.manual_seed(20261101);np.random.seed(20261101);cv2.setNumThreads(0)
network.PROFILES['medium_a40']=([63,192,128],40)
ROOT=Path('/tmp/v2_eval_20261101');D=Path('/root/autodl-tmp/experiment_data')
# K8 is explicitly requested as a sensitivity point; retain the same equations.
tp=Path(temporal.__file__);ts=tp.read_text();ts=ts.replace('k not in (1,2,4,6,10)','k not in (1,2,4,6,8,10)').replace('min(t+6,last)','min(t+self.gate.lookahead,last)');tp.write_text(ts)
safe_orig=core.safe_checkpoint
core.safe_checkpoint=lambda p,s:safe_orig(p,Path('/root/autodl-tmp/code/baseline'))
# Remove only diagnostic trace append from the deployed Student, as in V11 timing.
tree=ast.parse(Path(network.__file__).read_text())
class Strip(ast.NodeTransformer):
 def visit_Expr(self,node):
  if isinstance(node.value,ast.Call) and isinstance(node.value.func,ast.Attribute) and node.value.func.attr=='append' and ast.unparse(node.value.func.value)=='self.trace':return None
  return self.generic_visit(node)
tree=ast.fix_missing_locations(Strip().visit(tree));clean={};exec(compile(tree,network.__file__,'exec'),clean)
network.Student.forward=clean['Student'].forward

def dump(p,obj):
 tmp=p.with_suffix(p.suffix+'.tmp');tmp.write_text(json.dumps(obj,ensure_ascii=False,indent=2,allow_nan=False));tmp.replace(p)
def pack(x):
 if isinstance(x,torch.Tensor):return x.detach().cpu()
 if isinstance(x,dict):return {k:pack(v) for k,v in x.items()}
 return x
class Front:
 def __init__(self,a,net=None):
  self.a=a;self.inner=core.Frontend(a,net);self.network=net or types.SimpleNamespace(identity=lambda:'teacher_original_'+a['asset_sha256'])
 def __call__(self,p,r,t):return self.inner(p,r,t,representation='original')
 def bones(self,p,r,t):return self.inner.bones(p,r,t)

class Counter(ArithmeticCounter):
 def __init__(self):super().__init__();self.read_bytes=0;self.write_bytes=0;self.mac=0
 def __torch_dispatch__(self,func,types,args=(),kwargs=None):
  op=func._schema.name.split('::')[-1];xs,_=tree_flatten((args,kwargs or {}))
  self.read_bytes+=sum(t.numel()*t.element_size() for t in xs if isinstance(t,torch.Tensor))
  out=super().__torch_dispatch__(func,types,args,kwargs);ys,_=tree_flatten(out)
  self.write_bytes+=sum(t.numel()*t.element_size() for t in ys if isinstance(t,torch.Tensor))
  ts=[x for x in ys if isinstance(x,torch.Tensor) and x.is_floating_point()]
  if op=='mv' and ts:
   cost=2*ts[0].numel()*args[0].shape[-1];self.total+=cost;self.by_op[op]+=cost;self.unknown.pop(op,None)
  if op in ['add_','sub_','mul_','div_'] and ts:
   cost=ts[0].numel();self.total+=cost;self.by_op[op]+=cost;self.unknown.pop(op,None)
  if op in ['ceil_','floor_','round_','lerp_'] and ts:
   cost=ts[0].numel()*(3 if op=='lerp_' else 1);self.total+=cost;self.by_op[op]+=cost;self.unknown.pop(op,None)
  if op in ['scalar_tensor','masked_fill','masked_fill_','squeeze_','unsqueeze_']:self.unknown.pop(op,None)
  if op in ['mm','bmm','mv'] and ts:self.mac+=ts[0].numel()*args[0].shape[-1]
  elif op=='addmm' and ts:self.mac+=ts[0].numel()*args[1].shape[-1]
  return out

class HoldBone:
 def __init__(self,front,seq,mode):
  self.front=front;self.seq=seq;self.mode=mode;self.cached=None;self.anchor_bones=None;self.i=-1;self.kind=''
  if mode=='bone':
   topw,self.top=front.a['_weights'].topk(2,dim=1);ambiguity=topw[:,0]-topw[:,1]
   self.boundary=(ambiguity<=torch.quantile(ambiguity,.25)).nonzero().flatten()
   self.alpha=(topw[self.boundary,0]/topw[self.boundary].sum(1)).unsqueeze(1)
 def step(self,i):
  assert i==self.i+1;self.i=i
  p,r,t=(self.seq[k][i] for k in ['pose','Rh','Th'])
  if i%4==0:
   self.cached=self.front(p,r,t);self.kind='full'
   if self.mode=='bone':
    self.anchor_bones=self.front.bones(p,r,t);self.anchor_inverse=torch.linalg.inv(self.anchor_bones)
    xyz=self.cached['world_xyz'];self.homogeneous=torch.cat([xyz,torch.ones_like(xyz[:,:1])],1)
   return self.cached
  self.kind='predicted'
  if self.mode=='hold':return self.cached
  rel=self.front.bones(p,r,t)@self.anchor_inverse
  moved=torch.einsum('nij,nj->ni',rel[self.top[:,0]],self.homogeneous)[:,:3]
  ids=self.boundary
  if len(ids):
   other=torch.einsum('nij,nj->ni',rel[self.top[ids,1]],self.homogeneous[ids])[:,:3]
   moved[ids]=self.alpha*moved[ids]+(1-self.alpha)*other
  return {**self.cached,'world_xyz':moved}

CONFIGS=[('Original','original',1,None,'full'),('Compact','compact',1,None,'full'),('Gate_q0','compact',1,0.,'full'),('Gate_q25','compact',1,.25,'full'),('Compact_Gate','compact',1,.475,'full'),('Gate_q70','compact',1,.70,'full'),('Gate_q475','compact',1,.475,'full'),('Hold_K4','compact',4,.475,'hold'),('Bone_K4','compact',4,.475,'bone'),('Full_K4','compact',4,.475,'temporal'),('Full_K2','compact',2,.475,'temporal'),('Full_K8','compact',8,.475,'temporal'),('Temporal_only','original',4,None,'temporal')]

def run_subject(subject,section,smoke=False,retime=False,only_configs=None):
 white=subject.startswith('white_jacket');model='white_jacket_man_20k' if white else 'avrex_lbn1_full'
 folder=ROOT/subject;folder.mkdir(exist_ok=True)
 checkpoint=D/'models'/model/'chkpnt120000.pth';a=core.RealAssetProvider(ROOT).load(checkpoint,'cuda');a.pop('optimizer_states',None);a.pop('scheduler_states',None)
 assert len(a['_xyz'])==20000 and a['iteration']==120000
 rows=sorted(json.loads((checkpoint.parent/'poses.json').read_text()),key=lambda r:r['frame_id'])
 assert [r['frame_id'] for r in rows]==list(range(1901))
 allseq={k:torch.tensor(np.asarray([r[k] for r in rows]),device='cuda',dtype=torch.float32) for k in ['pose','Rh','Th']}
 saved=torch.load(ROOT/(subject+'_student.pt'),map_location='cuda',weights_only=True)
 assert saved['asset_sha256']==a['asset_sha256']
 profile=saved['profile'];width=int(saved['state']['w1'].shape[1]);network.PROFILES[profile]=([63,192,128],width)
 assert profile==('medium_a128' if subject=='white_jacket' else 'medium_a40')
 net=network.Student(300,profile,30,saved['state']['part_ids']).cuda();net.load_state_dict(saved['state']);net.eval()
 x=allseq['pose'][:1400,3:66];scores=[]
 for pose in x:scores.append(net.components(pose)[2])
 scores=torch.stack(scores)
 thresholds={str(q):float(torch.quantile(scores,q)) for q in [0.,.25,.475,.70]}
 thresholds['0.0']=float(scores.min())-1e-6
 # Keep the frozen deployment threshold distinct from fresh training-only scans.
 deployed=saved['training']['thresholds'].get('deployed',saved['training']['thresholds'].get('0.475'))
 pose=allseq['pose'].cpu().numpy().reshape(1901,-1,3)
 rot=Rotation.from_rotvec(pose[:,:22].reshape(-1,3)).as_matrix().reshape(1901,22,3,3)
 delta=Rotation.from_matrix((rot[1:]@rot[:-1].swapaxes(-1,-2)).reshape(-1,3,3)).magnitude().reshape(1900,22)
 intensity=np.r_[0,np.rad2deg(np.sqrt((delta**2).mean(1)))]
 cut=np.quantile(intensity[1401:1437],[1/3,2/3]);intensity_group=np.where(intensity<=cut[0],'low',np.where(intensity<=cut[1],'medium','high'))
 data=D/'datasets/thuman/subject02/subject02' if white else D/'datasets/avatarrex_lbn1';camera='cam00' if white else '22010710'
 calpath=data/('calibration.json' if white else 'calibration_full.json');cal=json.loads(calpath.read_text())[camera]
 K=np.asarray(cal['K'],dtype='float32').reshape(3,3);dist=np.asarray(cal['distCoeff'],dtype='float32')
 view=np.eye(4,dtype='float32');view[:3,:3]=np.asarray(cal['R']).reshape(3,3);view[:3,3]=np.asarray(cal['T']).reshape(3)
 def paths(i):return ((data/'images'/camera/f'{i:08d}.jpg',data/'masks'/camera/f'{i:08d}.jpg') if white else (data/camera/f'{i:08d}.jpg',data/camera/'mask/pha'/f'{i:08d}.jpg'))
 W,H=Image.open(paths(1800)[0]).size
 kp=torch.tensor(K,device='cuda')[None];vp=torch.tensor(view,device='cuda')[None];bg=torch.ones(1,3,device='cuda')
 protocol=dict(subject=subject,model=model,gaussians=20000,checkpoint_sha256=a['asset_sha256'],student_sha256=core.file_hash(ROOT/(subject+'_student.pt')),profile='medium_a40',train_frames=[0,1399],validation_frames=[1400,1436],test_frames=[1800,1900],timing_frames=[900,1900],teacher_training_frames=[0,1900],independent_test=False,thresholds=thresholds,motion_cut_deg=cut.tolist(),motion_definition='RMS SO(3) local rotation difference over first22 joints; cut tertiles from validation only',resolution=[W,H],camera=camera,LPIPS='VGG v0.1, full resolution, torchmetrics bundled learned calibration',SSIM='torchmetrics Gaussian sigma1.5 kernel11, full RGB, data_range1',color='RGB/255 no gamma; undistorted mask>128; white background',threads=8,interop_threads=1,tf32=False,precision='FP32 highest',torch=str(torch.__version__),gsplat=str(gsplat.__version__),seed=20261101,reference_scope='historical preselected development segments; teacher trained on0..1900',counter='executed tensor shape arithmetic equivalents; MAC=2 FLOP; CPU SO3 analytical60/joint; memory bytes per operator operands/results are logical, not DRAM traffic',network_comparison='same frozen weights, threshold-only scan; q0 includes gate evaluation; Compact is static all-on',files={p.name:core.file_hash(p) for p in ROOT.glob('*.py')})
 dump(folder/'protocol.json',protocol)
 manifest=[]
 for i in range(1901):
  ip,mp=paths(i);manifest.append(dict(subject=subject,frame_id=i,split='train_fit' if i<1400 else 'validation' if i<1437 else 'test' if i>=1800 else 'unused_quality',timing_included=i>=900,GT_available=ip.exists() and mp.exists(),motion_deg=float(intensity[i]),motion_group=str(intensity_group[i]),image=str(ip),mask=str(mp)))
 dump(folder/'frame_manifest.json',manifest)
 lpips=LearnedPerceptualImagePatchSimilarity(net_type='vgg',normalize=True).cuda().eval()
 def render(s):
  return gsplat.rasterization(means=s['world_xyz'],quats=None,scales=None,opacities=s['opacity'],colors=(s['sh0'][:,0]*.28209479177387814+.5).clamp_min(0),viewmats=vp,Ks=kp,width=W,height=H,near_plane=.1,packed=False,backgrounds=bg,covars=s['world_covariance'])[0][0].clamp(0,1)
 def gt(i):
  ip,mp=paths(i);im=cv2.cvtColor(cv2.imread(str(ip)),cv2.COLOR_BGR2RGB);mask=cv2.imread(str(mp),cv2.IMREAD_GRAYSCALE)
  if np.abs(dist).sum()>=1e-4:im=cv2.undistort(im,K,dist);mask=cv2.undistort(mask,K,dist)
  mask=mask>128;im=im.astype('float32')/255;im[~mask]=1
  return torch.tensor(im,device='cuda'),torch.tensor(mask,device='cuda')
 protocol['profile']=profile;protocol['adapter_width']=width;protocol['deployed_threshold']=deployed
 protocol['deployed_skip_on_calibration']=float((scores<deployed).float().mean())
 protocol['student_training_frames']=saved['training'].get('train_frames',saved['training'].get('protocol',{}).get('train_frame_ids'))
 if isinstance(protocol['student_training_frames'],list) and len(protocol['student_training_frames'])>10:protocol['student_training_frames']=[min(protocol['student_training_frames']),max(protocol['student_training_frames'])]
 protocol['original_gate_training_quantile']=saved['training'].get('protocol',{}).get('gate_training_quantile',.475)
 protocol['threshold_label_warning']='a128 original protocol says training quantile .25 while serialized threshold dictionary also labels deployed as0.475; preserve deployed threshold and measure q.475 scan separately' if width==128 else None
 protocol['gpu']=torch.cuda.get_device_name();protocol['driver']=subprocess.check_output(['nvidia-smi','--query-gpu=driver_version','--format=csv,noheader'],text=True).strip();protocol['python']=sys.version
 dump(folder/'protocol.json',protocol)
 choices=CONFIGS[:7] if section=='b1' else CONFIGS[7:] if section=='b2' else CONFIGS
 if only_configs:choices=[c for c in choices if c[0] in only_configs]
 if smoke:choices=CONFIGS[:2]
 for name,kind,k,q,mode in choices:
  dest=folder/(name+('_smoke' if smoke else '')+'.json')
  previous=json.loads(dest.read_text()) if dest.exists() else None
  if previous is not None and not retime:print('SKIP_COMPLETE',subject,name,flush=True);continue
  if retime and previous is None:continue
  if name=='Gate_q475' and thresholds['0.475']==deployed and (folder/'Compact_Gate.json').exists() and not retime:
   alias=json.loads((folder/'Compact_Gate.json').read_text());alias['configuration']=name
   for r in alias['quality']:r['configuration']=name
   alias['identical_configuration_reuse']='Same frozen network, exact same scalar threshold, same inputs/backend; reuse measured Compact_Gate record rather than claim a new run'
   dump(dest,alias);print('REUSE_EXACT_GATE_CONFIGURATION',subject,name,flush=True);continue
  gc.collect();torch.cuda.empty_cache()
  if kind=='original':front=Front(a);param_count=sum(v.numel() for v in a['encoder_feat_params'].values());threshold=None
  else:
   n=network.Student(300,profile,30,saved['state']['part_ids']).cuda();n.load_state_dict(saved['state']);n.eval();threshold=None if q is None else thresholds[str(q)] if name.startswith('Gate_q') else deployed;n.threshold=threshold
   asset=dict(a)
   if 'offline_recenter_coeff' in saved:recenter(asset,saved['offline_recenter_coeff'],n)
   if q is None:install_static_all_on_forward(n)
   else:install_packed_components(n)
   identity=n.identity();n.identity=lambda:identity
   front=Front(asset,n);param_count=sum(v.numel() for v in n.parameters())
  bank=None;bank_sha=None
  if mode=='temporal':
   install(temporal,fit_k=k,ridge=.0005);packed_temporal.install(temporal)
   bp=folder/f'{name}_bank8.pt'
   if bp.exists():bank=torch.load(bp,map_location='cuda',weights_only=True)
   else:
    print('FIT_BANK',subject,name,'train0..1399',flush=True)
    if kind!='original':front.offline_teacher=core.Frontend(a)
    bank=temporal.fit_residual(front,{key:v[:1400] for key,v in allseq.items()},8)
    torch.save(pack(bank),bp)
   import gzip
   compressed=bp.with_suffix('.pt.gz')
   if not compressed.exists():
    with bp.open('rb') as source,gzip.open(compressed,'wb',compresslevel=6) as target:
     import shutil;shutil.copyfileobj(source,target)
   assert bank['frontend_identity']==front.network.identity() and bank['fit_frames']==1400 and bank['fit_anchor_interval']==k
   bank_sha=core.file_hash(bp);packed_temporal.prepare(front,bank)
  def engine(seq):return temporal.Temporal(front,seq,bank,k,lookahead=3 if k==4 else 2 if k==2 else 5) if mode=='temporal' else HoldBone(front,seq,mode) if mode in ['hold','bone'] else None
  def step(eng,seq,i):return eng.step(i) if eng else front(*(seq[key][i] for key in ['pose','Rh','Th']))
  quality=[] if not retime else previous['quality'];operators=collections.Counter() if not retime else collections.Counter(previous['operators']);observed_adapters=[]
  if kind=='compact' and threshold is not None:
   adapter_original=front.network.adapter
   def observed_adapter(selected,ids):observed_adapters.append(len(ids));return adapter_original(selected,ids)
   front.network.adapter=observed_adapter
  for split,start,length in ([] if retime else [('validation',1400,37),('test',1800,101)]):
   if smoke:length=2
   seq={key:v[start:start+length] for key,v in allseq.items()};eng=engine(seq)
   for j in range(length):
    i=start+j;bone_before=front.inner.counts['bone_solve'];full_before=front.inner.counts['full_frontend'];observed_adapters.clear();meter=Counter()
    with meter:s=step(eng,seq,j)
    assert not meter.unknown,dict(meter.unknown)
    bones=front.inner.counts['bone_solve']-bone_before
    total=meter.total+60*len(a['joint_parents'])*bones
    if mode=='temporal' and j%k:total+=120*21*(2 if len(eng.trace[-1]['temporal_anchor_frames'])==2 else 1)
    operators.update(meter.by_op)
    assert all(torch.isfinite(v).all() for key,v in s.items() if isinstance(v,torch.Tensor)),(name,i)
    pred=render(s);g,m=gt(i);err=(pred.double()-g.double()).square();mse=float(err.mean());fg=float(err[m].mean())
    p4=pred.permute(2,0,1)[None];g4=g.permute(2,0,1)[None]
    percept=float(lpips(p4,g4));lpips.reset();ssim=float(structural_similarity_index_measure(p4,g4,data_range=1.))
    active=300 if kind=='original' or threshold is None else int((front.network.components(seq['pose'][j,3:66])[2]>=threshold).sum())
    quality.append(dict(subject=subject,configuration=name,split=split,frame_id=i,local_frame=j,kind='full' if j%k==0 or k==1 else 'predicted',motion_deg=float(intensity[i]),motion_group=str(intensity_group[i]),psnr=-10*np.log10(max(mse,1e-30)),foreground_psnr=-10*np.log10(max(fg,1e-30)),ssim=ssim,lpips=percept,mse=mse,flop_equivalents=total,matmul_mac=meter.mac,logical_operator_read_bytes=meter.read_bytes,logical_operator_write_bytes=meter.write_bytes,active_adapters=active,output_gaussian_bytes=sum(s[x].numel()*s[x].element_size() for x in ['world_xyz','world_covariance','opacity','sh0']),gaussian_count=len(s['world_xyz']),xyz_sha256=hashlib.sha256(s['world_xyz'].cpu().numpy().tobytes()).hexdigest(),lookahead=max(0,eng.gate.max_read-j) if mode=='temporal' else 0,saturation=eng.saturation if mode=='temporal' else 0))
    quality[-1]['full_frontend_calls']=front.inner.counts['full_frontend']-full_before
    quality[-1]['executed_adapter_evaluations']=sum(observed_adapters) if kind=='compact' and threshold is not None else 300*quality[-1]['full_frontend_calls'] if kind=='compact' else 0
    cached=eng.cache if mode=='temporal' else {'state':eng.cached} if eng is not None else {}
    leaves,_=tree_flatten(cached);storages={v.untyped_storage().data_ptr():v.untyped_storage().nbytes() for v in leaves if isinstance(v,torch.Tensor)}
    quality[-1]['cache_tensor_bytes']=sum(storages.values())
    if j%25==0:print('QUALITY',subject,name,split,j,quality[-1]['psnr'],flush=True)
   del eng
  if kind=='compact' and threshold is not None:front.network.adapter=adapter_original
  # Separate per-frame latency diagnostics: no arithmetic instrumentation/metrics.
  seq={key:v[900:1901] for key,v in allseq.items()};diag=engine(seq);latencies=[];gate_times=[];stability=[];long_reference=Front(a)
  for i in range(0 if retime else 1001 if not smoke else 2):
   torch.cuda.synchronize();tick=time.perf_counter();state=step(diag,seq,i);torch.cuda.synchronize()
   latencies.append(dict(frame_id=900+i,kind='full' if i%k==0 else 'predicted',seconds=time.perf_counter()-tick))
   assert all(torch.isfinite(state[key]).all() for key in ['world_xyz','world_covariance','opacity','sh0'])
   if mode!='full':
    reference=long_reference(*(seq[key][i] for key in ['pose','Rh','Th']))
    error=(state['world_xyz']-reference['world_xyz']).norm(dim=-1)
    stability.append(dict(subject=subject,configuration=name,frame_id=900+i,kind='full' if i%k==0 else 'predicted',finite=True,gaussians=len(state['world_xyz']),xyz_rmse_vs_original_m=float(error.square().mean().sqrt()),xyz_max_vs_original_m=float(error.max()),motion_group=str(intensity_group[900+i]),GT_quality=False))
   if i<101 and kind=='compact' and threshold is not None:
    h=torch.stack([tr(seq['pose'][i,3:66]) for tr in front.network.trunks]);torch.cuda.synchronize();tick=time.perf_counter()
    score=front.network.gate(torch.cat([front.network.summary(h)[front.network.part_ids],front.network.embedding.weight],-1)).squeeze(-1)
    ids=(score>=threshold).nonzero().flatten();torch.cuda.synchronize();gate_times.append(time.perf_counter()-tick)
  del diag
  rounds=1 if smoke else 7;timings=[];power=None;pf=None;ppath=folder/(name+'_power.csv');nframes=3 if smoke else 1001
  for rep in range(rounds):
   eng=engine(seq)
   if rep==2:
    pf=ppath.open('w');power=subprocess.Popen(['nvidia-smi','--query-gpu=timestamp,power.draw,utilization.gpu','--format=csv,noheader,nounits','-lms','100'],stdout=pf,stderr=subprocess.DEVNULL)
   full_before=front.inner.counts['full_frontend'];torch.cuda.synchronize();twall=time.time();tick=time.perf_counter()
   with torch.inference_mode():
    for i in range(nframes):s=step(eng,seq,i)
   torch.cuda.synchronize();elapsed=time.perf_counter()-tick;endwall=time.time()
   if rep>=2 or smoke:timings.append(dict(round=rep-2 if not smoke else 0,seconds=elapsed,frames=nframes,start_unix=twall,end_unix=endwall,fps=nframes/elapsed,full_frontend_calls=front.inner.counts['full_frontend']-full_before))
   del eng
  if power:power.terminate();power.wait();pf.close()
  samples=[]
  if ppath.exists():
   for line in ppath.read_text().splitlines():
    ts,w,util=[x.strip() for x in line.split(',')];stamp=datetime.datetime.strptime(ts,'%Y/%m/%d %H:%M:%S.%f').timestamp()
    if any(t['start_unix']<=stamp<=t['end_unix'] for t in timings):samples.append(dict(timestamp=ts,watts=float(w),gpu_utilization=float(util)))
  avgpower=float(np.mean([x['watts'] for x in samples])) if samples else None
  weights_per_anchor=param_count*4 if kind=='original' or threshold is None else None
  for row in quality:
   row.setdefault('full_frontend_calls',1 if row['kind']=='full' else 0)
   row.setdefault('executed_adapter_evaluations',row['active_adapters'] if kind=='compact' and row['kind']=='full' else 0)
   if kind=='compact' and threshold is not None:
    adapter_elements=row['active_adapters']*(width*128+width+30*width+30)
    base=sum(v.numel() for n,v in front.network.named_parameters() if n not in ['w1','w2','b1','b2'])
    row['mlp_weight_demand_bytes']=(base*row['full_frontend_calls']+row['executed_adapter_evaluations']*(width*128+width+30*width+30))*4
   else:row['mlp_weight_demand_bytes']=weights_per_anchor*row['full_frontend_calls']
  supplemental=[]
  if name=='Full_K4' and not retime:
   cases={}
   source=D/'experiments/recent/single_part_benchmark_20261029'/model
   for part in ['torso','head','left_leg','left_arm','right_leg','right_arm']:
    raw=np.load(source/(part+'.npz'));cases['controlled_'+part]={key:torch.tensor(raw[key],device='cuda') for key in ['pose','Rh','Th']}
   cases['stationary_tail19']={key:v[1400:1401].repeat((19,)+(1,)*(v.ndim-1)) for key,v in allseq.items()}
   cases['natural_motion_tail19']={key:v[1400:1419] for key,v in allseq.items()}
   for label,cseq in cases.items():
    ce=engine(cseq);reference=Front(a)
    for i in range(len(cseq['pose'])):
     out=ce.step(i);ref=reference(*(cseq[key][i] for key in ['pose','Rh','Th']))
     assert all(torch.isfinite(out[key]).all() for key in ['world_xyz','world_covariance','opacity','sh0'])
     diff=(out['world_xyz']-ref['world_xyz']).norm(dim=-1)
     supplemental.append(dict(subject=subject,case=label,frame=i,frames=len(cseq['pose']),kind=ce.trace[-1]['kind'],lookahead=max(0,ce.gate.max_read-i),xyz_rmse_vs_original_m=float(diff.square().mean().sqrt()),xyz_max_vs_original_m=float(diff.max()),saturation=ce.saturation,GT_available=False,gaussians=len(out['world_xyz']),finite=True,source='controlled historical motion inputs or validation-derived repeat/tail; performance/stability only'))
    del ce
  result=dict(subject=subject,configuration=name,network=kind,K=k,quantile=q,threshold=threshold,mode=mode,parameter_count=param_count,parameter_bytes_fp32=param_count*4,bank_sha256=bank_sha,bank_fit_frames=[0,1399] if bank is not None else None,bank_fit_K=k if bank is not None else None,bank_residual_target='original_teacher' if bank is not None else None,bank_deployment_bytes=sum(v.numel()*v.element_size() for key,v in bank.items() if isinstance(v,torch.Tensor) and not key.startswith('_')) if bank is not None else 0,quality=quality,supplemental=supplemental,operators=dict(operators),timings=timings,fps_median=nframes/float(np.median([t['seconds'] for t in timings])),warmup_rounds=2 if not smoke else 0,timed_rounds=len(timings),latency_diagnostics=latencies,gate_compaction_seconds_mean=float(np.mean(gate_times)) if gate_times else None,power_samples=samples,mean_gpu_board_watts=avgpower,power_boundary='nvidia-smi whole RTX4090 board,100ms polling; samples restricted to timed sequence windows',frontend_boundary='pose_to_Gaussian, bone CPU/GPU and scheduling included; assets/fit/metrics/render/IO excluded; input pose arrays already on GPU; necessary bone transfers inside front included',weight_dram_model='logical MLP demand; resident model lower bound0 bytes/frame, full-stream upper bound demand; not hardware DRAM counters')
  result['stability']=stability;result['source_sha256']=core.file_hash(Path(__file__))
  result['profile']=profile;result['adapter_width']=width
  result['quantile_scan']=q if name.startswith('Gate_q') else None
  result['frozen_gate_training_quantile']=protocol['original_gate_training_quantile'] if threshold is not None else None
  result['bank_runtime_tensor_bytes']=sum({v.untyped_storage().data_ptr():v.untyped_storage().nbytes() for v in bank.values() if isinstance(v,torch.Tensor)}.values()) if bank is not None else 0
  result['bank_packing']=bank.get('_deployment_packing') if bank is not None else None
  result['execution_mode']='torch.inference_mode for serial timed sequences; no_grad for diagnostics and quality'
  if retime:
   result['latency_diagnostics']=previous['latency_diagnostics'];result['gate_compaction_seconds_mean']=previous.get('gate_compaction_seconds_mean');result['stability']=previous.get('stability',[]);result['supplemental']=previous.get('supplemental',[])
   result['prior_timing_diagnostic']=previous['timings']
  dump(dest,result);print('COMPLETE_CONFIG',subject,name,result['fps_median'],flush=True)
  del bank,front
  if kind=='compact':del n
 print('COMPLETE_SUBJECT',subject,section,flush=True)

if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('--model',choices=['white_jacket','white_jacket_a40','black_skirt','all'],default='all');p.add_argument('--section',choices=['b1','b2','all'],default='all');p.add_argument('--smoke',action='store_true');p.add_argument('--retime',action='store_true');p.add_argument('--configs',nargs='+');args=p.parse_args()
 for subject in (['white_jacket','black_skirt','white_jacket_a40'] if args.model=='all' else [args.model]):run_subject(subject,args.section,args.smoke,args.retime,args.configs)

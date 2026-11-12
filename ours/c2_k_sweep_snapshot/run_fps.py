"""Standalone V11 benchmark. Full online bone work is included in wall time."""
from pathlib import Path
import argparse,ast,codecs,datetime,gzip,hashlib,inspect,io,json,os,platform,sys,textwrap,time,types
import numpy as np
import torch
import core,network,temporal,packed_temporal
from dual_precision_v11 import install
from packed_components import install_packed_components
from recenter_assets import apply as recenter

P=Path(__file__).resolve().parent;D=Path('/root/autodl-tmp/experiment_data')
os.environ['PATH']=str(Path(sys.executable).parent)+os.pathsep+os.environ.get('PATH','')
os.environ.setdefault('TORCH_EXTENSIONS_DIR','/root/.cache/torch_extensions')
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--subject',choices=['black_skirt','black_skirt_a128','black_skirt_a40','white_jacket','white_jacket_a40'],default='black_skirt')
p.add_argument('--boundary',choices=['frontend','rgb','both'],default='frontend')
p.add_argument('--input-source',choices=['smpl_npz','poses_json'],default='smpl_npz')
p.add_argument('--bone-device',choices=['cpu','gpu'],default='cpu')
p.add_argument('--alignment',choices=['baseline','legacy'],default='baseline')
p.add_argument('--quality-check',action='store_true',help='Untimed paired GT PSNR before/after baseline alignment')
p.add_argument('--student',type=Path);p.add_argument('--bank',type=Path)
p.add_argument('--out',type=Path,required=True)
args=p.parse_args()
torch.serialization.add_safe_globals([codecs.encode,np.core.multiarray.scalar,np.dtype,type(np.dtype('float32')),type(np.dtype('float64'))])
torch.set_grad_enabled(False);torch.set_float32_matmul_precision('highest')
torch.backends.cuda.matmul.allow_tf32=False;torch.backends.cudnn.allow_tf32=False
torch.set_num_threads(4 if args.bone_device=='cpu' else 8);torch.set_num_interop_threads(1)
def sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
original_safe=core.safe_checkpoint
core.safe_checkpoint=lambda path,source:original_safe(path,Path('/root/autodl-tmp/code/baseline'))
white=args.subject.startswith('white');width=128 if args.subject in ['white_jacket','black_skirt','black_skirt_a128'] else 40
model=D/'models'/('white_jacket_man_20k' if white else 'avrex_lbn1_full')
dataset=D/('datasets/thuman/subject02/subject02' if white else 'datasets/avatarrex_lbn1')
student=args.student or model/f'frozen_v11_a{width}.pt'
bankpath=args.bank or model/f'v11_K4_a{width}_bank8.pt.gz'
a=core.RealAssetProvider(P).load(model/'chkpnt120000.pth','cuda')
a.pop('optimizer_states',None);a.pop('scheduler_states',None)
assert len(a['_xyz'])==20000 and a['iteration']==120000
saved=torch.load(student,map_location='cuda',weights_only=True)
assert saved['asset_sha256']==a['asset_sha256']
profile=saved['profile'];network.PROFILES[profile]=([63,192,128],width)
net=network.Student(300,profile,30,saved['state']['part_ids']).cuda();net.load_state_dict(saved['state']);net.eval()
net.threshold=saved['training']['thresholds'].get('deployed',saved['training']['thresholds'].get('0.475'))
if 'offline_recenter_coeff' in saved:recenter(a,saved['offline_recenter_coeff'],net)
install_packed_components(net)
def forbidden(*unused,**kwargs):raise AssertionError('Teacher MLP fallback forbidden during V11 inference')
core.original_coeff=forbidden
class Front(core.Frontend):
 def __call__(self,pose,rh,th):return super().__call__(pose,rh,th,representation='original')
front=Front(a,net)
bankbytes=gzip.decompress(bankpath.read_bytes()) if bankpath.suffix=='.gz' else bankpath.read_bytes()
bank=torch.load(io.BytesIO(bankbytes),map_location='cuda',weights_only=True)
assert bank['residual_bits']==8 and bank['cache_precision']=='FP32'
assert bank.get('fit_anchor_interval',4)==4
install(temporal,fit_k=4,ridge=.0005);packed_temporal.install(temporal);packed_temporal.prepare(front,bank)
if args.input_source=='smpl_npz':
 sm=np.load(dataset/'smpl_params.npz')
 pose=np.concatenate([sm['global_orient'],sm['body_pose'],np.zeros((len(sm['body_pose']),9)),sm['left_hand_pose'],sm['right_hand_pose']],axis=1).astype('float32')
 raw=dict(pose=pose,Rh=np.repeat(np.eye(3,dtype='float32')[None],len(pose),axis=0),Th=sm['transl'].astype('float32'))
 input_files={str(dataset/'smpl_params.npz'):sha(dataset/'smpl_params.npz')}
else:
 rows=sorted(json.loads((model/'poses.json').read_text()),key=lambda r:r['frame_id'])
 assert [r['frame_id'] for r in rows]==list(range(len(rows)))
 raw={key:np.asarray([r[key] for r in rows],dtype='float32') for key in ['pose','Rh','Th']}
 input_files={str(model/'poses.json'):sha(model/'poses.json')}
assert len(raw['pose'])>=1901
seqall={key:torch.tensor(value[:1901],dtype=torch.float32,device='cuda') for key,value in raw.items()}
assert seqall['pose'].shape[1]==len(a['joint_parents'])*3
alignment=None
def engine(start,n):
 if alignment is not None:alignment.reset()
 return temporal.Temporal(front,{key:value[start:start+n] for key,value in (alignment.cpu_sequence if alignment is not None else seqall).items()},bank,4,lookahead=3)
def signature(state):
 h=hashlib.sha256()
 for key,value in sorted(state.items()):
  if isinstance(value,torch.Tensor):h.update(key.encode());h.update(value.detach().cpu().numpy().tobytes())
 return h.hexdigest()
def quantize_no_diagnostic(x,bits,scale,offset=0,signed=True):
 lo,hi=(-(1<<(bits-1)),(1<<(bits-1))-1) if signed else (0,(1<<bits)-1)
 return torch.round((x-offset)/scale).clamp(lo,hi).to(torch.int32),0
# Prove both removed diagnostics have no effect before accepting timings.
with torch.inference_mode():
 reference=[];gpu_reference=[];placement_errors={}
 for start,n in [(1400,37),(1800,101)]:
  e=engine(start,n)
  for i in range(n):
   state=e.step(i);reference.append(signature(state))
   if args.bone_device=='cpu':gpu_reference.append({k:v.detach().clone() for k,v in state.items() if isinstance(v,torch.Tensor)})
 if args.bone_device=='cpu':
  joints_cpu=a['t_joints'].cpu();parents_cpu=a['joint_parents'].cpu();inverse_cpu=a['inverse_bind'].cpu()
  def cpu_bones(self,pose,rh,th):
   self.counts['bone_solve']+=1
   G=core.fk(pose,joints_cpu,parents_cpu)@inverse_cpu
   root=torch.eye(4,dtype=joints_cpu.dtype);root[:3,:3]=rh.cpu();root[:3,3]=th.cpu()
   return (root[None]@G).to(a['_xyz'].device)
  front.bones=types.MethodType(cpu_bones,front);reference=[];index=0
  for start,n in [(1400,37),(1800,101)]:
   e=engine(start,n)
   for i in range(n):
    state=e.step(i);reference.append(signature(state))
    for key,value in gpu_reference[index].items():placement_errors[key]=max(placement_errors.get(key,0),float((state[key]-value).abs().max()))
    index+=1
  assert all(error<=(1e-4 if key=='world_xyz' else 2e-5) for key,error in placement_errors.items()),placement_errors
  del gpu_reference
 tree=ast.parse(textwrap.dedent(inspect.getsource(type(net).forward)))
 class Strip(ast.NodeTransformer):
  def visit_Expr(self,node):
   if isinstance(node.value,ast.Call) and isinstance(node.value.func,ast.Attribute) and ast.unparse(node.value.func.value)=='self.trace' and node.value.func.attr=='append':return None
   return self.generic_visit(node)
 tree=ast.fix_missing_locations(Strip().visit(tree));env={'torch':torch}
 exec(compile(tree,'no_diagnostic_readback','exec'),env);net.forward=types.MethodType(env['forward'],net)
 temporal.quantize=quantize_no_diagnostic;candidate=[]
 for start,n in [(1400,37),(1800,101)]:
  e=engine(start,n)
  for i in range(n):candidate.append(signature(e.step(i)))
 assert reference==candidate
net.trace.clear()
result=dict(protocol='V11-FPS-20261103-r4' if args.alignment=='baseline' else 'V11-FPS-20261101-r2',subject=args.subject,gaussians=20000,profile=profile,threshold=net.threshold,K=4,residual_bits=8,cache='FP32',input_source=args.input_source,input_files_sha256=input_files,input_tensor_sha256={key:hashlib.sha256(value.cpu().numpy().tobytes()).hexdigest() for key,value in seqall.items()},checkpoint_sha256=a['asset_sha256'],student_sha256=sha(student),bank_file_sha256=sha(bankpath),bank_uncompressed_sha256=hashlib.sha256(bankbytes).hexdigest(),diagnostic_removal_all_tensors_bit_identical_frames=138,precision='FP32 highest; TF32 disabled',environment=dict(python=sys.version,torch=str(torch.__version__),scipy=__import__('scipy').__version__,numpy=np.__version__,platform=platform.platform(),cpu_model=next(line.split(':',1)[1].strip() for line in Path('/proc/cpuinfo').read_text().splitlines() if line.startswith('model name')),cpu_affinity=sorted(os.sched_getaffinity(0)),interop_threads=1,gpu=torch.cuda.get_device_name(),driver=None),source_sha256={name:sha(P/name) for name in [Path(__file__).name,'core.py','network.py','temporal.py','dual_precision_v11.py','packed_components.py','packed_temporal.py','recenter_assets.py','baseline_alignment.py'] if (P/name).exists()},records=[],timing='synchronized whole sequence wall time; engine creation and full online bone/FK, CPU/GPU transfers and scheduling included; 2 warmups and 5 timed sequences; 1001/median(seconds)',excludes='loading, training/bank fit, static packing, quality metrics, logging, file IO, power polling; RGB excluded only for frontend boundary')
import subprocess
result['bone_device']=args.bone_device
result['bone_placement_comparison_frames']=138 if args.bone_device=='cpu' else 0
result['bone_placement_max_absolute_errors']=placement_errors
result['bone_placement_tolerance']='XYZ<=1e-4 m; other tensors<=2e-5; CPU/GPU are tolerance-equivalent, not necessarily bit-identical'
result['environment']['driver']=subprocess.check_output(['nvidia-smi','--query-gpu=driver_version,pci.bus_id','--format=csv,noheader'],text=True).strip()
render=None
if args.boundary in ['rgb','both']:
 import gsplat
 camera='cam00' if white else '22010710';cal=json.loads((dataset/('calibration.json' if white else 'calibration_full.json')).read_text())[camera]
 W,H=map(int,cal['imgSize']);view=np.eye(4,dtype='float32');view[:3,:3]=np.asarray(cal['R']).reshape(3,3);view[:3,3]=np.asarray(cal['T']).reshape(3)
 vp=torch.tensor(view,device='cuda')[None];kp=torch.tensor(np.asarray(cal['K'],dtype='float32').reshape(3,3),device='cuda')[None];bg=torch.ones(1,3,device='cuda')
 def render(state):
  colors=(state['sh0'][:,0]*.28209479177387814+.5).clamp_min(0)
  return gsplat.rasterization(means=state['world_xyz'],quats=None,scales=None,opacities=state['opacity'],colors=colors,viewmats=vp,Ks=kp,width=W,height=H,near_plane=.1,packed=False,backgrounds=bg,covars=state['world_covariance'])[0][0]
 result['rgb']=dict(gsplat=gsplat.__version__,camera=camera,resolution=[W,H])

result['alignment']=args.alignment
if args.alignment=='baseline':
 assert args.bone_device=='cpu','Baseline alignment uses official CPU FK; select legacy for GPU comparison'
 before_alignment=[]
 with torch.inference_mode():
  for start,n in [(1400,37),(1800,101)]:
   e=engine(start,n)
   for i in range(n):before_alignment.append({k:v.clone() for k,v in e.step(i).items() if isinstance(v,torch.Tensor)})
 from baseline_alignment import Alignment
 alignment=Alignment(core,temporal,front,seqall,raw)
 errors={};rgb_mse=[];rgb_max=0;index=0;quality=[]
 if args.quality_check:
  assert render is not None,'GT check requires RGB boundary'
  import cv2
  cv2.setNumThreads(0)
  intrinsic=np.asarray(cal['K'],dtype='float32').reshape(3,3);distortion=np.asarray(cal['distCoeff'],dtype='float32')
  def ground_truth(frame):
   ip=dataset/'images'/camera/f'{frame:08d}.jpg' if white else dataset/camera/f'{frame:08d}.jpg'
   mp=dataset/'masks'/camera/f'{frame:08d}.jpg' if white else dataset/camera/'mask/pha'/f'{frame:08d}.jpg'
   image=cv2.cvtColor(cv2.imread(str(ip)),cv2.COLOR_BGR2RGB);mask=cv2.imread(str(mp),cv2.IMREAD_GRAYSCALE)
   if np.abs(distortion).sum()>=1e-4:image=cv2.undistort(image,intrinsic,distortion);mask=cv2.undistort(mask,intrinsic,distortion)
   image=image.astype('float32')/255;image[mask<=128]=1
   return torch.tensor(image,device='cuda')
 with torch.inference_mode():
  for start,n in [(1400,37),(1800,101)]:
   e=engine(start,n)
   for i in range(n):
    state=e.step(i);old=before_alignment[index]
    for k,v in old.items():errors[k]=max(errors.get(k,0),float((state[k]-v).abs().max()))
    if render is not None:
     previous=render(old).clamp(0,1);current=render(state).clamp(0,1)
     difference=previous-current
     rgb_mse.append(float(difference.square().mean()));rgb_max=max(rgb_max,float(difference.abs().max()))
     if args.quality_check:
      gt=ground_truth(start+i);old_psnr=float(-10*torch.log10((previous-gt).square().mean()));new_psnr=float(-10*torch.log10((current-gt).square().mean()))
      quality.append(dict(frame=start+i,split='validation' if start==1400 else 'development_test',old_psnr=old_psnr,aligned_psnr=new_psnr,delta_psnr=new_psnr-old_psnr))
    index+=1
 assert all(v<=(1e-4 if k=='world_xyz' else 2e-5) for k,v in errors.items()),errors
 result['baseline_alignment_proof']=dict(frames=138,max_absolute_tensor_errors=errors,xyz_tolerance_m=1e-4,other_tolerance=2e-5,rgb_comparison_frames=len(rgb_mse),rgb_mean_mse=float(np.mean(rgb_mse)) if rgb_mse else None,rgb_max_absolute_error=rgb_max,network_gate_and_temporal_equations_unchanged=True,lookahead=3,online_bone_solves_expected=1001,teacher_fallback_forbidden=True)
 result['alignment_quality_comparison']=quality
 result['baseline_primitives']=dict(bones='official CPU SciPy + Numba',covariance='official gsplat quat_scale_to_covar_preci',input='CPU resident raw inputs; real online CPU-to-GPU uploads inside InputGate.read and timing, on first demand; no FK or rotations precomputed',cache='bounded 8 input frames; on demand, reset for every sequence',rotation_delta='same FP16 roundtrip then SciPy SO3; reuse deterministic rotations within frame window')
 del before_alignment
result['rgb_output']='GPU-resident contiguous HWC RGB uint8; clamp*255 then byte' if render is not None else None

args.out.parent.mkdir(parents=True,exist_ok=True)
for boundary in (['frontend','rgb'] if args.boundary=='both' else [args.boundary]):
 threads=4 if args.bone_device=='cpu' or boundary=='rgb' else 8;torch.set_num_threads(threads);rounds=[]
 with torch.inference_mode():
  for rep in range(7):
   before=front.counts.copy();torch.cuda.synchronize();start_unix=time.time();start=time.perf_counter();e=engine(900,1001)
   for i in range(1001):
    state=e.step(i)
    if boundary=='rgb':frame=(render(state).clamp(0,1)*255).byte().contiguous()
   torch.cuda.synchronize();seconds=time.perf_counter()-start
   calls=front.counts['full_frontend']-before['full_frontend']
   bone_calls=front.counts['bone_solve']-before['bone_solve']
   assert calls==251 and bone_calls==(1001 if alignment is not None else 1252) and e.predicted==750 and state['world_xyz'].shape==(20000,3)
   if rep>=2:rounds.append(dict(round=rep-2,seconds=seconds,start_unix=start_unix,end_unix=time.time(),full_frontend_calls=calls,bone_calls=bone_calls,predicted_frames=e.predicted))
   del e
 record=dict(boundary='pose_to_gaussian' if boundary=='frontend' else 'pose_to_rgb',frames=1001,start=900,threads=threads,warmups=2,rounds=rounds,fps_median=1001/float(np.median([r['seconds'] for r in rounds])))
 result['records'].append(record);args.out.write_text(json.dumps(result,indent=2));print(json.dumps(record),flush=True)
# No finite checks or quality computations in the timed loop.
with torch.inference_mode():
 e=engine(900,1001)
 for i in range(1001):
  state=e.step(i)
  assert state['world_xyz'].shape==(20000,3) and all(torch.isfinite(v).all() for v in state.values() if isinstance(v,torch.Tensor))
result['continuous_finite_frames']=1001;args.out.write_text(json.dumps(result,indent=2));print('BENCHMARK_COMPLETE',flush=True)

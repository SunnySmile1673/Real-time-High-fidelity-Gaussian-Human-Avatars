"""Task-adapted MMLPHuman/V11 RGB8 throughput; no image files are written."""
from pathlib import Path
import argparse, datetime, hashlib, json, os, sys, time, types
import numpy as np
import torch

p=argparse.ArgumentParser()
p.add_argument('--mode',choices=['native','common','ours'],required=True)
p.add_argument('--subject',choices=['black_skirt','black_skirt_a128','black_skirt_a40','white_jacket','white_jacket_a40'],required=True)
p.add_argument('--out',type=Path,required=True)
args=p.parse_args(); selected=args
BASE=Path('/root/autodl-tmp/code/baseline'); V11=Path('/root/autodl-tmp/code/v11')
DATA=Path('/root/autodl-tmp/experiment_data')
os.environ['PATH']=str(Path(sys.executable).parent)+os.pathsep+os.environ.get('PATH','')
os.environ['TORCH_EXTENSIONS_DIR']='/root/.cache/torch_extensions'
sys.path[:0]=[str(V11),str(BASE)]
def sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
white=args.subject.startswith('white')
model=DATA/'models'/('white_jacket_man_20k' if white else 'avrex_lbn1_full')
dataset=DATA/('datasets/thuman/subject02/subject02' if white else 'datasets/avatarrex_lbn1')
if args.mode=='ours':
 source=(V11/'run_fps.py').read_text().split('args.out.parent.mkdir')[0]
 sys.argv=[str(V11/'run_fps.py'),'--subject',args.subject,'--boundary','rgb','--out',str(args.out)]
 ns={'__file__':str(V11/'run_fps.py'),'__name__':'rgb_setup'}
 exec(compile(source,str(V11/'run_fps.py'),'exec'),ns)
 front=ns['front']; engine=ns['engine']; raw=ns['raw']; seqall=ns['seqall']; render=ns['render']; a=ns['a']
 result=ns['result']; W,H=ns['W'],ns['H']; camera=ns['camera']
else:
 torch.set_num_threads(4);torch.set_num_interop_threads(1)
 torch.set_grad_enabled(False);torch.set_float32_matmul_precision('highest')
 torch.backends.cuda.matmul.allow_tf32=False;torch.backends.cudnn.allow_tf32=False
 sm=np.load(dataset/'smpl_params.npz')
 pose=np.concatenate([sm['global_orient'],sm['body_pose'],np.zeros((len(sm['body_pose']),9)),sm['left_hand_pose'],sm['right_hand_pose']],axis=1).astype('float32')
 raw=dict(pose=pose,Rh=np.repeat(np.eye(3,dtype='float32')[None],len(pose),axis=0),Th=sm['transl'].astype('float32'))
 seqall={k:torch.tensor(v[:1901],device='cuda') for k,v in raw.items()}
 camera='cam00' if white else '22010710'
 cal=json.loads((dataset/('calibration.json' if white else 'calibration_full.json')).read_text())[camera]
 W,H=map(int,cal['imgSize']);view=np.eye(4,dtype='float32');view[:3,:3]=np.asarray(cal['R']).reshape(3,3);view[:3,3]=np.asarray(cal['T']).reshape(3)
 cam={'w2c':torch.tensor(view,device='cuda'),'K':torch.tensor(np.asarray(cal['K'],dtype='float32').reshape(3,3),device='cuda'),'width':W,'height':H}
 bg=torch.ones(3,device='cuda')
 result=dict(input_tensor_sha256={k:hashlib.sha256(v.cpu().numpy().tobytes()).hexdigest() for k,v in seqall.items()},checkpoint_sha256=sha(model/'chkpnt120000.pth'),input_files_sha256={str(dataset/'smpl_params.npz'):sha(dataset/'smpl_params.npz')})
 if args.mode=='native':
  from utils.smpl_utils import init_smpl_pose
  init_smpl_pose()
  from scene.net_vis import load_model
  m=load_model(str(model));m.is_test=False
  assert m.sh_degree==0 and len(m._xyz)==20000
  import scene.gaussian_model as gm
  counts={'mlp':0,'fk':0}
  original_mlp=gm.vmap_mlp;original_fk=gm.rigid_transform_numba
  def counted_mlp(*a,**kw):counts['mlp']+=1;return original_mlp(*a,**kw)
  def counted_fk(*a,**kw):counts['fk']+=1;return original_fk(*a,**kw)
  gm.vmap_mlp=counted_mlp;gm.rigid_transform_numba=counted_fk
  def step(i):
   m.smpl_poses=torch.as_tensor(raw['pose'][i]);m.Th=torch.as_tensor(raw['Th'][i]);m.Rh=torch.as_tensor(raw['Rh'][i])
   image,_,_=m.render(cam,background=bg)
   return image
  result['source_sha256']={str(f.relative_to(BASE)):sha(f) for f in [BASE/'test.py',BASE/'scene/gaussian_model.py',BASE/'utils/smpl_utils.py',BASE/'scene/mlp.py']}
  result['mlp_parameters']=sum(v.numel() for v in m.encoder_feat_params.values())
 else:
  import codecs,core
  torch.serialization.add_safe_globals([codecs.encode,np.core.multiarray.scalar,np.dtype,type(np.dtype('float32')),type(np.dtype('float64'))])
  orig=core.safe_checkpoint;core.safe_checkpoint=lambda path,source:orig(path,BASE)
  a=core.RealAssetProvider(V11).load(model/'chkpnt120000.pth','cuda')
  a.pop('optimizer_states',None);a.pop('scheduler_states',None)
  front=core.Frontend(a)
  joints=a['t_joints'].cpu();parents=a['joint_parents'].cpu();inverse=a['inverse_bind'].cpu()
  def cpu_bones(self,pose,rh,th):
   self.counts['bone_solve']+=1
   G=core.fk(pose,joints,parents)@inverse
   root=torch.eye(4,dtype=joints.dtype);root[:3,:3]=rh.cpu();root[:3,3]=th.cpu()
   return (root[None]@G).cuda()
  front.bones=types.MethodType(cpu_bones,front)
  import gsplat
  def render(state):
   return gsplat.rasterization(means=state['world_xyz'],quats=None,scales=None,opacities=state['opacity'],colors=(state['sh0'][:,0]*.28209479177387814+.5).clamp_min(0),viewmats=cam['w2c'][None],Ks=cam['K'][None],width=W,height=H,near_plane=.1,packed=False,backgrounds=bg[None],covars=state['world_covariance'])[0][0].clamp(0,1)
  def step(i):return render(front(seqall['pose'][i],seqall['Rh'][i],seqall['Th'][i],representation='original'))
  result['source_sha256']={'core.py':sha(V11/'core.py')}

args=selected
import gsplat,subprocess,platform
result.update(protocol='RGB-SOTA-20261101-r2' if args.mode=='ours' and result.get('alignment')=='baseline' else 'RGB-SOTA-20261101-r1',mode=args.mode,subject=args.subject,gaussians=20000,iteration=120000,sh_degree=0,pose_pca=False,frames=1001,start=900,warmups=2,timed_rounds=5,camera=camera,resolution=[W,H],output='GPU-resident contiguous HWC RGB uint8; clamp*255 then byte',timing='whole-sequence synchronized wall clock; all online pose/FK/network/Gaussian/temporal and RGB rendering and byte conversion included',excludes='load/train/fit/static packing, logging/checks, encoding, device-to-host image copy,network/display/file IO',environment=dict(python=sys.version,torch=str(torch.__version__),numpy=np.__version__,scipy=__import__('scipy').__version__,gsplat=gsplat.__version__,gpu=torch.cuda.get_device_name(),threads=torch.get_num_threads(),interop_threads=torch.get_num_interop_threads(),driver=subprocess.check_output(['nvidia-smi','--query-gpu=driver_version','--format=csv,noheader'],text=True).strip(),platform=platform.platform()),harness_sha256=sha(__file__),rounds=[])
args.out.parent.mkdir(parents=True,exist_ok=True)
with torch.inference_mode():
 for rep in range(7):
  if args.mode=='ours':before=front.counts.copy()
  elif args.mode=='native':before=counts.copy()
  else:before=front.counts.copy()
  torch.cuda.synchronize();started=time.time();tic=time.perf_counter()
  if args.mode=='ours':e=engine(900,1001)
  for i in range(1001):
   image=render(e.step(i)) if args.mode=='ours' else step(i+900)
   frame=(image.clamp(0,1)*255).byte().contiguous()
  torch.cuda.synchronize();seconds=time.perf_counter()-tic
  now=counts if args.mode=='native' else front.counts
  delta={k:now[k]-before[k] for k in before}
  if args.mode=='native':assert delta=={'mlp':1001,'fk':1001},delta
  elif args.mode=='ours':assert delta['full_frontend']==251 and delta['bone_solve']==(1001 if result.get('alignment')=='baseline' else 1252) and e.predicted==750,delta
  else:assert delta['full_frontend']==1001 and delta['bone_solve']==1001,delta
  assert frame.shape==(H,W,3) and frame.dtype==torch.uint8 and frame.is_contiguous()
  if rep>=2:result['rounds'].append(dict(round=rep-2,seconds=seconds,start_unix=started,counts=delta))
  print(json.dumps(dict(mode=args.mode,subject=args.subject,rep=rep,seconds=seconds,counts=delta)),flush=True)
  if args.mode=='ours':del e
 result['fps_median']=1001/float(np.median([r['seconds'] for r in result['rounds']]))
 # A full untimed pass verifies continuous valid output without slowing timing.
 if args.mode=='ours':e=engine(900,1001)
 for i in range(1001):
  image=render(e.step(i)) if args.mode=='ours' else step(i+900)
  assert image.shape==(H,W,3) and torch.isfinite(image).all()
 result['finite_rgb_frames']=1001
 # Native timing function, extracted unchanged by AST to avoid unrelated imports.
 if args.mode=='native':
  import ast,contextlib,io,re
  tree=ast.parse((BASE/'test.py').read_text());fun=next(n for n in tree.body if isinstance(n,ast.FunctionDef) and n.name=='testing_novel_cam_pose_speed');fun.decorator_list=[]
  env={'torch':torch,'GaussianModel':type(m)};exec(compile(ast.Module(body=[fun],type_ignores=[]),str(BASE/'test.py'),'exec'),env)
  poses=[{k:v[i] for k,v in raw.items()} for i in range(1901)]
  result['official_function_rounds']=[]
  for rep in range(5):
   log=io.StringIO()
   with contextlib.redirect_stdout(log):env[fun.name](m,None,list(range(900,1901)),poses,cam,bg)
   fps=float(re.search(r'FPS:\s*([0-9.]+)',log.getvalue()).group(1))
   result['official_function_rounds'].append(dict(round=rep,fps=fps,stdout=log.getvalue()))
  result['official_function_fps_median']=float(np.median([r['fps'] for r in result['official_function_rounds']]))
 # Small Gaussian references verify common-framework baseline equations.
 if args.mode in ['native','common']:
  arrays={};errors={}
  refpath=args.out.parent/('reference_white.npz' if white else 'reference_black.npz')
  refs=np.load(refpath) if args.mode=='common' else None
  for i in [900,1400,1900]:
   image=step(i)
   if args.mode=='native':state=dict(xyz=m.get_xyz,cov=m.get_covariance(),opacity=m.get_opacity,color=m.get_color(torch.linalg.inv_ex(cam['w2c'])[0][:3,3]))
   else:
    s=front(seqall['pose'][i],seqall['Rh'][i],seqall['Th'][i],representation='original')
    state=dict(xyz=s['world_xyz'],cov=s['world_covariance'],opacity=s['opacity'],color=(s['sh0'][:,0]*.28209479177387814+.5).clamp_min(0))
   state['rgb_sample']=image[::31,::31]
   for k,v in state.items():
    x=v.cpu().numpy();arrays[f'{i}_{k}']=x
    if refs is not None:errors[k]=max(errors.get(k,0),float(np.max(np.abs(x-refs[f'{i}_{k}']))))
  if args.mode=='native':np.savez_compressed(refpath,**arrays)
  else:
   assert all(errors[k]<2e-5 for k in ['xyz','cov','opacity','color']),errors
   result['native_equation_max_absolute_errors_3_frames']=errors
result['completed_utc']=datetime.datetime.now(datetime.timezone.utc).isoformat()
args.out.write_text(json.dumps(result,indent=2));print('BENCHMARK_COMPLETE '+str(args.out)+' FPS='+str(result['fps_median']),flush=True)

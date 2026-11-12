"""New-run real-input counters. MAC=2 arithmetic equivalents, NOT ASIC area."""
from pathlib import Path
import argparse, sys, json, gzip, hashlib, collections, functools, time, os
p=argparse.ArgumentParser()
p.add_argument('--runtime',required=True);p.add_argument('--out',required=True)
p.add_argument('--case',choices=['Baseline','C1','C2','C1+C2'],required=True)
p.add_argument('--frames',type=int,default=20);p.add_argument('--repeat',type=int,default=1)
p.add_argument('--quality',action='store_true')
opt=p.parse_args();R=Path(opt.runtime);O=Path(opt.out);O.mkdir(parents=True,exist_ok=True)
sys.path.insert(0,str(R))
case={'Baseline':'Original','C1':'Compact_Gate','C2':'Temporal_only','C1+C2':'Full_K4'}[opt.case]
shared=opt.case in ['C2','C1+C2']
# Reuse the inspected setup, explicitly select network/skinning; no historical counts read.
src=(R/'measure_three.py').read_text().split('rows=[];start_time=')[0]
src=src.replace("out=R.parent/'results'/args.subject",'out=Path('+repr(str(O))+')')
src=src.replace("if dest.exists():raise SystemExit('Already complete '+str(dest))",'')
insertion="""prefix=prefix.replace(\"sm=np.load(dataset/'smpl_params.npz');pose=np.concatenate([sm['global_orient'],sm['body_pose'],np.zeros((len(sm['body_pose']),9)),sm['left_hand_pose'],sm['right_hand_pose']],1).astype('float32')\", \"arch=np.load('/tmp/avat3r_three_20261105/input_traces/black_poses_0_1900.npz');pose=arch['pose']\")
prefix=prefix.replace(\"raw=dict(pose=pose[:1901],Rh=np.repeat(np.eye(3,dtype='float32')[None],1901,0),Th=sm['transl'][:1901].astype('float32'))\", \"raw={key:arch[key] for key in ['pose','Rh','Th']}\")
prefix=prefix.replace(\"dataset/'calibration_full.json'\", \"Path('/tmp/avat3r_three_20261105/input_traces/black_calibration.json')\")
"""
src=src.replace('import sys\nsys.argv',insertion+'import sys\nsys.argv')
sys.argv=[str(R/'measure_three.py'),'--subject','black','--case',case,'--frames',str(opt.frames),'--repeat',str(opt.repeat),'--skinning','shared' if shared else 'dense']
ns={'__file__':str(R/'measure_three.py'),'__name__':'area_setup'}
exec(compile(src,'new_area_setup','exec'),ns)
ns.update(ns['ns'])
torch,np,e,core,front,net=(ns[k] for k in ['torch','np','e','core','front','net'])
from torch.utils._pytree import tree_flatten
from virtual_cycles import VIEW,ALLOC
stage=['frontend_other'];current=[None]
def region(owner,name,label):
 old=getattr(owner,name)
 @functools.wraps(old)
 def call(*a,**kw):
  prev=stage[0];stage[0]=label
  try:return old(*a,**kw)
  finally:stage[0]=prev
 setattr(owner,name,call)
region(core,'original_coeff','network')
if net is not None:region(net,'forward','network')
region(front.inner,'bones','skeleton')
# Prototype construction is part of the full frontend. Temporal prediction in the
# existing frozen bank uses static top2 bone motion, not a new 384-way solve.
class Ordered(e.Counter):
 def __init__(self):
  super().__init__();self.seq=[];self.storage={};self.writer={};self.use={};self.nextid=0
 def tensors(self,obj):
  flat,_=tree_flatten(obj);ans=[]
  for x in flat:
   if not isinstance(x,torch.Tensor):continue
   s=x.untyped_storage();key=(str(x.device),s._cdata)
   if key not in self.storage:
    self.storage[key]=self.nextid;self.nextid+=1
   token=self.storage[key];ans.append([token,x.numel(),x.element_size(),str(x.dtype),s.nbytes()])
  return ans
 def __torch_dispatch__(self,func,types,args=(),kwargs=None):
  op=func._schema.name.split('::')[-1];ins=self.tensors((args,kwargs or {}))
  before=(self.total,self.mac,self.read_bytes,self.write_bytes)
  out=super().__torch_dispatch__(func,types,args,kwargs);outs=self.tensors(out)
  i=len(self.seq);cost=self.total-before[0];mac=self.mac-before[1]
  deps=sorted({self.writer[x[0]] for x in ins if x[0] in self.writer})
  for x in ins+outs:self.use[x[0]]=i
  for x in outs:self.writer[x[0]]=i
  n=sum(x[1] for x in outs);nin=sum(x[1] for x in ins)
  compare=max(n,nin) if op in ['topk','sort','amax','amin','max','min','argmax','argmin','eq','ne','lt','le','gt','ge','clamp','clamp_min','clamp_max','where'] else 0
  convert=n if op in ['_to_copy','to','round','floor','ceil'] else 0
  self.seq.append(dict(id=i,stage=stage[0],op=op,arithmetic=cost,mac=mac,compare_elements=compare,convert_elements=convert,
   read_bytes=self.read_bytes-before[2],write_bytes=self.write_bytes-before[3],inputs=ins,outputs=outs,deps=deps,view=op in VIEW or op in ALLOC))
  return out
e.Counter=Ordered
def nbytes(obj):
 flat,_=tree_flatten(obj)
 return sum({(str(t.device),t.untyped_storage()._cdata):t.untyped_storage().nbytes() for t in flat if isinstance(t,torch.Tensor)}.values())
def finite(s):return all(bool(torch.isfinite(v).all()) for v in s.values() if isinstance(v,torch.Tensor))
def digest(s):
 h=hashlib.sha256()
 for k,v in sorted(s.items()):
  if isinstance(v,torch.Tensor):h.update(k.encode());h.update(v.detach().cpu().contiguous().numpy().tobytes())
 return h.hexdigest()
# Independent warmup; a fresh engine resets bone/rotation and temporal caches.
eng=ns['engine'](900,5)
for j in range(5):assert finite(eng.step(j))
selfchecks={}
for length in [1,2,3,5,7,20]:
 eng=ns['engine'](900,length);hashes=[]
 for j in range(length):hashes.append(digest(eng.step(j)))
 if shared:assert eng.gate.max_read<length and all(x['max_read_frame']<=x['allowed_max'] for x in eng.trace)
 if shared:
  eng.reset();assert not eng.cache and eng.gate.max_read==-1
 selfchecks[str(length)]={'frames':len(hashes),'finite':True,'sha256':hashlib.sha256(''.join(hashes).encode()).hexdigest()}
if net is not None:
 original_threshold=net.threshold;pose=ns['seq']['pose'][900,3:66];tests={}
 for label,threshold in [('all_on',-float('inf')),('all_off',float('inf'))]:
  net.threshold=threshold
  dense=net(pose,dense_mask=True);sparse=net(pose)
  err=float((dense-sparse).abs().max());assert err<2e-5
  tests[label]={'active':int((net.components(pose)[2]>=threshold).sum()),'max_abs':err}
 net.threshold=original_threshold;selfchecks['gate_extremes']=tests
(O/(opt.case+'_selfcheck.json')).write_text(json.dumps(selfchecks,indent=2))
# Common P12 renderer; capture its RGB only when requested without changing policy.
import raster_three
rs=(R/'raster_three.py').read_text().replace("return dict(variants=variants,", "return dict(rgb=rgb if quality else None,variants=variants,")
exec(compile(rs,str(R/'raster_three.py'),'exec'),raster_three.__dict__)
quality=[];rows=[];eng=ns['engine'](900,opt.frames);t0=time.time()
trace=gzip.open(O/(opt.case+f'_r{opt.repeat}_events.jsonl.gz'),'wt')
gt_available=(ns['dataset']/ns['camera']/'00001800.jpg').exists()
if opt.quality and gt_available:
 from torchmetrics.image.lpip import LearnedPerceptualImagePatchSimilarity
 from torchmetrics.functional.image import structural_similarity_index_measure
 lp=LearnedPerceptualImagePatchSimilarity(net_type='vgg',normalize=True).cuda().eval()
qdir=O/'reference_rgb';qdir.mkdir(exist_ok=True)
for j in range(opt.frames):
 before=front.inner.counts.copy();ns['seen'].clear();meter=Ordered()
 with meter:state=eng.step(j)
 if meter.unknown:raise RuntimeError(dict(meter.unknown))
 assert finite(state)
 full=front.inner.counts['full_frontend']-before['full_frontend'];bones=front.inner.counts['bone_solve']-before['bone_solve']
 analytic=bones*(112*(54+55+55)+60*55)
 if shared and j%4:analytic+=120*21*len(eng.trace[-1]['temporal_anchor_frames'])
 isq=opt.quality and 1800<=900+j<=1900
 render=raster_three.measure(e,state,ns['vp'],ns['kp'],ns['bg'],1280,720,paired=False,quality=isq)
 rgb=render.pop('rgb');rv=render['variants']['base']
 for ev in meter.seq:
  ev['last_use']={str(x[0]):meter.use[x[0]] for x in ev['outputs']}
 trace.write(json.dumps({'frame':900+j,'events':meter.seq,'analytic_ops':analytic,'render':render},separators=(',',':'))+'\n')
 weight_params=sum(v.numel() for key,v in net.named_parameters()) if net is not None else sum(v.numel() for v in front.a['encoder_feat_params'].values())
 base=weight_params-300*(128*128+128+30*128+30) if net is not None else weight_params
 weight_bytes=4*(base*full+(128*128+128+30*128+30)*sum(ns['seen'])) if net is not None else 4*weight_params*full
 cache=nbytes((getattr(eng,'cache',{}),ns['alignment'].bone_cache,eng.gate.gpu_inputs))+sum(v.nbytes for v in ns['alignment'].rotation_cache.values())
 rd=sum(x['read_bytes'] for x in meter.seq if not x['view']);wr=sum(x['write_bytes'] for x in meter.seq if not x['view'])
 rows.append(dict(frame=900+j,kind='full' if not shared or j%4==0 else 'predicted',frontend_arithmetic_ops=meter.total+analytic,frontend_mac=meter.mac,
  frontend_compare_elements=sum(x['compare_elements'] for x in meter.seq),frontend_convert_elements=sum(x['convert_elements'] for x in meter.seq),
  frontend_read_bytes=rd,frontend_write_bytes=wr,full_calls=full,bone_calls=bones,executed_adapters=sum(ns['seen']) if net is not None else full*300,
  network_weight_demand_bytes=weight_bytes,cache_live_bytes=cache,lookahead_frames=max(0,eng.gate.max_read-j),output_sha256=digest(state),
  raster_candidate_tests=rv['candidate_tests'],tile_intersections=rv['tile_intersections'],raster_arithmetic_ops=rv['raster_scalar_ops'],
  vector_test_rounds=rv['vector_test_rounds'],raster_contributions=rv['contributions'],alpha_passes=rv['alpha_passes']))
 if isq:
  pred=rgb.clamp(0,1);fid=900+j;refpath=qdir/f'{fid}.npy'
  if opt.case=='Baseline':np.save(refpath,pred.cpu().numpy())
  reference=torch.tensor(np.load(refpath),device='cuda');refmse=float((pred.double()-reference.double()).square().mean())
  quality.append(dict(frame=fid,mse_vs_common_baseline=refmse,max_abs_vs_common_baseline=float((pred-reference).abs().max()),GT_available=gt_available))
 if isq and gt_available:
  # GT is undistorted at original resolution before resampling, using original K.
  import cv2
  fid=900+j;dataset=ns['dataset'];camera=ns['camera']
  im=cv2.cvtColor(cv2.imread(str(dataset/camera/f'{fid:08d}.jpg')),cv2.COLOR_BGR2RGB)
  mask=cv2.imread(str(dataset/camera/'mask/pha'/f'{fid:08d}.jpg'),0)
  origK=ns['K'].copy();origK[0]*=ns['original_W']/1280;origK[1]*=ns['original_H']/720
  if np.abs(ns['dist']).sum()>=1e-4:im=cv2.undistort(im,origK,ns['dist']);mask=cv2.undistort(mask,origK,ns['dist'])
  im=im.astype('float32')/255;im[mask<=128]=1;im=cv2.resize(im,(1280,720),interpolation=cv2.INTER_AREA)
  target=torch.tensor(im,device='cuda');pred=rgb.clamp(0,1);mse=float((pred.double()-target.double()).square().mean())
  a4=pred.permute(2,0,1)[None];b4=target.permute(2,0,1)[None]
  quality[-1].update(psnr_gt=-10*np.log10(max(mse,1e-30)),ssim_gt=float(structural_similarity_index_measure(a4,b4,data_range=1.)),lpips_gt=float(lp(a4,b4)))
  lp.reset()
 if j%50==0:print('COUNT',opt.case,opt.repeat,j,round(time.time()-t0,1),flush=True)
trace.close()
assets=[ns['model']/'chkpnt120000.pth',ns['model']/'frozen_v11_a128.pt',Path('/tmp/avat3r_three_20261105/input_traces/black_poses_0_1900.npz'),Path('/tmp/avat3r_three_20261105/input_traces/black_calibration.json')]
if shared:assets += [O/'shared384.pt',ns['bankpath']]
meta=dict(case=opt.case,repeat=opt.repeat,frames=opt.frames,start=900,resolution=[1280,720],K=4 if shared else 1,skinning='shared384 anchors + frozen top2 temporal motion' if shared else 'Dense55',
 threshold=ns['threshold'],parameter_count=weight_params,parameter_bytes_fp32=weight_params*4,bank_runtime_bytes=nbytes(ns['bank']),
 bank_logical_bytes=nbytes({k:v for k,v in (ns['bank'] or {}).items() if not k.startswith('_')}),
 shared_asset_bytes=nbytes(torch.load(O/'shared384.pt',map_location='cpu',weights_only=True)) if shared else 0,
 assets={str(f):core.file_hash(f) for f in assets},source_sha256={f.name:core.file_hash(f) for f in R.glob('*') if f.suffix in ['.py','.cu','.cuh']},
 torch=torch.__version__,cuda=torch.version.cuda,gpu=torch.cuda.get_device_name(),elapsed_seconds=time.time()-t0,quality_scope='development retest; common P12; no new quality pass threshold',
 counts=rows,quality=quality,uncovered=['projection internal operator types','CUDA sort/prefix/list exact operation counts','CPU FK type split; analytic equivalents only','temporal prediction uses frozen top2, not shared384 motion; strict protocol gap'])
(O/(opt.case+f'_r{opt.repeat}.json')).write_text(json.dumps(meta,indent=2,allow_nan=False));print('COMPLETE',opt.case,opt.repeat,flush=True)

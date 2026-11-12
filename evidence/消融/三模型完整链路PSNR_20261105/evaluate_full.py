"""Re-run native baseline and complete current ours against identical GT."""
from pathlib import Path
import sys, os, json, hashlib, inspect, csv, time
import numpy as np
R=Path('/tmp/avat3r_three_20261105'); RT=R/'runtime'
OUT=Path('/tmp/full_psnr_20261105'); OUT.mkdir(exist_ok=True)
subject=sys.argv[1]
print('SETUP',subject,flush=True)
sys.path.insert(0,str(RT))
# Reuse frozen setup only; no counting, fitting, or training.
source=(RT/'measure_three.py').read_text().split('rows=[];start_time')[0]
source=source.replace("prefix=prefix.replace(\";del scan,scores\", \"\")", """prefix=prefix.replace(";del scan,scores", "")
start=prefix.index("sm=np.load(dataset/'smpl_params.npz')") if "sm=np.load(dataset/'smpl_params.npz')" in prefix else prefix.index("rows=sorted(json.loads((model/'poses.json')")
end=prefix.index("seq={key:",start)
prefix=prefix[:start]+"raw=dict(np.load('/tmp/avat3r_three_20261105/input_traces/"+args.subject+"_poses_0_1900.npz'));pose=raw['pose']\\n"+prefix[end:]
prefix=prefix.replace("(dataset/'calibration_full.json')", "Path('/tmp/avat3r_three_20261105/input_traces/"+args.subject+"_calibration.json')")
prefix=prefix.replace("(dataset/'calibration.json')", "Path('/tmp/avat3r_three_20261105/input_traces/"+args.subject+"_calibration.json')")
""")
sys.argv=[str(RT/'measure_three.py'),'--subject',subject,'--case','Full_K4','--frames','1','--repeat','999']
holder={'__file__':str(RT/'measure_three.py'),'__name__':'full_quality_setup'}
exec(compile(source,'frozen_setup','exec'),holder)
print('SETUP_READY',subject,flush=True)
ns=holder['ns']; torch=holder['torch'];core=holder['core'];e=ns['e']
torch.set_grad_enabled(False)
core.Frontend.__call__=ns['fused']
# Existing P12 RGB software kernel, same projection and encoded parameters.
import raster_three
render_source=inspect.getsource(raster_three.measure)
render_source=render_source[:render_source.index('    return dict(variants=')]+"    return images['combined'], images['base']\n"
render_env=dict(raster_three.__dict__)
exec(compile(render_source,'full_p12_rgb','exec'),render_env)
render_ours=render_env['measure']
# Use the native baseline network/FK/renderer intact.
for key in ['scene.net_vis','scene.gaussian_model','scene.mlp','scene']:sys.modules.pop(key,None)
BASE=Path('/root/autodl-tmp/code/baseline');sys.path.insert(0,str(BASE))
from utils.smpl_utils import init_smpl_pose
init_smpl_pose()
from scene.gaussian_model import GaussianModel
native=GaussianModel()
native.restore(torch.load(ns['model']/'chkpnt120000.pth',weights_only=False))
native.is_test=False
assert native.sh_degree==0 and len(native._xyz)==20000
import cv2
cv2.setNumThreads(0)
W,H=1280,720
cam=dict(w2c=ns['vp'][0],K=ns['kp'][0],width=W,height=H)
cal=json.loads((R/'input_traces'/f'{subject}_calibration.json').read_text())[ns['camera']]
origK=np.asarray(cal['K'],dtype='float32').reshape(3,3);dist=np.asarray(cal['distCoeff'],dtype='float32')
gold=Path('/root/autodl-tmp/golden_gate30_20261103/original/source_release/inputs/real/gt/22010710')
white=Path('/root/autodl-tmp/experiment_data/datasets/thuman/subject02/subject02')
zzr=Path('/root/autodl-tmp/experiment_data/datasets/avatarrex_22010710')
hashes={}
def gt(i):
    if subject=='zzr' and not zzr.exists():
        ip=ns['model']/'acceptance_20261104/gt'/f'{i:08d}.png'
        hashes[str(i)]={str(ip):hashlib.sha256(ip.read_bytes()).hexdigest()}
        im=cv2.cvtColor(cv2.imread(str(ip)),cv2.COLOR_BGR2RGB).astype('float32')/255
        return torch.tensor(cv2.resize(im,(W,H),interpolation=cv2.INTER_AREA),device='cuda')
    if subject=='black':ip=gold/f'{i:08d}.jpg';mp=gold/'mask/pha'/f'{i:08d}.jpg'
    elif subject=='white':ip=white/'images/cam00'/f'{i:08d}.jpg';mp=white/'masks/cam00'/f'{i:08d}.jpg'
    else:ip=zzr/'22010710'/f'{i:08d}.jpg';mp=zzr/'22010710/mask/pha'/f'{i:08d}.jpg'
    im=cv2.imread(str(ip));mask=cv2.imread(str(mp),0)
    if im is None or mask is None:raise FileNotFoundError(str(ip))
    hashes[str(i)]={str(p):hashlib.sha256(p.read_bytes()).hexdigest() for p in (ip,mp)}
    im=cv2.cvtColor(im,cv2.COLOR_BGR2RGB)
    if np.abs(dist).sum()>=1e-4:im=cv2.undistort(im,origK,dist);mask=cv2.undistort(mask,origK,dist)
    im=im.astype('float32')/255;im[mask<=128]=1
    im=cv2.resize(im,(W,H),interpolation=cv2.INTER_AREA)
    return torch.tensor(im,device='cuda')
rows=[];t=time.time()
segments=[('validation',1400,37),('development_test',1800,101)]
sparse_zzr=subject=='zzr' and not zzr.exists()
if sparse_zzr:segments=[('archived_GT_anchor_samples',0,1601)]
with torch.inference_mode():
  for split,start,n in segments:
    eng=ns['engine'](start,n)
    for j in range(n):
      i=start+j
      state=eng.step(j)
      if sparse_zzr and i not in [0,400,800,1200,1600]:continue
      target=gt(i)
      native.smpl_poses=torch.as_tensor(ns['raw']['pose'][i]);native.Rh=torch.as_tensor(ns['raw']['Rh'][i]);native.Th=torch.as_tensor(ns['raw']['Th'][i])
      baseline=native.render(cam,background=ns['bg'][0])[0].clamp(0,1)
      ours,p12base=render_ours(e,state,ns['vp'],ns['kp'],ns['bg'],W,H,paired=True,quality=True)
      values={}
      for name,pred in [('baseline',baseline),('ours',ours),('ours_without_c3',p12base),('ours_gsplat',ns['render'](state))]:
        assert pred.shape==target.shape and torch.isfinite(pred).all()
        mse=float((pred.double()-target.double()).square().mean())
        values[name+'_mse']=mse;values[name+'_psnr']=-10*np.log10(max(mse,1e-30))
      values['drop_db']=values['baseline_psnr']-values['ours_psnr']
      rows.append(dict(subject=subject,split=split,frame=i,**values))
      if j in [0,50,100]:
        for name,pred in [('gt',target),('baseline',baseline),('ours',ours)]:
          cv2.imwrite(str(OUT/f'{subject}_{i}_{name}.png'),cv2.cvtColor((pred.cpu().numpy()*255).round().astype('uint8'),cv2.COLOR_RGB2BGR))
      if j%10==0:print('PSNR',subject,split,i,values['baseline_psnr'],values['ours_psnr'],flush=True)
summary={}
for split in [s[0] for s in segments]+['all_evaluated']:
  rr=[r for r in rows if split=='all_evaluated' or r['split']==split]
  summary[split]=dict(frames=len(rr),**{k:float(np.mean([r[k] for r in rr])) for k in rows[0] if k.endswith('_psnr') or k=='drop_db'})
result=dict(subject=subject,summary=summary,rows=rows,gt_sha256=hashes,checkpoint_sha256=ns['a']['asset_sha256'],student_sha256=holder['core'].file_hash(ns['model']/'frozen_v11_a128.pt' if subject!='zzr' else R/'zzr_training/wide128_fullrange/final_student.pt'),bank_sha256=core.file_hash(ns['bankpath']),shared_sha256=core.file_hash(R/'results'/subject/'shared384.pt'),resolution=[W,H],camera=ns['camera'],scope='development reconstruction; mean per-frame full-image RGB PSNR vs white-masked undistorted GT resized AREA to 720p; native original network Dense55 FP32 gsplat baseline; a128 sparse gate K4 shared384 INT8 residual FP32 cache encoded P12 raster T3_Q500 gate Tstop0.001 COMMIT_STOP0 ours; software RGB accumulation, not full RTL verification',elapsed=time.time()-t)
result['sparse_zzr_archived_GT_anchor_only']=sparse_zzr
import platform
result['environment']=dict(hostname=platform.node(),python=sys.version,torch=str(torch.__version__),gsplat=e.gsplat.__version__,gpu=torch.cuda.get_device_name(),tf32=False,fp32_matmul_precision=torch.get_float32_matmul_precision())
result['configuration']=dict(profile=ns['saved']['profile'],threshold=ns['threshold'],K=4,lookahead=3,skinning='shared384 Top4 UQ1.15',residual_bits=8,cache='FP32',baseline='native original Dense55 FP32 gsplat',ours='a128 gated K4 shared384 P12 T3_Q500 Tstop0.001 COMMIT_STOP0',rgb_metric='clamped FP32 RGB before RGB8 truncation',gaussians=20000,iteration=120000)
(OUT/f'{subject}.json').write_text(json.dumps(result,indent=2,allow_nan=False))
with (OUT/f'{subject}.csv').open('w',newline='') as f:
 w=csv.DictWriter(f,fieldnames=rows[0]);w.writeheader();w.writerows(rows)
print('COMPLETE',json.dumps(summary),flush=True)

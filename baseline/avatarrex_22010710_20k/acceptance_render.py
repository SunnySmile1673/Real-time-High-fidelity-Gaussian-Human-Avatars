import sys, json, hashlib, math, time
from pathlib import Path
sys.path.insert(0,'/root/autodl-tmp/code/baseline')
import numpy as np
import torch
from PIL import Image,ImageDraw
from torch.utils.data import DataLoader
from omegaconf import OmegaConf
from scene.gaussian_model import GaussianModel
from scene.dataset import AVRexDataset,data_to_cam
from utils.smpl_utils import init_smpl_pose
from utils.loss_utils import psnr
OUT=Path('/root/autodl-tmp/experiment_data/models/avatarrex_22010710_20k')
DEST=OUT/'acceptance_20261104'; DEST.mkdir(exist_ok=True)
for d in ['render','gt','comparison']:(DEST/d).mkdir(exist_ok=True)
ckpt=OUT/'chkpnt120000.pth'
torch.backends.cuda.matmul.allow_tf32=True
torch.set_num_threads(8)
init_smpl_pose()
state=torch.load(ckpt,weights_only=False)
assert state['iteration']==120000
model=GaussianModel();model.restore(state)
assert model._xyz.shape[0]==20000
assert model.is_dxyz_bs and model.is_gsparam_bs
# Keep the exact full encoder used during training and final evaluation (no PCA conversion).
model.is_test=False
for key in ['_xyz','_opacity','_rotation','_scaling','_sh0','dxyz_bs','sh0_bs','scaling_bs','rotation_bs','opacity_bs']:
 assert torch.isfinite(getattr(model,key)).all(),key
cfg=OmegaConf.load(OUT/'config.yaml')
bg=torch.tensor(cfg.background,device='cuda',dtype=torch.float32)
samples=[0,400,800,1200,1600,1999,2000]
frames=sorted(set(range(500))|set(samples))
ds=AVRexDataset(cfg.data_dir,frames,[1],background=np.array(cfg.background),image_scaling=cfg.image_scaling)
loader=DataLoader(ds,batch_size=1,shuffle=False,num_workers=4,pin_memory=True)
rows=[];tiles={}
with torch.no_grad():
 for batch in loader:
  cam=data_to_cam(batch,non_blocking=False)
  torch.cuda.synchronize()
  fid=cam['frame_id']
  model.smpl_poses=cam['pose'];model.Th=cam['Th'];model.Rh=cam['Rh']
  pred,alpha,_=model.render(cam,background=bg)
  assert torch.isfinite(pred).all(),f'Nonfinite render {fid}'
  pred=pred.clamp(0,1)
  gt=cam['image'].clone();mask=cam['mask'];gt[~mask]=bg
  err=pred-gt
  row={'frame':fid,'mae':err.abs().mean().item(),'psnr_db':psnr(pred,gt).item(),'foreground_mae':err[mask].abs().mean().item(),'foreground_psnr_db':-10*math.log10(err[mask].square().mean().item())}
  rows.append(row)
  if fid in samples:
   a=(pred.cpu().numpy()*255).round().astype('uint8');b=(gt.cpu().numpy()*255).round().astype('uint8')
   Image.fromarray(a).save(DEST/'render'/f'{fid:08d}.png');Image.fromarray(b).save(DEST/'gt'/f'{fid:08d}.png')
   yy,xx=np.where(mask.cpu().numpy());pad=35
   box=(max(0,int(xx.min())-pad),max(0,int(yy.min())-pad),min(a.shape[1],int(xx.max())+pad),min(a.shape[0],int(yy.max())+pad))
   ims=[]
   for arr,name in [(b,'Ground truth'),(a,'Rendered')]:
    im=Image.fromarray(arr).crop(box);im.thumbnail((310,440))
    tile=Image.new('RGB',(330,480),'white');tile.paste(im,((330-im.width)//2,32))
    ImageDraw.Draw(tile).text((10,8),f'Frame {fid:04d} | {name}',fill='black');ims.append(tile)
   pair=Image.new('RGB',(660,480),'white');pair.paste(ims[0],(0,0));pair.paste(ims[1],(330,0))
   pair.save(DEST/'comparison'/f'{fid:08d}.jpg',quality=95);tiles[fid]=pair
  if len(rows)%50==0: print(f'Evaluated {len(rows)}/{len(ds)}; frame={fid}; PSNR={row["psnr_db"]:.3f}',flush=True)
ref=[r for r in rows if r['frame']<500]
assert len(ref)==500
digest=hashlib.sha256()
with ckpt.open('rb') as handle:
 for chunk in iter(lambda:handle.read(8*1024*1024),b''): digest.update(chunk)
checkpoint_hash=digest.hexdigest()
report={'checkpoint':str(ckpt),'checkpoint_sha256':checkpoint_hash,'iteration':state['iteration'],'gaussians':20000,'finite_weight_and_render_check':True,'render_mode':'Full trained encoder; no PCA or student conversion','camera':'22010710 (index 1)','evaluation_scope':'Frames 0..499 are also included in training; reconstruction metrics, not held-out generalization. Frame 2000 is a single adjacent untrained pose, not a test set.','evaluated_frames':len(rows),'reconstruction_500_mean':{k:float(np.mean([r[k] for r in ref])) for k in ['mae','psnr_db','foreground_mae','foreground_psnr_db']},'sample_frames':[r for r in rows if r['frame'] in samples],'all_frames':rows}
(DEST/'metrics.json').write_text(json.dumps(report,indent=2))
sheet=Image.new('RGB',(1320,1440),(235,235,235))
for i,fid in enumerate(samples[:6]):sheet.paste(tiles[fid],((i%2)*660,(i//2)*480))
sheet.save(DEST/'preview_comparison.jpg',quality=95)
print(json.dumps({k:v for k,v in report.items() if k!='all_frames'},indent=2),flush=True)
print('ACCEPTANCE_COMPLETE',flush=True)

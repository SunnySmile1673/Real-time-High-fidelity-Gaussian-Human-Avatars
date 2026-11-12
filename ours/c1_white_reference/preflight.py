from pathlib import Path
import sys,json,hashlib,os,shutil
import numpy as np,torch,codecs
sys.path.insert(0,'/root/autodl-tmp/code/v11')
import core
torch.serialization.add_safe_globals([codecs.encode,np.core.multiarray.scalar,np.dtype,type(np.dtype('float32')),type(np.dtype('float64'))])
R=Path('/root/autodl-tmp/experiment_data');O=Path('/tmp/v2_eval_20261101');O.mkdir(exist_ok=True)
result={}
for name,model,datadir,cam in [('white_jacket','white_jacket_man_20k',R/'datasets/thuman/subject02/subject02','cam00'),('black_skirt','avrex_lbn1_full',R/'datasets/avatarrex_lbn1','22010710')]:
 p=R/'models'/model/'chkpnt120000.pth';a=core.RealAssetProvider(O).load(p,'cpu')
 rows=json.loads((p.parent/'poses.json').read_text());ids=sorted(int(r['frame_id']) for r in rows)
 ip=datadir/'images'/cam if name=='white_jacket' else datadir/cam
 mp=datadir/'masks'/cam if name=='white_jacket' else datadir/cam/'mask/pha'
 imgs=sorted(int(x.stem) for x in ip.glob('*.jpg'));masks=sorted(int(x.stem) for x in mp.glob('*.jpg'))
 valid=sorted(set(ids)&set(imgs)&set(masks))
 student=O/(name+'_student.pt');s=torch.load(student,map_location='cpu',weights_only=True)
 result[name]=dict(checkpoint=str(p),checkpoint_sha256=a['asset_sha256'],gaussians=len(a['_xyz']),iteration=a['iteration'],poses=len(rows),pose_range=[min(ids),max(ids)],data_dir=str(datadir),camera=cam,image_count=len(imgs),mask_count=len(masks),valid_gt_count=len(valid),valid_gt_ids=valid,missing_test_gt=sorted(set(range(1800,1901))-set(valid)),student_hash=core.file_hash(student),student_asset_hash=s.get('asset_sha256'),student_profile=s['profile'],adapter_shape=list(s['state']['w1'].shape),student_thresholds=s['training'].get('thresholds'),student_training=s['training'].get('train_frames'),calibration=s['training'].get('gate_calibration_frames'),offline_recenter='offline_recenter_coeff' in s)
 assert result[name]['gaussians']==20000
 assert s['asset_sha256']==a['asset_sha256']
 print(name,json.dumps({k:v for k,v in result[name].items() if k!='valid_gt_ids'}),flush=True)
try:
 from torchmetrics.image.lpip import LearnedPerceptualImagePatchSimilarity
 os.environ['TORCH_HOME']=str(R/'pretrained/torch')
 metric=LearnedPerceptualImagePatchSimilarity(net_type='vgg',normalize=True).cuda().eval()
 print('LPIPS_VGG_OK',flush=True)
except Exception as e:print('LPIPS_ERROR',repr(e),flush=True)
(O/'preflight.json').write_text(json.dumps(result,indent=2))

from pathlib import Path
import datetime,hashlib,json,os,platform,subprocess,sys
import torch,numpy,scipy,gsplat
torch.set_num_threads(4);torch.set_num_interop_threads(1);torch.set_float32_matmul_precision('highest');torch.backends.cuda.matmul.allow_tf32=False;torch.backends.cudnn.allow_tf32=False
root=Path(__file__).resolve().parent;data=Path('/root/autodl-tmp/experiment_data/datasets/avatarrex_lbn1')
def sha(p):
 h=hashlib.sha256()
 with Path(p).open('rb') as f:
  for chunk in iter(lambda:f.read(8<<20),b''):h.update(chunk)
 return h.hexdigest()
gpu=subprocess.check_output(['nvidia-smi','--query-gpu=name,driver_version,memory.total','--format=csv,noheader'],text=True).strip()
record=dict(client_run_date='2026-11-03',captured_utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),python=sys.version,torch=str(torch.__version__),cuda_runtime=torch.version.cuda,numpy=numpy.__version__,scipy=scipy.__version__,gsplat=gsplat.__version__,platform=platform.platform(),gpu=gpu,cpu=next(l.split(':',1)[1].strip() for l in Path('/proc/cpuinfo').read_text().splitlines() if l.startswith('model name')),affinity=sorted(os.sched_getaffinity(0)),threads=4,interop_threads=1,precision='highest FP32; TF32 off',input_sha256={str(p):sha(p) for p in [data/'smpl_params.npz',data/'calibration_full.json']},baseline_source_sha256={str(p):sha(p) for p in [Path('/root/autodl-tmp/code/baseline')/n for n in ['test.py','scene/gaussian_model.py','scene/mlp.py','utils/smpl_utils.py']]})
(root/'environment.json').write_text(json.dumps(record,indent=2),encoding='utf-8')
manifest=[]
for i in range(1901):
 ip=data/'22010710'/f'{i:08d}.jpg';mp=data/'22010710/mask/pha'/f'{i:08d}.jpg'
 manifest.append(dict(frame_id=i,student_teacher_supervision=True,bank_fit=i<1400,quality_split='validation' if 1400<=i<=1436 else 'development_test' if 1800<=i<=1900 else 'unused_quality',timing=900<=i<=1900,image=str(ip),mask=str(mp),GT_available=ip.is_file() and mp.is_file()))
(root/'frame_manifest.json').write_text(json.dumps(manifest,indent=2),encoding='utf-8');print('ENVIRONMENT_AND_MANIFEST_COMPLETE')

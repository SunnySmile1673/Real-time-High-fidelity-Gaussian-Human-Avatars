from pathlib import Path
import json,hashlib,sys,platform,subprocess
R=Path(__file__).resolve().parent
sys.path.insert(0,str(R))
import v2_reference as e
rows=[]
for subject,model in [('black','avrex_lbn1_full'),('white','white_jacket_man_20k'),('zzr','avatarrex_22010710_20k')]:
    d=Path('/root/autodl-tmp/experiment_data/models')/model
    a=e.core.safe_checkpoint(d/'chkpnt120000.pth',None)
    assert len(a['_xyz'])==20000 and a['iteration']==120000
    rows.append(dict(subject=subject,model_dir=str(d),checkpoint_sha256=e.core.file_hash(d/'chkpnt120000.pth'),iteration=a['iteration'],gaussians=len(a['_xyz']),bone_weights_shape=list(a['_weights'].shape),poses_json_sha256=e.core.file_hash(d/'poses.json'),config_yaml_sha256=e.core.file_hash(d/'config.yaml')))
    del a
assert len({r['checkpoint_sha256'] for r in rows})==3
env=dict(python=sys.version,torch=e.torch.__version__,cuda=e.torch.version.cuda,gpu=e.torch.cuda.get_device_name(),gsplat=e.gsplat.__version__,cpu=platform.processor(),platform=platform.platform(),nvidia_smi=subprocess.check_output(['nvidia-smi','--query-gpu=name,driver_version','--format=csv,noheader']).decode())
(R.parent/'asset_audit.json').write_text(json.dumps(dict(models=rows,environment=env),indent=2))
print(json.dumps(rows,indent=2),flush=True)

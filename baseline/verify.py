import json, pathlib, torch, numpy as np
from PIL import Image
from scene.net_vis import load_model
from scene.dataset import get_dataset_type
from utils.smpl_utils import init_smpl_pose
torch.set_num_threads(4)
init_smpl_pose()
root=pathlib.Path('/root/autodl-tmp/experiment_data');out=root/'maintenance_20261101/validation/baseline';out.mkdir(parents=True,exist_ok=True)
results={}
for name in ['white_jacket_man_20k','avrex_lbn1_full']:
    folder=root/'models'/name
    poses=json.loads((folder/'poses.json').read_text());cams=json.loads((folder/'cameras.json').read_text())
    config=__import__('omegaconf').OmegaConf.load(folder/'config.yaml')
    # Read a genuine RGB/mask/pose sample through the baseline dataset loader.
    ds=get_dataset_type(config.data_dir)(config.data_dir,[int(poses[0]['frame_id'])],[0 if name.startswith('white') else 1],image_scaling=.25)
    sample=ds[0];assert sample['image'].size and np.isfinite(sample['image']).all()
    with torch.no_grad():model=load_model(str(folder))
    cam=cams[0 if name.startswith('white') else 1]
    W,H=(334,288) if name.startswith('white') else (375,512)
    K=torch.tensor(cam['K'],dtype=torch.float32,device='cuda');K[:2]*=.25
    camera={'K':K,'w2c':torch.tensor(cam['w2c'],dtype=torch.float32,device='cuda'),'width':W,'height':H}
    output=[]
    for i in [0,len(poses)//2,len(poses)-1]:
        row=poses[i];model.smpl_poses=torch.tensor(row['pose'],dtype=torch.float32);model.Rh=torch.tensor(row['Rh'],dtype=torch.float32);model.Th=torch.tensor(row['Th'],dtype=torch.float32)
        with torch.no_grad():image,alpha,_=model.render(camera,background=torch.ones(3,device='cuda'))
        assert torch.isfinite(image).all() and image.std()>.01
        file=out/f'{name}_{i}.png';Image.fromarray((image.clamp(0,1).cpu().numpy()*255).astype('uint8')).save(file)
        output.append(dict(frame=i,image=str(file),std=float(image.std())))
    # Exercise the actual baseline renderer's differentiable training path.
    model._xyz=model._xyz.detach().requires_grad_(True);model.cache_dict={}
    image,_,_=model.render(camera,background=torch.ones(3,device='cuda'));loss=image.square().mean();loss.backward()
    assert model._xyz.grad is not None and torch.isfinite(model._xyz.grad).all() and model._xyz.grad.abs().sum()>0
    results[name]=dict(gaussians=len(model._xyz),checkpoint_iteration=120000,dataset_sample_loaded=True,rendered=output,backward_pass=True,gradient_max=float(model._xyz.grad.abs().max()))
    print('PASS_BASELINE',name,flush=True)
    del model;torch.cuda.empty_cache()
(out/'results.json').write_text(json.dumps(results,indent=2))

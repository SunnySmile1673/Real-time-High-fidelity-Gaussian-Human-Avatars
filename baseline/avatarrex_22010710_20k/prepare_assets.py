from pathlib import Path
import sys
sys.path.insert(0,'/root/autodl-tmp/code/baseline')
import numpy as np
import torch
import open3d as o3d
from omegaconf import OmegaConf
from utils.smpl_utils import init_smpl,smpl
from utils.graphics_utils import rand_point_on_mesh
from utils.general_utils import storePly,fetchPly
from script.gen_weight_volume_python_fallback import generate
from validate_dataset import check
cfg=OmegaConf.load(Path(__file__).parent/'config.yaml')
data=Path(cfg.data_dir); assets=data/'gaussian'; assets.mkdir(exist_ok=True)
np.random.seed(cfg.seed); torch.manual_seed(cfg.seed); o3d.utility.random.seed(cfg.seed)
if not (assets/'lbs_weights_grid.npz').exists():
    generate(data,Path(cfg.smpl_pkl_path),depth=7,knn=8,chunk=131072)
init_smpl(cfg.smpl_pkl_path)
beta=torch.as_tensor(np.load(data/'smpl_params.npz')['betas'][0],dtype=torch.float32)
if not (assets/'template.ply').exists():
    with torch.no_grad():
        result=smpl.model(betas=beta[None],body_pose=smpl.smpl_bigpose[None,3:66])
    mesh=o3d.geometry.TriangleMesh()
    mesh.vertices=o3d.utility.Vector3dVector(result.vertices[0].cpu().numpy())
    mesh.triangles=o3d.utility.Vector3iVector(smpl.model.faces)
    assert o3d.io.write_triangle_mesh(str(assets/'template.ply'),mesh)
if not (assets/'init_body_points.ply').exists():
    mesh=o3d.io.read_triangle_mesh(str(assets/'template.ply'))
    xyz=rand_point_on_mesh(np.asarray(mesh.vertices).astype(np.float32),np.asarray(mesh.triangles).astype(np.float32),pts_num=cfg.init_num_gs)
    storePly(str(assets/'init_body_points.ply'),xyz,np.zeros_like(xyz))
xyz=fetchPly(str(assets/'init_body_points.ply'))[0]
assert np.asarray(xyz).shape==(20000,3)
if not check(cfg):
    raise SystemExit('Dataset preflight failed; training will not start.')
print('PREFLIGHT_PASSED',flush=True)

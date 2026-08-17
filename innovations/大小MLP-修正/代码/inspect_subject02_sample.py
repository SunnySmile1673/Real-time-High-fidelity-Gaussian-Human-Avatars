import sys
import types

import numpy as np
import torch

repo = "/root/autodl-tmp/mmlphuman"
sys.path.insert(0, repo)

pytorch3d_module = types.ModuleType("pytorch3d")
ops_module = types.ModuleType("pytorch3d.ops")
ops_module.knn_points = lambda *args, **kwargs: None
pytorch3d_module.ops = ops_module
sys.modules["pytorch3d"] = pytorch3d_module
sys.modules["pytorch3d.ops"] = ops_module

torch_pca_module = types.ModuleType("torch_pca")
torch_pca_module.PCA = object
sys.modules["torch_pca"] = torch_pca_module

from omegaconf import OmegaConf
from scene.dataset import get_dataset_type
from utils.smpl_utils import init_smpl_pose

init_smpl_pose()
cfg = OmegaConf.load("/root/autodl-tmp/models/avrex_lbn1_full/config.yaml")
dataset_type = get_dataset_type("/root/autodl-tmp/dataset/subject02/subject02")
dataset = dataset_type(
    datadir="/root/autodl-tmp/dataset/subject02/subject02",
    frame_ids=[0],
    cam_ids=[0],
    background=np.array(cfg.background),
    image_scaling=cfg.image_scaling,
)
print(type(dataset), len(dataset))
sample = dataset[0]
for key, value in sample.items():
    if torch.is_tensor(value):
        print(key, tuple(value.shape), value.dtype)
    else:
        print(key, type(value), value)

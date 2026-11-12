
import os
import torch
import torch.nn.functional as F

# Force all torch/torchvision weight caching into the repo before any
# torchmetrics/torchvision code gets a chance to resolve default user caches.
REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TORCH_HOME_ROOT = os.path.join(REPO_ROOT, ".torch")
TORCH_HUB_DIR = os.path.join(TORCH_HOME_ROOT, "hub")
XDG_CACHE_ROOT = os.path.join(REPO_ROOT, ".cache")
os.makedirs(os.path.join(TORCH_HUB_DIR, "checkpoints"), exist_ok=True)
os.makedirs(XDG_CACHE_ROOT, exist_ok=True)
os.environ["TORCH_HOME"] = TORCH_HOME_ROOT
os.environ["XDG_CACHE_HOME"] = XDG_CACHE_ROOT
torch.hub.set_dir(TORCH_HUB_DIR)

from torch.nn.functional import l1_loss
from torchmetrics.functional.image import peak_signal_noise_ratio, structural_similarity_index_measure
from torchmetrics.image import LearnedPerceptualImagePatchSimilarity

from scene.gaussian_model import GaussianModel

lpips_model = None
torch_home_initialized = False

def psnr(img1, img2):
    img1 = img1.permute(2,0,1)[None]
    img2 = img2.permute(2,0,1)[None]
    loss = peak_signal_noise_ratio(img1, img2, data_range=1.0)
    return loss

def ssim_loss(img1, img2, bbox=None):
    if bbox is not None:
        img1 = img1[bbox[1]:bbox[3],bbox[0]:bbox[2]]
        img2 = img2[bbox[1]:bbox[3],bbox[0]:bbox[2]]
    img1 = img1.permute(2,0,1)[None]
    img2 = img2.permute(2,0,1)[None]
    loss = 1.0 - structural_similarity_index_measure(img1, img2, data_range=1.0)
    return loss

def lpips_loss(img1, img2):
    global lpips_model, torch_home_initialized
    img1 = img1.permute(2,0,1)[None]
    img2 = img2.permute(2,0,1)[None]
    if not torch_home_initialized:
        os.environ["TORCH_HOME"] = TORCH_HOME_ROOT
        os.environ["XDG_CACHE_HOME"] = XDG_CACHE_ROOT
        torch.hub.set_dir(TORCH_HUB_DIR)
        torch_home_initialized = True
    if lpips_model is None:
        lpips_model = LearnedPerceptualImagePatchSimilarity(net_type='vgg', normalize=True).cuda()
        for p in lpips_model.parameters(): p.requires_grad = False
    loss = lpips_model(img1, img2)
    return loss

def dxyz_smooth_loss(gaussians: GaussianModel):
    dxyz_vt = gaussians.get_dxyz_vt
    N, N_nbr = dxyz_vt.shape[0], gaussians.nbr_vt.shape[1]
    dxyz_nbrs = torch.index_select(dxyz_vt, 0, gaussians.nbr_vt.reshape(-1)).reshape(N, N_nbr, -1)
    loss = torch.linalg.vector_norm(dxyz_nbrs - dxyz_vt.unsqueeze(1), dim=-1, ord=2).mean()
    return loss

def gaussian_scaling_loss(scaling, threshold=0.01):
    scale_sub = scaling - threshold
    loss = torch.where(scale_sub > 0, scaling, torch.tensor(0, device=scaling.device)).mean()
    return loss

from pathlib import Path
import os
os.environ.setdefault('TORCH_CUDA_ARCH_LIST','8.9')
os.environ.setdefault('MAX_JOBS','2')
from torch.utils.cpp_extension import load
ext=load(name='avatar_power_raster_counter_v1',sources=[str(Path(__file__).with_suffix('.cu'))],extra_cuda_cflags=['-O3'],verbose=False)

def measure(e,torch,state,vp,kp,bg,W,H,stop=1e-4,verify=True):
    rgb,alpha,m=e.gsplat.rasterization(means=state['world_xyz'],quats=None,scales=None,
        opacities=state['opacity'],colors=(state['sh0'][:,0]*.28209479177387814+.5).clamp_min(0),
        viewmats=vp,Ks=kp,width=W,height=H,near_plane=.1,packed=False,
        backgrounds=bg,covars=state['world_covariance'])
    counts,replay_alpha=ext.count_raster(m['means2d'].contiguous(),m['conics'].contiguous(),
        state['opacity'].contiguous(),m['isect_offsets'].contiguous(),m['flatten_ids'].contiguous(),W,H,stop)
    error=float((alpha[0,:,:,0]-replay_alpha).abs().max()) if verify else None
    if verify:assert error<2e-5,('raster replay mismatch',error)
    tested,passed,contributions,stopped=map(int,counts.cpu().tolist())
    return dict(candidate_tests=tested,alpha_passes=passed,contributions=contributions,
        early_stopped_pixels=stopped,tile_intersections=int(m['flatten_ids'].numel()),
        visible_gaussians=int((m['radii']>0).sum()),pixels=W*H,
        raster_scalar_ops=15*tested+2*passed+7*contributions+7*W*H,
        raster_comparisons=2*tested+passed,
        alpha_replay_max_abs=error,stop_threshold=stop,
        projection_analytical_included=False,sorting_included=False)

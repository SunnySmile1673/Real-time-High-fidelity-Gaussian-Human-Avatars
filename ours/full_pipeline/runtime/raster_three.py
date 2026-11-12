from pathlib import Path
import os,numpy as np,torch
from torch.utils.cpp_extension import load
from rtl_gate import gate_lists
from rtl_kernel import abc
R=Path(__file__).parent
os.environ.setdefault('TORCH_CUDA_ARCH_LIST','8.9');os.environ.setdefault('MAX_JOBS','2')
ext=load(name='avatar_three_p12_policy_v2',sources=[str(R/'raster_three.cu')],extra_cuda_cflags=['-O3'],verbose=False)
ABC_LUT=np.asarray([abc(h) for h in range(65536)],dtype='float32')
def measure(e,state,vp,kp,bg,W,H,paired=False,quality=False):
    _,_,m=e.gsplat.rasterization(means=state['world_xyz'],quats=None,scales=None,opacities=state['opacity'],colors=(state['sh0'][:,0]*.28209479177387814+.5).clamp_min(0),viewmats=vp,Ks=kp,width=W,height=H,near_plane=.1,packed=False,backgrounds=bg,covars=state['world_covariance'])
    xy=m['means2d'][0].detach().cpu().numpy().astype('float32');con=m['conics'][0].detach().cpu().numpy().astype('float32');op=state['opacity'].detach().cpu().numpy().reshape(-1)
    with np.errstate(over='ignore',invalid='ignore'):screen=np.column_stack([xy,con[:,0]*.5,con[:,1],con[:,2]*.5,op]).astype('float16').view('uint16')
    off=m['isect_offsets'].detach().cpu().numpy().reshape(-1);ids=m['flatten_ids'].detach().cpu().numpy().reshape(-1)
    params=screen.view('float16').astype('float32');xb=xy.view('uint32');params[:,:2]=((xb+255+((xb>>9)&1))&np.uint32(0xfffffe00)).view('float32')
    for k in range(2,5):params[:,k]=ABC_LUT[screen[:,k]]
    assert np.isfinite(params[ids]).all(), 'nonfinite referenced projection'
    gpu=torch.tensor(params,device='cuda');colors=(state['sh0'][:,0]*.28209479177387814+.5).clamp_min(0).contiguous()
    masks,legal=gate_lists(screen,off,ids,W,H) if paired else (np.full(len(ids),15,np.uint8),0)
    variants={};images={}
    policy=[('base',False,1e-4)]
    if paired:policy += [('gate_only',True,1e-4),('stop_only',False,.001),('combined',True,.001)]
    for name,gate,stop in policy:
        mask=torch.tensor(masks if gate else np.full(len(ids),15,np.uint8),device='cuda')
        counts,alpha,rgb,vector_rounds=ext.count(gpu,m['isect_offsets'].contiguous(),m['flatten_ids'].contiguous(),mask,colors,W,H,stop)
        tested,passed,contrib,stopped,skipped=map(int,counts.cpu().tolist())
        variants[name]=dict(candidate_tests=tested,alpha_passes=passed,contributions=contrib,early_stopped_pixels=stopped,subtile_skipped_pixel_tests=skipped,tile_intersections=len(ids),gate_integer_mul=48*int(legal) if gate else 0,pixels=W*H,raster_scalar_ops=24*tested+9*W*H,vector_test_rounds=int(vector_rounds),stop_threshold=stop)
        if quality and paired:
            images[name]=rgb
            if name!='base':
                delta=(rgb-images['base']).double();mse=float(delta.square().mean());v=variants[name]
                v['quality_vs_same_state_base']=dict(rgb_psnr_db=-10*np.log10(max(mse,1e-30)),rgb_mse=mse,rgb_max_abs=float(delta.abs().max()),changed_pixels=int((delta.abs().amax(-1)>1/255).sum()),reference='same state, same P12 kernel and RGB approximation, no gate + Tstop1e-4; not GT and not full RTL RGB verification')
    return dict(variants=variants,geometry_input_scope='FP32 architecture reference + common production kernel input encodings',rgb_scope='paired software P12 kernel/transmittance and common approximate RGB accumulation; not full-chain RTL',referenced_params_finite=True)

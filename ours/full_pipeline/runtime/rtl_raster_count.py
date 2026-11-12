from pathlib import Path
import os,json
import numpy as np
import torch
from torch.utils.cpp_extension import load
from rtl_gate import gate_lists
from rtl_kernel import value,abc,half
ROOT=Path(__file__).parent
os.environ.setdefault('TORCH_CUDA_ARCH_LIST','8.9')
os.environ.setdefault('MAX_JOBS','2')
ext=load(name='avatar_rtl_p12_raster_v1',sources=[str(ROOT/'rtl_raster_count.cu')],
    extra_cuda_cflags=['-O3'],verbose=False)

def validate():
    data=json.loads((ROOT/'RTL核函数验证向量.json').read_text())
    ps=[];xy=[];expected=[]
    for row in data['vectors']:
        w=int(row['param'],16)
        ps.append([value((w&((1<<23)-1))<<9),value(((w>>23)&((1<<23)-1))<<9),
            abc((w>>46)&65535),abc((w>>62)&65535),abc((w>>78)&65535),half((w>>94)&65535)])
        xy.append([row['x'],row['y']]);expected.append(row['expected'])
    got=ext.validate(torch.tensor(np.array(ps),device='cuda'),torch.tensor(xy,dtype=torch.int32,device='cuda')).cpu().numpy().astype('int64')
    got[:,0]&=0xffffffff
    want=np.asarray(expected,dtype='int64');bad=np.flatnonzero((got!=want).any(1))
    result={'vectors':len(xy),'exact_q_alpha_flags_matches':len(xy)-len(bad),'mismatch_count':len(bad),
        'first_mismatches':[{'index':int(i),'got':got[i].tolist(),'expected':want[i].tolist()} for i in bad[:8]]}
    (ROOT/'results/rtl_kernel_cuda_validation.json').write_text(json.dumps(result,indent=2))
    assert not len(bad),result
    print(result,flush=True)
    return result

def measure(e,state,vp,kp,bg,W,H):
    _,_,m=e.gsplat.rasterization(means=state['world_xyz'],quats=None,scales=None,
        opacities=state['opacity'],colors=(state['sh0'][:,0]*.28209479177387814+.5).clamp_min(0),
        viewmats=vp,Ks=kp,width=W,height=H,near_plane=.1,packed=False,
        backgrounds=bg,covars=state['world_covariance'])
    xy=m['means2d'][0].detach().cpu().numpy().astype('float32')
    con=m['conics'][0].detach().cpu().numpy().astype('float32')
    op=state['opacity'].detach().cpu().numpy().reshape(-1)
    screen=np.column_stack([xy,con[:,0]*.5,con[:,1],con[:,2]*.5,op]).astype('float16').view('uint16')
    offsets=m['isect_offsets'].detach().cpu().numpy().reshape(-1)
    ids=m['flatten_ids'].detach().cpu().numpy().reshape(-1)
    masks,legal=gate_lists(screen,offsets,ids,W,H)
    params=screen.view('float16').astype('float32')
    xb=xy.view('uint32');params[:,:2]=((xb+255+((xb>>9)&1))&np.uint32(0xfffffe00)).view('float32')
    for k in range(2,5):params[:,k]=np.array([abc(int(h)) for h in screen[:,k]],dtype='float32')
    counts,_=ext.count(torch.tensor(params,device='cuda'),m['isect_offsets'].contiguous(),
        m['flatten_ids'].contiguous(),torch.tensor(masks,device='cuda'),W,H)
    tested,passed,contrib,stopped,skipped=map(int,counts.cpu().tolist())
    radii=m['radii'];visible=int((radii>0).all(-1).sum()) if radii.ndim==3 else int((radii>0).sum())
    return dict(candidate_tests=tested,alpha_passes=passed,contributions=contrib,
        early_stopped_pixels=stopped,subtile_skipped_pixel_tests=skipped,
        tile_intersections=len(ids),gate_legal_jobs=int(legal),gate_integer_mul=48*int(legal),
        visible_gaussians=visible,pixels=W*H,
        raster_scalar_ops=24*tested+9*W*H,
        raster_comparisons=2*tested+passed,stop_threshold=.001,
        model='Production P12 kernel + T3_Q500 integer subtile gate; trace-validated',
        geometry_input_scope='FP32 fixed384 frontend reference projected by gsplat, then production input encodings',
        projection_analytical_included=False,sorting_included=False)

if __name__=='__main__':validate()

"""Paired real gsplat RGB check for shared skinning; no GT/RTL claim."""
from pathlib import Path
import sys,json,subprocess,os
import numpy as np
R=Path(__file__).resolve().parent;Q=R/'quality_frames';Q.mkdir(exist_ok=True)
if len(sys.argv)>1:
    subject,skin=sys.argv[1:3]
    sys.argv=[str(R/'runtime/measure_three.py'),'--subject',subject,'--case','Compact_Gate','--skinning',skin,'--frames','1','--repeat','99']
    source=(R/'runtime/measure_three.py').read_text().split('rows=[];start_time')[0]
    holder={'__file__':str(R/'runtime/measure_three.py'),'__name__':'shared_quality_setup'}
    exec(compile(source,'quality_setup','exec'),holder)
    ns=holder['ns'];torch=holder['torch'];core=holder['core'];core.Frontend.__call__=ns['unfused']
    pics={};visible={}
    for i in [900,936,1000,1100,1200,1300,1400,1500,1600,1700,1800,1900]:
        ns['alignment'].reset()
        state=ns['front'](*(ns['seq'][k][i] for k in ['pose','Rh','Th']))
        rgb,alpha,m=ns['e'].gsplat.rasterization(means=state['world_xyz'],quats=None,scales=None,opacities=state['opacity'],colors=(state['sh0'][:,0]*.28209479177387814+.5).clamp_min(0),viewmats=ns['vp'],Ks=ns['kp'],width=1280,height=720,near_plane=.1,packed=False,backgrounds=ns['bg'],covars=state['world_covariance'])
        pics[str(i)]=rgb[0].clamp(0,1).cpu().numpy()
        radii=m['radii'].cpu().numpy();visible[str(i)]=(radii[0]>0).all(-1) if radii.ndim==3 else radii.reshape(-1)>0
    np.savez_compressed(Q/f'{subject}_{skin}.npz',**pics)
    np.savez_compressed(Q/f'{subject}_{skin}_visible.npz',**visible)
else:
    env=dict(os.environ);env['PATH']='/root/miniconda3/envs/mmlphuman/bin:/usr/local/cuda/bin:'+env.get('PATH','');env['TORCH_CUDA_ARCH_LIST']='8.9'
    result=[]
    for subject in ['black','white','zzr']:
        for skin in ['dense','shared']:
            target=Q/f'{subject}_{skin}.npz'
            if not target.exists():
                with (Q/f'{subject}_{skin}.log').open('w') as f:
                    r=subprocess.run([sys.executable,str(__file__),subject,skin],env=env,stdout=f,stderr=subprocess.STDOUT)
                if r.returncode:raise RuntimeError((Q/f'{subject}_{skin}.log').read_text()[-2500:])
        dense=np.load(Q/f'{subject}_dense.npz');shared=np.load(Q/f'{subject}_shared.npz')
        xyz0=np.load(R/'results'/subject/'Compact_Gate_quality_xyz.npz');xyz1=np.load(R/'results'/subject/'Compact_Gate_shared_quality_xyz.npz')
        v0=np.load(Q/f'{subject}_dense_visible.npz');v1=np.load(Q/f'{subject}_shared_visible.npz')
        rows=[];visible_dist=[]
        for key in dense.files:
            delta=(shared[key]-dense[key]).astype('float64');mse=float(np.mean(delta**2))
            rows.append(dict(frame=int(key),mse=mse,psnr_db=-10*np.log10(max(mse,1e-30)),max_abs=float(np.max(np.abs(delta))),changed_pixels=int((np.max(np.abs(delta),axis=-1)>1/255).sum())))
            dist=np.linalg.norm(xyz0[key]-xyz1[key],axis=1);visible_dist.append(dist[v0[key]|v1[key]])
        vd=np.concatenate(visible_dist);mse=float(np.mean([r['mse'] for r in rows]))
        result.append(dict(subject=subject,mse=mse,psnr_db=-10*np.log10(max(mse,1e-30)),max_abs=max(r['max_abs'] for r in rows),changed_pixels_mean=float(np.mean([r['changed_pixels'] for r in rows])),visible_xyz_mean=float(vd.mean()),visible_xyz_rmse=float(np.sqrt(np.mean(vd**2))),visible_xyz_p95=float(np.quantile(vd,.95)),visible_xyz_max=float(vd.max()),frames=rows,scope='K1 same a128 and FP32 gsplat, only skinning differs; union of projected visible radii for visible XYZ; no GT or RTL'))
    meanmse=float(np.mean([r['mse'] for r in result]))
    output=dict(per_model=result,average=dict(mse=meanmse,psnr_from_mean_mse=-10*np.log10(max(meanmse,1e-30)),mean_psnr_db=float(np.mean([r['psnr_db'] for r in result])),max_abs_mean=float(np.mean([r['max_abs'] for r in result])),changed_pixels_mean=float(np.mean([r['changed_pixels_mean'] for r in result]))),scope='paired FP32 software rendering, not GT')
    (R/'shared_rgb_quality.json').write_text(json.dumps(output,indent=2));print(output['average'],flush=True)

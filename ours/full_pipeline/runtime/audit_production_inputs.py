"""Audit a warning from narrowing unused projections; never ignore active NaNs."""
from pathlib import Path
import sys,json,time
ROOT=Path(__file__).parent
src=(ROOT/'measure_work.py').read_text().split('observed=[]')[0]
sys.argv=[str(ROOT/'measure_work.py'),'--case','RTL_precision_model','--frames','1001']
ns={'__file__':str(ROOT/'measure_work.py'),'__name__':'audit_setup'}
exec(compile(src,'audit_final_setup','exec'),ns)
ns=ns['ns']
torch,np,e=ns['torch'],ns['np'],ns['e']
ns['core'].Frontend.__call__=ns['unfused']
eng=ns['engine'](900,1001);rows=[];near=0;t0=time.time()
for j in range(1001):
    state=eng.step(j)
    _,alpha,m=e.gsplat.rasterization(means=state['world_xyz'],quats=None,scales=None,
        opacities=state['opacity'],colors=(state['sh0'][:,0]*.28209479177387814+.5).clamp_min(0),
        viewmats=ns['vp'],Ks=ns['kp'],width=1280,height=720,near_plane=.1,packed=False,
        backgrounds=ns['bg'],covars=state['world_covariance'])
    xy=m['means2d'][0];con=m['conics'][0]
    raw=torch.cat([xy,con[:,0:1]*.5,con[:,1:2],con[:,2:3]*.5,state['opacity'].reshape(-1,1)],1)
    finite=torch.isfinite(raw.half()).all(1)
    used=m['flatten_ids'].long().unique()
    bad=int((~finite[used]).sum())
    assert bad==0,('nonfinite referenced kernel params',900+j,bad)
    assert torch.isfinite(alpha).all()
    if j%4==0:
        scores=ns['net'].components(ns['seq']['pose'][900+j,3:66])[2]
        lo=float(np.float16(ns['threshold']));hi=ns['threshold']
        near+=int(((scores>=min(lo,hi))&(scores<max(lo,hi))).sum())
    rows.append({'frame':900+j,'nonfinite_unreferenced_params':int((~finite).sum()),
        'nonfinite_referenced_params':bad,'referenced_gaussians':len(used)})
    if j%200==0:print('INPUT_AUDIT',j,round(time.time()-t0,2),flush=True)
r={'frames':1001,'nonfinite_referenced_total':sum(x['nonfinite_referenced_params'] for x in rows),
   'frames_with_unused_half_overflow':sum(x['nonfinite_unreferenced_params']>0 for x in rows),
   'float_vs_half_threshold_activation_differences':near,
   'float_threshold':ns['threshold'],'hardware_half_threshold':float(np.float16(ns['threshold'])),
   'scope':'finite inputs used by actual tile references; half-threshold check on all251 anchor poses; not full RTL frontend numeric equivalence',
   'rows':rows}
(ROOT/'results/production_projection_input_audit.json').write_text(json.dumps(r,indent=2))
print('INPUT_AUDIT_DONE',{k:v for k,v in r.items() if k!='rows'},flush=True)

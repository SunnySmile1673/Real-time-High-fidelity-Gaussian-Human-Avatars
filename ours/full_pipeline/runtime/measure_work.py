"""Isolated full-sequence workload measurement; never rewrites frozen releases."""
import argparse, collections, hashlib, json, os, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
p = argparse.ArgumentParser()
p.add_argument('--case', choices=['Original', 'Compact_Gate', 'Temporal_only', 'Full_K4','RTL_F_reference','RTL_precision_model'], required=True)
p.add_argument('--frames', type=int, default=1001)
p.add_argument('--preflight', action='store_true')
p.add_argument('--render-count', action='store_true')
p.add_argument('--rtl-backend', action='store_true')
opt = p.parse_args()
assert 1 <= opt.frames <= 1001
source = (ROOT/'evaluate_black_a128.py').read_text()
prefix = source.split('# First pass counts a common')[0]
prefix = prefix.replace("if dest.exists():print('SKIP_COMPLETE',name);sys.exit(0)", '')
is_rtl_reference=opt.case in ['RTL_F_reference','RTL_precision_model']
final_assets=ROOT.parent/'final_assets'
if is_rtl_reference:
    prefix=prefix.replace("model/'frozen_v11_a128.pt'",repr(str(final_assets/'real_medium_a40_student_bias11r0p475_gate30.pt')))
    prefix=prefix.replace("([63,192,128],128)","([63,192,128],40)")
    prefix=prefix.replace("saved['training']['thresholds']['deployed']", "saved['training']['derived_gate30_calibration']['threshold']")
    prefix=prefix.replace("folder/(name+'_bank8.pt.gz')", "Path("+repr(str(final_assets/'gate0.3_b8.pt'))+")")
    prefix=prefix.replace("torch.load(__import__('io').BytesIO(gzip.decompress(bankpath.read_bytes())),map_location='cuda',weights_only=True)","torch.load(bankpath,map_location='cuda',weights_only=True)")
# Change only this isolated setup's camera, with independently scaled pixel axes.
prefix = prefix.replace("W,H=map(int,cal['imgSize']);", "original_W,original_H=map(int,cal['imgSize']);K[0,:]*=1280/original_W;K[1,:]*=720/original_H;W,H=1280,720;")
sys.argv = [str(ROOT/'evaluate_black_a128.py'), '--case', 'Full_K4' if is_rtl_reference else opt.case]
ns = {'__file__': str(ROOT/'evaluate_black_a128.py'), '__name__': 'isolated_setup'}
exec(compile(prefix, str(ROOT/'evaluate_black_a128.py'), 'exec'), ns)
torch, np, e, core = (ns[k] for k in ['torch','np','e','core'])
torch.set_grad_enabled(False)
front, net = ns['front'], ns['net']
asset = front.a
if is_rtl_reference:
    import inspect
    core._shared_bones=torch.as_tensor(np.load(final_assets/'prototype_bone_id.npy').astype('int64'),device='cuda')
    core._shared_weights=torch.as_tensor(np.load(final_assets/'prototype_weight_code.npy').astype('float32')/32768,device='cuda')
    core._shared_mapping=torch.as_tensor(np.load(final_assets/'prototype_id.npy').astype('int64'),device='cuda')
    assert list(core._shared_bones.shape)==[384,4] and len(core._shared_mapping)==20000
    text=inspect.getsource(ns['unfused'])
    needle="Gw = torch.einsum('nj,jab->nab', a['_weights'], G)"
    replacement="P = (_shared_weights[...,None,None]*G[_shared_bones]).sum(1)\n        Gw = P[_shared_mapping]"
    assert text.count(needle)==1
    import textwrap
    exec(compile(textwrap.dedent(text.replace(needle,replacement)),'fixed384_frontend','exec'),core.__dict__)
    ns['unfused']=core.__dict__['__call__']
    core.Frontend.__call__=ns['unfused']
meta = dict(case=opt.case, frames=opt.frames, start=900, resolution=[1280,720],
    camera=ns['camera'], intrinsics=ns['K'].tolist(), original_resolution=[ns['original_W'],ns['original_H']],
    profile=ns['saved']['profile'] if net is not None else 'original_300_mlp',
    threshold=ns['threshold'], K=ns['k'],
    gaussians=len(asset['_xyz']), control_points=len(asset['dxyz_vt']),
    bone_weights=list(asset['_weights'].shape), adapter_shape=list(net.w1.shape) if net is not None else None,
    checkpoint_sha256=ns['a']['asset_sha256'],
    student_sha256=core.file_hash(final_assets/'real_medium_a40_student_bias11r0p475_gate30.pt' if is_rtl_reference else ns['model']/'frozen_v11_a128.pt') if net is not None else None,
    bank_sha256=core.file_hash(ns['bankpath']) if ns['bank'] is not None else None,
    source_sha256={f.name:core.file_hash(f) for f in ROOT.glob('*.py')},
    precision='FP32 highest; TF32 disabled',
    metric='executed unfused equation operation equivalents; not hardware instructions',
    cpu_bone_model_ops_per_solve=112*(54+55+55)+60*55)
assert meta['gaussians']==20000 and meta['bone_weights']==[20000,55]
if net is not None:
    assert meta['adapter_shape']==[300,40 if is_rtl_reference else 128,128]
if is_rtl_reference:
    meta.update(reference_scope='FP32 functional reference for frozen gate30 a40 + fixed384, not bit-exact RTL emulation',
        shared_prototypes=384,rtl_precision_emulated=False,
        final_configuration_complete=False)
precision_calls=[]
if opt.case=='RTL_precision_model':
    from rtl_network import Network as RTLNetwork
    precision_net=RTLNetwork(ROOT/'final_bins')
    assert np.array_equal(precision_net.part,net.part_ids.cpu().numpy())
    def encoded_forward(features):
        output=precision_net(features.detach().cpu().numpy())
        precision_calls.append(len(precision_net.last_ids))
        return torch.as_tensor(output,device=features.device)
    net.forward=encoded_forward
    meta.update(network_model='Production binary FP16 weights, BFP/FP16 activations, four-accumulator dot tree, COEFF11 E4M6 bias10',
        encoded_gate_threshold=float(precision_net.threshold),
        network_precision_emulated=True,
        network_fixed_mul_per_anchor=334848,network_fixed_add_per_anchor=362880,
        network_mul_per_active_adapter=6400,network_add_per_active_adapter=6720,
        frontend_numeric_scope='Production M04 network; remaining FK/basis/LBS/temporal/projection use floating architectural reference',
        network_binary_sha256={f:core.file_hash(ROOT/'final_bins'/f) for f in ['network_model.bin','network_meta.bin']})
if opt.preflight:
    eng=ns['engine'](900,opt.frames)
    state=eng.step(0)
    image=ns['render'](state)
    torch.cuda.synchronize()
    assert list(image.shape)==[720,1280,3] and torch.isfinite(image).all()
    meta['first_frame_shape']=list(image.shape)
    meta['finite']=True
    (ROOT/'results'/('preflight_'+opt.case+'.json')).write_text(json.dumps(meta,indent=2))
    print(json.dumps(meta,indent=2),flush=True)
    raise SystemExit(0)
observed=[]
if net is not None:
    old_adapter=net.adapter
    def adapter(selected,ids):
        observed.append(len(ids));return old_adapter(selected,ids)
    net.adapter=adapter
core.Frontend.__call__=ns['unfused']
if opt.render_count:
    if opt.rtl_backend:
        assert is_rtl_reference
        from rtl_raster_count import measure as rtl_raster
        measure_raster=lambda e,torch,state,vp,kp,bg,W,H:rtl_raster(e,state,vp,kp,bg,W,H)
    else:
        from raster_count import measure as measure_raster
eng=ns['engine'](900,opt.frames)
rows=[]
t0=time.time()
for j in range(opt.frames):
    observed.clear()
    precision_calls.clear()
    before=front.inner.counts.copy()
    meter=e.Counter()
    with meter:
        state=eng.step(j)
    if meter.unknown:
        raise RuntimeError(dict(meter.unknown))
    full=front.inner.counts['full_frontend']-before['full_frontend']
    bones=front.inner.counts['bone_solve']-before['bone_solve']
    analytical=bones*meta['cpu_bone_model_ops_per_solve']
    if ns['mode']=='temporal' and j%ns['k']:
        analytical+=120*21*(2 if len(eng.trace[-1]['temporal_anchor_frames'])==2 else 1)
    network_ops=0;network_mul=0
    if opt.case=='RTL_precision_model':
        assert len(precision_calls)==full
        network_mul=334848*full+6400*sum(precision_calls)
        network_ops=network_mul+362880*full+6720*sum(precision_calls)
    assert torch.isfinite(state['world_xyz']).all()
    rows.append(dict(frame=900+j,local_frame=j,kind='anchor' if j%ns['k']==0 else 'predicted',
        frontend_ops=meter.total+analytical+network_ops, frontend_mac=meter.mac+network_mul,
        analytic_ops=analytical, full_calls=full,bone_calls=bones,
        executed_adapters=sum(precision_calls) if opt.case=='RTL_precision_model' else sum(observed),
        production_network_ops=network_ops,
        logical_read_bytes=meter.read_bytes,logical_write_bytes=meter.write_bytes,
        by_op=dict(meter.by_op)))
    if opt.render_count:
        rows[-1]['render']=measure_raster(e,torch,state,ns['vp'],ns['kp'],ns['bg'],1280,720)
        if j==0:
            from projection_accounting import account
            meta['projection_accounting']=account(e,torch,state,ns['vp'],ns['kp'],1280,720)
    if j%50==0:print('COUNT',opt.case,j,round(time.time()-t0,2),flush=True)
torch.cuda.synchronize()
meta.update(elapsed_seconds=time.time()-t0,counts=rows,
    totals={k:sum(r[k] for r in rows) for k in ['frontend_ops','frontend_mac','analytic_ops','full_calls','bone_calls','executed_adapters']},
    render_work_included=opt.render_count)
out=ROOT/'results'/(('rtl_rgb_work_' if opt.rtl_backend else 'rgb_work_' if opt.render_count else 'work_')+opt.case+'.json')
out.write_text(json.dumps(meta,indent=2))
print('COMPLETE',str(out),meta['totals'],flush=True)

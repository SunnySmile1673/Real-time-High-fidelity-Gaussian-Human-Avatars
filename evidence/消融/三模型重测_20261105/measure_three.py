"""Subject-paired software activity experiment; no claim of hardware cycles."""
from pathlib import Path
import argparse, json, inspect, textwrap, types, hashlib, time, gzip
R=Path(__file__).resolve().parent
p=argparse.ArgumentParser();p.add_argument('--subject',choices=['black','white','zzr'],required=True)
p.add_argument('--case',choices=['Original','Compact_Gate','Temporal_only','Full_K4'],required=True)
p.add_argument('--frames',type=int,default=1001);p.add_argument('--repeat',type=int,default=1)
p.add_argument('--skinning',choices=['auto','dense','shared'],default='auto')
args=p.parse_args();out=R.parent/'results'/args.subject;out.mkdir(parents=True,exist_ok=True)
tag=args.case+('' if args.skinning=='auto' else '_'+args.skinning)
dest=out/f'{tag}_r{args.repeat}.json'
if dest.exists():raise SystemExit('Already complete '+str(dest))
models={'black':'avrex_lbn1_full','white':'white_jacket_man_20k','zzr':'avatarrex_22010710_20k'}
datasets={'black':'avatarrex_lbn1','white':'thuman/subject02/subject02','zzr':'avatarrex_22010710'}
prefix=(R/'evaluate_black_a128.py').read_text().split('# First pass counts a common')[0]
prefix=prefix.replace("if dest.exists():print('SKIP_COMPLETE',name);sys.exit(0)", '')
prefix=prefix.replace("model=D/'models/avrex_lbn1_full';dataset=D/'datasets/avatarrex_lbn1'",f"model=D/'models/{models[args.subject]}';dataset=D/'datasets/{datasets[args.subject]}'")
if args.subject=='zzr':
    prefix=prefix.replace("model/'frozen_v11_a128.pt'", "Path('/tmp/avat3r_three_20261105/zzr_training/wide128_fullrange/final_student.pt')")
if args.subject=='white':
    start=prefix.index("sm=np.load(dataset/'smpl_params.npz')")
    end=prefix.index("seq={key:",start)
    prefix=prefix[:start]+"rows=sorted(json.loads((model/'poses.json').read_text()),key=lambda r:r['frame_id'])\nraw={k:np.asarray([r[k] for r in rows[:1901]],dtype='float32') for k in ['pose','Rh','Th']}\npose=raw['pose']\n"+prefix[end:]
    prefix=prefix.replace("camera='22010710';cal=json.loads((dataset/'calibration_full.json').read_text())[camera]", "camera='cam00';cal=json.loads((dataset/'calibration.json').read_text())[camera]")
    prefix=prefix.replace("W,H=map(int,cal['imgSize']);", "W,H=e.Image.open(dataset/'images'/camera/'00001800.jpg').size;")
prefix=prefix.replace("W,H=map(int,cal['imgSize']);", "W,H=map(int,cal['imgSize']);original_W,original_H=W,H;K[0,:]*=1280/W;K[1,:]*=720/H;W,H=1280,720;")
if args.subject=='white':
    prefix=prefix.replace(".size;vp=", ".size;original_W,original_H=W,H;K[0,:]*=1280/W;K[1,:]*=720/H;W,H=1280,720;vp=")
# Gate thresholds are frozen; no need to rescan their training trajectories.
start=prefix.index("scan=new_student();")
end=prefix.index("deployed=saved",start)
prefix=prefix[:start]+"thresholds={}\n"+prefix[end:]
prefix=prefix.replace(";del scan,scores", "")
prefix=prefix.replace("folder=ROOT/'results'",f"folder=Path({str(out)!r})")
# Install subject-specific shared384 before residual fitting, identically in C2 and C1+C2.
shared=(args.case in ['Temporal_only','Full_K4']) if args.skinning=='auto' else args.skinning=='shared'
prefix=prefix.replace("bank=None;bankpath=folder/(name+'_bank8.pt.gz')", f"from shared_setup import install_shared\nif {shared!r}: install_shared(core,a,folder)\nbank=None;bankpath=folder/(name+{'_shared384_bank8.pt.gz' if shared else '_dense55_bank8.pt.gz'!r})")
import sys
sys.argv=[str(R/'evaluate_black_a128.py'),'--case',args.case]
ns={'__file__':str(R/'evaluate_black_a128.py'),'__name__':'isolated_three_setup'}
exec(compile(prefix,'subject_setup','exec'),ns)
torch,np,e,core=(ns[x] for x in ('torch','np','e','core'))
torch.set_grad_enabled(False)
from virtual_cycles import TraceCounterMixin
class TraceCounter(TraceCounterMixin,e.Counter):pass
e.Counter=TraceCounter
front,net=ns['front'],ns['net'];a=front.a
assert len(a['_xyz'])==20000 and a['iteration']==120000
core.Frontend.__call__=ns['unfused']
from raster_three import measure
seen=[]
if net is not None:
    original_adapter=net.adapter
    def adapter(selected,ids):seen.append(len(ids));return original_adapter(selected,ids)
    net.adapter=adapter
rows=[];start_time=time.time();eng=ns['engine'](900,args.frames)
quality_xyz={}
quality_ids={0,36,100,200,300,400,500,600,700,800,900,1000}
for j in range(args.frames):
    seen.clear();before=front.inner.counts.copy();meter=e.Counter()
    with meter:state=eng.step(j)
    if meter.unknown:raise RuntimeError(dict(meter.unknown))
    full=front.inner.counts['full_frontend']-before['full_frontend'];bones=front.inner.counts['bone_solve']-before['bone_solve']
    analytic=bones*(112*(54+55+55)+60*55)
    if ns['mode']=='temporal' and j%4:analytic+=120*21*len(eng.trace[-1]['temporal_anchor_frames'])
    assert torch.isfinite(state['world_xyz']).all()
    if j in quality_ids and args.repeat==1:quality_xyz[str(900+j)]=state['world_xyz'].cpu().numpy()
    render=measure(e,state,ns['vp'],ns['kp'],ns['bg'],1280,720,paired=args.case=='Full_K4' and args.skinning=='auto',quality=j in quality_ids)
    weight_params=sum(v.numel() for key,v in net.named_parameters() if key not in ['w1','b1','w2','b2']) if net is not None else sum(v.numel() for v in a['encoder_feat_params'].values())
    weight_bytes=(weight_params*full+(128*128+128+30*128+30)*sum(seen))*4
    row=dict(frame=900+j,frontend_ops=meter.total+analytic,frontend_mac=meter.mac,analytic_ops=analytic,full_calls=full,bone_calls=bones,executed_adapters=sum(seen),network_weight_bytes=weight_bytes,by_op=dict(meter.by_op),cycle_events=meter.events(),render=render)
    if net is not None and args.case=='Compact_Gate':
        # Same weights, threshold and pose: all-compute-then-mask vs real sparse issue.
        pose=ns['seq']['pose'][900+j,3:66]
        with e.Counter() as dense_meter:dense=net(pose,dense_mask=True)
        with e.Counter() as sparse_meter:sparse=net(pose)
        assert not dense_meter.unknown and not sparse_meter.unknown
        err=float((dense-sparse).abs().max());assert err<2e-5,err
        active=int((net.components(pose)[2]>=ns['threshold']).sum())
        slots=128*128+128+30*128+30
        row['E1']=dict(active=active,ref_ops=dense_meter.total,ours_ops=sparse_meter.total,ref_adapter_weight_bytes=300*slots*4,ours_adapter_weight_bytes=active*slots*4,ref_zero_mask_included=True,max_output_abs_error=err,ref_cycle_events=dense_meter.events(),ours_cycle_events=sparse_meter.events())
    rows.append(row)
    if j%50==0:print('COUNT',args.subject,args.case,args.repeat,j,round(time.time()-start_time,1),flush=True)
meta=dict(subject=args.subject,model=str(ns['model']),case=tag,skinning='shared384' if shared else 'Dense55',repeat=args.repeat,gaussians=20000,iteration=120000,frames=args.frames,start=900,resolution=[1280,720],original_resolution=[ns['original_W'],ns['original_H']],camera=ns['camera'],intrinsics=ns['K'].tolist(),K=ns['k'],threshold=ns['threshold'],checkpoint_sha256=a['asset_sha256'],pose_trace_sha256=hashlib.sha256(b''.join(ns['raw'][k].tobytes() for k in ['pose','Rh','Th'])).hexdigest(),student_sha256=core.file_hash(ns['model']/'frozen_v11_a128.pt' if args.subject!='zzr' else R.parent/'zzr_training/wide128_fullrange/final_student.pt'),shared384_sha256=core.file_hash(out/'shared384.pt') if shared else None,bank_sha256=core.file_hash(ns['bankpath']) if ns['bank'] is not None else None,source_sha256={f.name:core.file_hash(f) for f in R.glob('*') if f.suffix in ('.py','.cu','.cuh')},precision='FP32 frontend for every row; common P12 kernel/FP12 transmittance renderer for every row',provenance_class='projected',measurement_carrier='real-input software arithmetic/event counts, virtual cycles modeled separately, not physical power',cycles_per_frame=None,area_neutral='unverified',counts=rows,elapsed_seconds=time.time()-start_time)
if quality_xyz:np.savez_compressed(out/f'{tag}_quality_xyz.npz',**quality_xyz)
dest.write_text(json.dumps(meta,indent=2,allow_nan=False));print('COMPLETE',str(dest),flush=True)

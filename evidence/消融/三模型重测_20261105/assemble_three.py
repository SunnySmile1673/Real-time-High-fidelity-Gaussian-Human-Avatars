"""Validate both runs, then equal-weight the three subject-specific results."""
from pathlib import Path
import sys,json,hashlib,csv,statistics,copy,zipfile,itertools
import numpy as np
R=Path(__file__).resolve().parent;sys.path.insert(0,str(R/'runtime'))
from virtual_cycles import MODEL,event_cycles,frame_cycles
SUBJECTS=['black','white','zzr'];CASES=['Original','Compact_Gate','Temporal_only','Full_K4','Compact_Gate_shared','Full_K4_dense']
CONFIGS=[('Baseline','Original','base'),('C1','Compact_Gate','base'),('C2','Temporal_only','base'),('C1+C2','Full_K4','base'),('C1+C2+C3','Full_K4','combined')]
mean=statistics.mean
def writecsv(path,rows):
    with path.open('w',newline='',encoding='utf-8-sig') as f:
        w=csv.DictWriter(f,fieldnames=list(rows[0]));w.writeheader();w.writerows(rows)
modelbytes=json.dumps(MODEL,sort_keys=True,indent=2).encode();modelsha=hashlib.sha256(modelbytes).hexdigest()
(R/f'cycle_model_{modelsha[:8]}.json').write_bytes(modelbytes)
loaded={};repeat_checks=[];provenance=[];controls=[];mainframes=[];subsummary=[];diags=[];sensitivity=[]
for subject in SUBJECTS:
    data={}
    for case in CASES:
        files=[R/'results'/subject/f'{case}_r{rep}.json' for rep in [1,2]]
        pair=[json.loads(p.read_text()) for p in files]
        for d in pair:assert d['frames']==1001 and d['gaussians']==20000 and d['iteration']==120000
        assert pair[0]['counts']==pair[1]['counts'],(subject,case,'nonidentical repeated event counts')
        for k in ['checkpoint_sha256','pose_trace_sha256','student_sha256','bank_sha256','shared384_sha256','source_sha256']:
            assert pair[0][k]==pair[1][k],(subject,case,k)
        for p,d in zip(files,pair):
            provenance.append(dict(file=str(p.relative_to(R)),sha256=hashlib.sha256(p.read_bytes()).hexdigest(),subject=subject,case=case,repeat=d['repeat'],frames=1001,checkpoint_sha256=d['checkpoint_sha256'],student_sha256=d['student_sha256'],bank_sha256=d['bank_sha256'],pose_trace_sha256=d['pose_trace_sha256'],code_sha=d['source_sha256']['measure_three.py'],source_files=d['source_sha256'],provenance_class='projected',area_neutral='unverified'))
        repeat_checks.append(dict(subject=subject,case=case,count_rows=1001,events_exact_match=True,cycle_mean_relative_difference=0))
        data[case]=pair[0]
    # Across configuration rows all non-intervention inputs are identical.
    base=data['Original']
    for case,d in data.items():
        for k in ['checkpoint_sha256','pose_trace_sha256','camera','intrinsics','resolution','precision','student_sha256']:
            assert d[k]==base[k],(subject,case,k)
    loaded[subject]=data
    subject_rows={}
    for label,case,variant in CONFIGS:
        d=data[case];rows=[]
        for row in d['counts']:
            r=row['render']['variants'][variant]
            assert r['vector_test_rounds']*64>=r['candidate_tests']
            c=frame_cycles(row,variant)
            assert c['cycles']==sum(c['stages'].values())+sum(c['stalls'].values())
            assert abs(c['throughput_modeled_stages_fps']*c['cycles']/MODEL['f_clk_hz']-1)<1e-12
            w=row['frontend_ops']+r['raster_scalar_ops']+4500026+5709600+r['gate_integer_mul']
            q=dict(subject=subject,configuration=label,frame=row['frame'],frontend_ops=row['frontend_ops'],raster_ops=r['raster_scalar_ops'],gate_budget_ops=r['gate_integer_mul'],projection_ops=4500026,color_RGB8_ops=5709600,work_total=w,full_calls=row['full_calls'],bone_calls=row['bone_calls'],adapters=row['executed_adapters'],network_weight_bytes=row['network_weight_bytes'],candidate_tests=r['candidate_tests'],vector_test_rounds=r['vector_test_rounds'],contributions=r['contributions'],subtile_skips=r['subtile_skipped_pixel_tests'],modeled_cycles=c['cycles'],modeled_stage_cycles=json.dumps(c['stages'],sort_keys=True),modeled_stall_cycles=json.dumps(c['stalls'],sort_keys=True),model_sha256=modelsha,provenance_class='projected')
            rows.append(q)
        subject_rows[label]=rows
    Wfinal=mean(r['work_total'] for r in subject_rows['C1+C2+C3'])
    baselineC=mean(r['modeled_cycles'] for r in subject_rows['Baseline'][20:])
    for label,_,_ in CONFIGS:
        rows=subject_rows[label]
        for r in rows:r['relative_power']=.2+.8*r['work_total']/Wfinal
        cycles=[r['modeled_cycles'] for r in rows[20:]]
        subsummary.append(dict(subject=subject,configuration=label,work_M=mean(r['work_total'] for r in rows)/1e6,frontend_M=mean(r['frontend_ops'] for r in rows)/1e6,raster_M=mean(r['raster_ops'] for r in rows)/1e6,gate_M=mean(r['gate_budget_ops'] for r in rows)/1e6,work_ratio=mean(r['work_total'] for r in rows)/Wfinal,relative_power=mean(r['relative_power'] for r in rows),modeled_cycles_mean=mean(cycles),modeled_cycles_p50=float(np.quantile(cycles,.5)),modeled_cycles_p95=float(np.quantile(cycles,.95)),predicted_ratio_vs_baseline=baselineC/mean(cycles),modeled_stages_fps=MODEL['f_clk_hz']/mean(cycles),frames_power=1001,frames_cycles=981,area_neutral='unverified',provenance_class='projected'))
        mainframes.extend(rows)
    # Paired gate experiment includes full-compute mask multiplication in ref.
    gate=data['Compact_Gate']['counts'][20:]
    refs=[event_cycles(r['E1']['ref_cycle_events'])['total'] for r in gate];ours=[event_cycles(r['E1']['ours_cycle_events'])['total'] for r in gate]
    assert all(r['E1']['ref_zero_mask_included'] for r in gate)
    diags.append(dict(subject=subject,experiment='C1_gate',ref_cycles=mean(refs),ours_cycles=mean(ours),ratio=mean(refs)/mean(ours),active_ratio=mean(r['E1']['active']/300 for r in gate),weight_bytes_ref=mean(r['E1']['ref_adapter_weight_bytes'] for r in gate),weight_bytes_ours=mean(r['E1']['ours_adapter_weight_bytes'] for r in gate),scope='network operator stream only; same weights and masks; zeroing included'))
    static=dict(f_clk_hz=MODEL['f_clk_hz'],mac_lanes=64,bitwidth=32,memory_bytes_per_cycle=16,buffer_bytes=8192,checkpoint_sha256=base['checkpoint_sha256'],pose_trace=base['pose_trace_sha256'],camera=base['camera'],resolution=[1280,720],student_sha256=base['student_sha256'],warmup=20,measured=981,model_sha256=modelsha)
    experiments=[('C1_gate','Compact_Gate','Compact_Gate','base','base','dense_mask',True,False),('C2_time','Compact_Gate_shared','Full_K4','base','base','update_mode','full_each_frame','K4'),('C2_space','Compact_Gate','Compact_Gate_shared','base','base','skinning','Dense55','shared384'),('C3_gate','Full_K4','Full_K4','base','gate_only','subtile_gate',False,True),('C3_stop','Full_K4','Full_K4','base','stop_only','transmittance_stop',.0001,.001)]
    for exp,rc,oc,rv,ov,knob,rval,oval in experiments:
        common=dict(static)
        common.update(network='a128',deployed_threshold=data['Compact_Gate']['threshold'],precision=base['precision'],skinning=data[rc]['skinning'],update_mode='K4' if data[rc]['K']==4 else 'full_each_frame',subtile_gate=False,transmittance_stop=.0001,cache_precision='FP32',residual_bits=8,maximum_available_lookahead=3)
        common['frozen_bank_sha256']=data['Full_K4']['bank_sha256']
        common['frozen_shared384_sha256']=data['Full_K4']['shared384_sha256']
        refctrl={**common,knob:rval};oursctrl={**common,knob:oval}
        differences=[k for k in refctrl if refctrl[k]!=oursctrl[k]];assert differences==[knob]
        controls.append(dict(subject=subject,experiment=exp,control_ref=refctrl,control_ours=oursctrl,differences=differences,interpretation='bank/prototype hashes identify common available assets; update_mode decides whether bank is used, skinning decides whether prototypes are used; no hidden numerical precision change'))
        if exp=='C1_gate':continue
        a=[frame_cycles(r,rv)['cycles'] for r in data[rc]['counts'][20:]];b=[frame_cycles(r,ov)['cycles'] for r in data[oc]['counts'][20:]]
        diags.append(dict(subject=subject,experiment=exp,ref_cycles=mean(a),ours_cycles=mean(b),ratio=mean(a)/mean(b),active_ratio=None,weight_bytes_ref=mean(r['network_weight_bytes'] for r in data[rc]['counts'][20:]),weight_bytes_ours=mean(r['network_weight_bytes'] for r in data[oc]['counts'][20:]),scope='modeled stages; sort/prefix/list creation excluded'))
    for case in ['Compact_Gate_shared','Full_K4']:
        rows=data[case]['counts'][20:];hit=[r for r in rows if not r['full_calls']];miss=[r for r in rows if r['full_calls']]
        if case=='Full_K4':
            weights=[r['network_weight_bytes'] for r in rows]
            runs=[(key,len(list(g))) for key,g in itertools.groupby(bool(r['full_calls']) for r in rows)]
            diags.append(dict(subject=subject,experiment='C2_weight_trace',hit_rate=len(hit)/len(rows),hit_frame_cycles=mean(frame_cycles(r,'base')['cycles'] for r in hit),miss_frame_cycles=mean(frame_cycles(r,'base')['cycles'] for r in miss),weight_bytes_mean=mean(weights),weight_bytes_p95=float(np.quantile(weights,.95)),weight_bytes_peak=max(weights),mean_hit_run=mean(n for key,n in runs if not key),peak_miss_burst=max(n for key,n in runs if key),scope='hit means no complete network call at actual execution time, not old cache_safe part cache'))
    # Twelve fixed samples: shared skinning geometry vs same network, K1, dense LBS.
    dense=np.load(R/'results'/subject/'Compact_Gate_quality_xyz.npz');shared=np.load(R/'results'/subject/'Compact_Gate_shared_quality_xyz.npz')
    assert dense.files==shared.files
    dist=np.concatenate([np.linalg.norm(dense[k]-shared[k],axis=1) for k in dense.files])
    diags.append(dict(subject=subject,experiment='C2_space_geometry',mean=float(dist.mean()),rmse=float(np.sqrt(np.mean(dist**2))),p95=float(np.quantile(dist,.95)),max=float(dist.max()),sample_frames=len(dense.files),scope='world XYZ Euclidean difference, model coordinate unit; not independent GT quality'))
    for variant in ['gate_only','stop_only','combined']:
        quality=[r['render']['variants'][variant]['quality_vs_same_state_base'] for r in data['Full_K4']['counts'] if 'quality_vs_same_state_base' in r['render']['variants'][variant]]
        mse=mean(q['rgb_mse'] for q in quality)
        diags.append(dict(subject=subject,experiment='C3_quality_'+variant,psnr=-10*np.log10(max(mse,1e-30)),mse=mse,max_abs=max(q['rgb_max_abs'] for q in quality),changed_pixels=mean(q['changed_pixels'] for q in quality),sample_frames=len(quality),scope='paired software approximate RGB, same geometry/kernel/precision; not GT or RTL RGB verification'))
    for bw in [8,16,32]:
        for special in [8,16,32]:
            m={**MODEL,'memory_bytes_per_cycle':bw,'special_pipeline_cycles':special}
            cb=mean(frame_cycles(r,'base',m)['cycles'] for r in data['Original']['counts'][20:])
            for label,case,variant in CONFIGS:
                c=mean(frame_cycles(r,variant,m)['cycles'] for r in data[case]['counts'][20:])
                sensitivity.append(dict(subject=subject,configuration=label,memory_bytes_per_cycle=bw,special_pipeline_cycles=special,ratio_vs_baseline=cb/c))
summary=[]
for label,_,_ in CONFIGS:
    rows=[r for r in subsummary if r['configuration']==label]
    assert len(rows)==3
    fields=['work_M','frontend_M','raster_M','gate_M','work_ratio','relative_power','modeled_cycles_mean','modeled_cycles_p50','modeled_cycles_p95','predicted_ratio_vs_baseline','modeled_stages_fps']
    summary.append(dict(configuration=label,**{k:mean(r[k] for r in rows) for k in fields},subjects=3,frames_per_subject=1001,provenance_class='projected',area_neutral='unverified'))
assert abs(summary[-1]['relative_power']-1)<1e-12
diagnostic_average=[]
for exp in sorted({r['experiment'] for r in diags}):
    rows=[r for r in diags if r['experiment']==exp];assert len(rows)==3
    numeric=[k for k,v in rows[0].items() if isinstance(v,(int,float))]
    diagnostic_average.append(dict(experiment=exp,**{k:mean(r[k] for r in rows) for k in numeric},scope=rows[0]['scope']))
    if exp.startswith('C3_quality_'):
        avg_mse=mean(r['mse'] for r in rows)
        diagnostic_average[-1]['psnr']=-10*np.log10(max(avg_mse,1e-30))
        diagnostic_average[-1]['scope']+='; PSNR derived from three-subject mean MSE, not finite clipping of infinite per-subject PSNR'
out=R/'outputs/01a1a96e-c838-7ec0-8b29-fa4bc93358da';out.mkdir(parents=True,exist_ok=True)
writecsv(out/'三模型平均结果.csv',summary)
writecsv(R/'per_model_summary.csv',subsummary);writecsv(R/'per_frame_model.csv',mainframes)
(R/'provenance.json').write_text(json.dumps(provenance,indent=2))
(R/'controls.json').write_text(json.dumps(controls,indent=2))
(R/'sensitivity.json').write_text(json.dumps(sensitivity,indent=2))
(R/'diagnostics_per_model.json').write_text(json.dumps(diags,indent=2))
result=dict(summary=summary,diagnostic_average=diagnostic_average,per_model=subsummary,repeat_checks=repeat_checks,controls_verified=len(controls),raw_frame_records_checked=36036,main_frame_records=len(mainframes),model=MODEL,model_sha256=modelsha,model_file=f'cycle_model_{modelsha[:8]}.json',provenance_class='projected',limitations=['virtual model only; not RTL cycle validated','sort/prefix/list construction excluded: no end-to-end ASIC FPS claim','FP32 architecture frontend, common P12 kernel and approximate RGB; not full RTL','area and SRAM/DRAM energy uncalibrated','pure resource-reuse gain not isolated or assigned a fabricated power benefit'],quality_scope='12 fixed frames per subject, paired software comparisons, not GT; shared geometry has 20000 points each sample',aggregation='arithmetic mean of three subject-specific metrics and ratios; power uses1001frames, cycles excludes20warmup outputs and uses981frames; never substitute ratio of pooled means')
(R/'summary.json').write_text(json.dumps(result,indent=2,allow_nan=False))
print(json.dumps(summary,indent=2),flush=True)

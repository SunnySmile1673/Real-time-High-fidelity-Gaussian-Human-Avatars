#!/usr/bin/env python3
"""Additive white-jacket-man vectorized small-MLP dataflow experiment."""
from __future__ import annotations

import argparse, copy, csv, hashlib, importlib.util, json, math, os, platform, shutil, sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Dict, List, Sequence, Tuple

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

PARTS = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]
A, FI, H, O, LANES, NEURONS = 300, 128, 32, 30, 16, 4
Q8, Q12, Q32 = 127, 2047, 2**31 - 1


def mkdir(p: Path) -> Path:
    p.mkdir(parents=True, exist_ok=True); return p


def sha(p: Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""): h.update(b)
    return h.hexdigest()


def jdump(p: Path, x) -> None:
    mkdir(p.parent); p.write_text(json.dumps(x, ensure_ascii=False, indent=2, allow_nan=True)+"\n", encoding="utf-8")


def csvdump(p: Path, rows: Sequence[Dict]) -> None:
    rows = list(rows); mkdir(p.parent)
    if not rows: p.write_text("", encoding="utf-8"); return
    fields=[]
    for r in rows:
        for k in r:
            if k not in fields: fields.append(k)
    with p.open("w", encoding="utf-8-sig", newline="") as f:
        w=csv.DictWriter(f, fieldnames=fields); w.writeheader(); w.writerows(rows)


def source_module(path: Path):
    s=importlib.util.spec_from_file_location("white_jacket_small_mlp_source", str(path))
    m=importlib.util.module_from_spec(s); sys.modules[s.name]=m; s.loader.exec_module(m); return m


def switches(x) -> int: return sum(int(a != b) for a,b in zip(x[:-1], x[1:]))


def errors(a: torch.Tensor, b: torch.Tensor) -> Dict:
    d=(a.detach().double().cpu()-b.detach().double().cpu()).reshape(-1)
    return {"mae":float(d.abs().mean()), "rmse":float(torch.sqrt((d*d).mean())), "max_abs_error":float(d.abs().max())}


def pack(w1, w2, order):
    r1=w1[order].contiguous().reshape(A,8,4,8,16).permute(0,1,3,2,4).contiguous()
    r2=F.pad(w2[order].contiguous(), (0,0,0,2)).reshape(A,8,4,2,16).permute(0,1,3,2,4).contiguous()
    return r1,r2


def unpack(r1,r2):
    w1=r1.permute(0,1,3,2,4).contiguous().reshape(A,H,FI)
    w2=r2.permute(0,1,3,2,4).contiguous().reshape(A,32,H)[:,:O]
    return w1,w2


class RomModel(nn.Module):
    def __init__(self, base, part_id):
        super().__init__(); order=torch.argsort(part_id, stable=True); inv=torch.empty_like(order); inv[order]=torch.arange(A)
        self.trunks=copy.deepcopy(base.trunks); self.part_heads=copy.deepcopy(base.part_heads)
        r1,r2=pack(base.adapter_w1.detach(),base.adapter_w2.detach(),order)
        self.register_buffer("r1",r1); self.register_buffer("r2",r2); self.register_buffer("b1",base.adapter_b1.detach()[order].clone()); self.register_buffer("b2",base.adapter_b2.detach()[order].clone())
        self.register_buffer("order",order); self.register_buffer("inv",inv); self.register_buffer("pid",part_id[order].clone())
    def forward(self, pose, unused_part_id):
        sq=pose.ndim==1
        if sq: pose=pose[None]
        pf=torch.stack([t(pose) for t in self.trunks],1); sel=pf[:,self.pid]; w1,w2=unpack(self.r1,self.r2)
        h=F.relu(torch.einsum("ahf,baf->bah",w1,sel)+self.b1[None]); d=torch.einsum("aoh,bah->bao",w2,h)+self.b2[None]
        ph=torch.stack([head(pf[:,p]) for p,head in enumerate(self.part_heads)],1)
        y=(ph[:,self.pid]+d)[:,self.inv]
        return y[0] if sq else y


def qsym(x,qmax):
    ma=x.detach().double().abs().max(); s=ma/float(qmax) if float(ma) else torch.tensor(1.,device=x.device,dtype=torch.float64)
    return torch.round(x.double()/s).clamp(-qmax,qmax),s


def qlinear(x,w,b,relu=False):
    qx,sx=qsym(x,Q12); qw,sw=qsym(w,Q8); sb=sx*sw; qb=torch.round(b.double()/sb).clamp(-Q32,Q32)
    acc=torch.einsum("...i,oi->...o",qx,qw)+qb; ma=float(acc.abs().max()); y=acc.clamp(-Q32,Q32)*sb
    if relu: y=torch.relu(y)
    qy,sy=qsym(y,Q12); return qy*sy,ma


def fixed_features(sd,poses):
    out=[]; ma=0.
    for p in range(6):
        x,m=qlinear(poses,sd[f"trunks.{p}.0.weight"],sd[f"trunks.{p}.0.bias"],True); ma=max(ma,m)
        x,m=qlinear(x,sd[f"trunks.{p}.2.weight"],sd[f"trunks.{p}.2.bias"]); ma=max(ma,m); out.append(x)
    return torch.stack(out,1),ma


def fixed_model(sd,pf,pid,order,vectorized):
    if vectorized:
        ids=pid[order]; r1,r2=pack(sd["adapter_w1"],sd["adapter_w2"],order); w1,w2=unpack(r1,r2); b1=sd["adapter_b1"][order]; b2=sd["adapter_b2"][order]
    else: ids=pid; w1,w2=sd["adapter_w1"],sd["adapter_w2"]; b1,b2=sd["adapter_b1"],sd["adapter_b2"]
    qx,sx=qsym(pf[:,ids],Q12); qw,sw=qsym(w1,Q8); qb=torch.round(b1.double()/(sx*sw)).clamp(-Q32,Q32)
    a1=torch.einsum("bai,ahi->bah",qx,qw)+qb[None]; ma=float(a1.abs().max()); h=torch.relu(a1.clamp(-Q32,Q32)*(sx*sw)); qh,sh=qsym(h,Q12)
    qw2,sw2=qsym(w2,Q8); qb2=torch.round(b2.double()/(sh*sw2)).clamp(-Q32,Q32); a2=torch.einsum("bah,aoh->bao",qh,qw2)+qb2[None]; ma=max(ma,float(a2.abs().max())); d=a2.clamp(-Q32,Q32)*(sh*sw2)
    heads=[]
    for p in range(6): y,m=qlinear(pf[:,p],sd[f"part_heads.{p}.weight"],sd[f"part_heads.{p}.bias"]); heads.append(y); ma=max(ma,m)
    y=torch.stack(heads,1)[:,ids]+d; qy,sy=qsym(y,Q12); y=qy*sy
    if vectorized:
        inv=torch.empty_like(order); inv[order]=torch.arange(A,device=order.device); y=y[:,inv]
    return y,ma


def compile_tables(res,pid,order):
    orig_sw=switches(pid.tolist()); new_sw=switches(pid[order].tolist())
    reorder=[]
    for ri,oa in enumerate(order.tolist()):
        p=int(pid[oa]); reorder.append({"reordered_index":ri,"original_anchor_id":oa,"part_id":p,"part_name":PARTS[p]})
    csvdump(res/"anchor_reorder_table.csv",reorder)
    counts={PARTS[p]:int((pid==p).sum()) for p in range(6)}
    ars={"part_counts":counts,"original_part_id_switches":orig_sw,"reordered_part_id_switches":new_sw,"switch_reduction_ratio":((orig_sw-new_sw)/orig_sw),"tail_padding_to_4_anchors":{k:(-v)%4 for k,v in counts.items()},"writeback_table_packed_bytes":338,"writeback_table_uint16_bytes":600}
    jdump(res/"anchor_reorder_summary.json",ars)
    ops=[]; sample=[]; op=0
    for ri,oa in enumerate(order.tolist()):
        p=int(pid[oa])
        for layer,nbs,ibs,src,dst in [("W1",8,8,"part_feature","hidden_buffer"),("W2",8,2,"hidden_buffer","coeff_buffer")]:
            for nb in range(nbs):
                for ib in range(ibs):
                    r={"op_id":op,"part_id":p,"original_anchor_id":oa,"reordered_anchor_index":ri,"layer":layer,"neuron_block":nb,"input_block":ib,"rom_addr":op,"input_source":src,"output_target":dst,"writeback_anchor_id":oa}; ops.append(r)
                    if len(sample)<160: sample.append(r.copy())
                    op+=1
    csvdump(res/"micro_op_table.csv",ops); csvdump(res/"optimized_access_trace_sample.csv",sample); csvdump(res/"rom_access_trace_sample.csv",sample)
    ms={"w1_micro_ops":19200,"w2_micro_ops":4800,"total_micro_ops":24000,"expanded_table_16B_bytes":384000,"expanded_table_32B_bytes":768000,"expanded_table_16B_KiB":375.,"expanded_table_32B_KiB":750.,"adapter_real_int8_weight_bytes":1516800,"expanded_16B_to_adapter_weight_ratio":384000/1516800,"expanded_32B_to_adapter_weight_ratio":768000/1516800,"compressed_descriptor_bytes":5544,"compressed_descriptor_definition":"300x16B anchor + 6x24B part + 300xuint16 writeback","compression_options":["loop descriptor","per-anchor descriptor","part-level descriptor"]}
    jdump(res/"micro_op_summary.json",ms)
    trace=[]; step=0
    for a in range(A):
        for nb in range(8):
            for ib in range(8):
                starts=[a*H*FI+(nb*4+n)*FI+ib*16 for n in range(4)]; trace.append({"step":step,"anchor_id":a,"part_id":int(pid[a]),"layer":"W1","neuron_block":nb,"input_block":ib,"raw_row_starts":";".join(map(str,starts)),"contiguous_runs":4,"words_per_run":16}); step+=1
                if len(trace)>=160: break
            if len(trace)>=160: break
        if len(trace)>=160: break
    csvdump(res/"baseline_access_trace_sample.csv",trace)
    return ars,ms


def analytic_tables(res,ars,ms):
    layout=[{"layer":"W1","blocks":19200,"slot_weights":1228800,"real_weights":1228800,"padding_weights":0,"slot_utilization":1.0},{"layer":"W2","blocks":4800,"slot_weights":307200,"real_weights":288000,"padding_weights":19200,"slot_utilization":.9375},{"layer":"TOTAL","blocks":24000,"slot_weights":1536000,"real_weights":1516800,"padding_weights":19200,"slot_utilization":.9875}]
    cycles=[{"layer":"W1","cycles_per_anchor":64,"total_cycles":19200,"effective_macs":1228800,"padding_macs":0,"array_slot_utilization":1.0},{"layer":"W2","cycles_per_anchor":16,"total_cycles":4800,"effective_macs":288000,"padding_macs":19200,"array_slot_utilization":.9375},{"layer":"TOTAL","cycles_per_anchor":80,"total_cycles":24000,"effective_macs":1516800,"padding_macs":19200,"array_slot_utilization":.9875}]
    csvdump(res/"rom_layout_summary.csv",layout); csvdump(res/"cycle_model_summary.csv",cycles); jdump(res/"cycle_model_summary.json",{"array":"16 lane x 4 neuron","frequency_or_fps_claimed":False,"rows":cycles})
    rawcont=(1516800-94800)/(1516800-1); cfgs=[("baseline",0,0,0),("ablation_rom_layout",1,0,0),("ablation_anchor_reorder",0,1,0),("ablation_micro_op",0,0,1),("full",1,1,1)]
    abl=[]; mem=[]
    for name,rom,reord,micro in cfgs:
        sw=5 if reord else ars["original_part_id_switches"]; cont=1.0 if rom else rawcont; burst=64 if rom else 16; loads=6 if reord else 300
        abl.append({"configuration":name,"rom_layout":bool(rom),"anchor_reorder":bool(reord),"micro_op_table":bool(micro),"part_feature_switches":sw,"physical_weight_continuity_ratio":cont,"mean_weight_burst_words":burst,"micro_op_expanded_bytes":ms["expanded_table_16B_bytes"] if micro else 0,"micro_op_compressed_bytes":ms["compressed_descriptor_bytes"] if micro else 0,"adapter_cycles":24000,"array_slot_utilization":.9875})
        mem.append({"configuration":name,"real_weight_reads_bytes":1516800,"physical_rom_slot_reads_bytes":1536000 if rom else 1516800,"weight_continuity_ratio":cont,"mean_weight_burst_words":burst,"part_feature_external_loads_128xINT12":loads,"part_id_switches":sw,"part_feature_buffer_serves":300,"hidden_writes_INT12":9600,"hidden_reads_INT12":9600,"coefficient_writes_INT12":9000,"writeback_uint16_bytes":600 if reord else 0,"micro_op_expanded_bytes":ms["expanded_table_16B_bytes"] if micro else 0,"micro_op_compressed_bytes":ms["compressed_descriptor_bytes"] if micro else 0})
    csvdump(res/"ablation_summary.csv",abl); jdump(res/"ablation_summary.json",abl); csvdump(res/"memory_model_summary.csv",mem); jdump(res/"memory_model_summary.json",mem)
    cmp=[{"metric":"part_id_switches","baseline":ars["original_part_id_switches"],"optimized":5,"unit":"switches/frame"},{"metric":"weight_continuity_ratio","baseline":rawcont,"optimized":1.,"unit":"ratio"},{"metric":"mean_weight_burst","baseline":16,"optimized":64,"unit":"INT8 words/transaction"},{"metric":"runtime_address_fields","baseline":5,"optimized":2,"unit":"estimated fields"},{"metric":"part_feature_external_loads","baseline":300,"optimized":6,"unit":"vectors/frame"},{"metric":"adapter_cycles","baseline":24000,"optimized":24000,"unit":"theoretical cycles"}]
    csvdump(res/"baseline_vs_optimized_summary.csv",cmp)


@torch.no_grad()
def fpcheck(base,opt,poses,pid,batch=50):
    aa=[];bb=[]
    for s in range(0,len(poses),batch): aa.append(base(poses[s:s+batch],pid)); bb.append(opt(poses[s:s+batch],pid))
    a=torch.cat(aa).cpu(); b=torch.cat(bb).cpu(); m=errors(a,b); m.update({"output_shape":list(a.shape),"frame_count":len(a),"mae_threshold":1e-6,"max_abs_error_threshold":1e-5}); m["passed"]=m["mae"]<1e-6 and m["max_abs_error"]<1e-5
    return m,a


def image_diff(a,b):
    from PIL import Image
    x=np.asarray(Image.open(a).convert("RGB"),dtype=np.int16); y=np.asarray(Image.open(b).convert("RGB"),dtype=np.int16); d=np.abs(x-y)
    return {"mae_uint8":float(d.mean()),"max_abs_uint8":int(d.max()),"identical":bool(np.array_equal(x,y))}


def renders(src,args,base,opt,pid,rroot,fig,res,device):
    src.install_dependency_stubs(Path(args.repo_dir),Path(args.experiment_dir))
    OmegaConf,get_dataset_type,data_to_cam,load_model,_,init_smpl_pose=src.load_project_objects(Path(args.repo_dir)); src.patch_gaussian_model(Path(args.repo_dir)); init_smpl_pose()
    cfg=OmegaConf.load(str(Path(args.source_model_dir)/"config.yaml")); cfg.data_dir=args.data_dir; cfg.test.begin_ith_frame=0; cfg.test.num_frame=4; cfg.test.frame_interval=20; cfg.test.cam_ids=[0]
    bg=torch.as_tensor(np.array(cfg.background)).float().to(device); rows=[]
    for name,model in [("baseline",base),("optimized",opt)]:
        g=load_model(args.source_model_dir); g.is_test=False; src.attach_weights_grid_info(g,Path(args.weights_grid_dir),device)
        row=src.render_method(name,g,cfg,get_dataset_type,data_to_cam,rroot/name,bg,model,pid,device); row.pop("frame_rows"); rows.append(row); del g; torch.cuda.empty_cache()
    dif=[]
    for fid in [0,20,40,60]:
        pa=rroot/"baseline"/"result"/f"{fid:08d}.png"; pb=rroot/"optimized"/"result"/f"{fid:08d}.png"; d={"frame_id":fid,**image_diff(pa,pb)}; dif.append(d); src.make_comparison_figure(rroot,fig/f"comparison_{fid:08d}.png",fid,["baseline","optimized"])
    csvdump(res/"render_metrics_summary.csv",rows); csvdump(res/"render_pixel_equivalence.csv",dif); out={"source_model_dir":args.source_model_dir,"source_gaussian_checkpoint":str(Path(args.source_model_dir)/"chkpnt120000.pth"),"render_rows":rows,"pixel_differences":dif,"passed":max(x["max_abs_uint8"] for x in dif)==0,"timing_valid_for_speed_claim":False,"timing_note":"baseline is first after CUDA extension load; do not compare timing"}; jdump(res/"render_equivalence_summary.json",out); return out


def report(path,s):
    fp=s["fp32"]; fx=s["fixed"]; ar=s["anchor"]; ms=s["micro"]; rr=s["render"]
    lines=["# 实验报告：white jacket man 姿态-部位感知向量化 MLP 数据流（严谨版）","","## 1. 实验对象与目标","",f"本轮明确使用 white jacket man Gaussian 源模型 `{s['source_gaussian_checkpoint']}`，以及其配套 `smallmlp_medium` checkpoint `{s['small_mlp_checkpoint']}`。本实验是硬件制作前的软件验证，不是 RTL/综合/功耗实测。","","## 2. 方法","","采用 `1+2+3`：16 lane×4 neuron 向量 ROM；anchor 按六个部位稳定重排；24,000 条静态 micro-op 驱动并按原 anchor id 写回。","","## 3. Baseline 与消融","",f"原 anchor 顺序有 {ar['original_part_id_switches']} 次 part 切换，重排后 5 次，减少 {ar['switch_reduction_ratio']*100:.2f}%。ROM layout 将事务从 16 个 INT8 word 规整为 64 个。消融证明 ROM、重排分别贡献连续性和 feature 复用，micro-op 只提供静态控制并产生表开销。","","## 4. 功能等价","",f"1000 帧输出 shape `{fp['output_shape']}`；FP32 MAE={fp['mae']:.3e}、max abs={fp['max_abs_error']:.3e}，{'通过' if fp['passed'] else '未通过'}。ROM pack/unpack 权重误差={s['rom_weight_max_abs_error']:.3e}。","","## 5. 定点一致性","",f"medium 规则：INT8 权重、INT12 激活/系数、INT32 偏置与累加器。100 帧原始 INT vs 向量化 INT 的 MAE={fx['int_baseline_vs_vectorized']['mae']:.3e}、max abs={fx['int_baseline_vs_vectorized']['max_abs_error']:.3e}，{'通过' if fx['passed'] else '未通过'}。FP32 vs INT MAE={fx['fp32_vs_original_int']['mae']:.6f}，这是量化误差而非数据流误差。","","## 6. 访存、周期和利用率","","full 每帧读取 1,536,000 个物理 INT8 ROM 槽位（真实权重 1,516,800，W2 padding 19,200）；part feature 外部加载模型由 300 次降为 6 次。W1/W2 合计 24,000 theoretical cycles；总阵列槽位利用率 98.75%。这些可由软件模型证明，但不是实际 SRAM/ROM 面积或功耗。","","## 7. 控制开销","",f"24,000 条展开 micro-op：16B/op={ms['expanded_table_16B_KiB']:.1f} KiB，32B/op={ms['expanded_table_32B_KiB']:.1f} KiB，约占真实 adapter INT8 权重的 {ms['expanded_16B_to_adapter_weight_ratio']*100:.2f}%/{ms['expanded_32B_to_adapter_weight_ratio']*100:.2f}%。loop/per-anchor/part-level 压缩描述符估算 {ms['compressed_descriptor_bytes']} B。","","## 8. white jacket man 渲染验证","",f"使用正确的 `white_jacket_man_full/chkpnt120000.pth` 渲染 4 帧。baseline small MLP 与 optimized 的 8-bit 结果逐像素{'完全一致' if rr['passed'] else '不一致'}；对比图见 `figures/`。首次渲染含 CUDA 扩展加载/预热，因此本轮计时不得用于速度结论。","","## 9. 代价、风险与论文口径","","关键收益：权重事务规整、part 切换降低、feature 可驻留。关键代价：W2 padding、writeback 表、micro-op 表与离线重新编译。可以写功能等价、访问规整和 98.75% 理论槽位利用率；不能写真实功耗/面积显著下降或端到端硬件 FPS 已提升。","","## 10. Provenance","","两个 checkpoint 的 SHA256、脚本、环境、运行命令与最终文件清单见 `results/provenance.json` 和 `results/output_manifest.json`。",""]
    path.write_text("\n".join(lines),encoding="utf-8")


def main():
    ap=argparse.ArgumentParser(); ap.add_argument("--experiment_dir",default="/root/autodl-tmp/mmlphuman/vectorized_mlp_dataflow_white_jacket_experiment"); ap.add_argument("--checkpoint",default="/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/results_generalization_v2/checkpoints/smallmlp_medium.pth"); ap.add_argument("--poses",default="/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/source_model_files/poses.json"); ap.add_argument("--source_script",default="/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/代码/small_mlp_generalization_v2_first2000_stride2.py"); ap.add_argument("--repo_dir",default="/root/autodl-tmp/mmlphuman"); ap.add_argument("--source_model_dir",default="/root/autodl-tmp/models/white_jacket_man_full"); ap.add_argument("--data_dir",default="/root/autodl-tmp/dataset/subject02/subject02"); ap.add_argument("--weights_grid_dir",default="/root/autodl-tmp/avatarrex_lbn1"); args=ap.parse_args()
    root=mkdir(Path(args.experiment_dir)); res=mkdir(root/"results"); fig=mkdir(root/"figures"); rroot=mkdir(root/"renders"); code=mkdir(root/"代码"); mkdir(root/"logs")
    script=Path(__file__).resolve(); dst=code/script.name
    if script!=dst.resolve(): shutil.copy2(script,dst)
    command=" ".join([sys.executable,str(script),*sys.argv[1:]]); (res/"run_commands.txt").write_text(command+"\n",encoding="utf-8")
    sg=Path(args.source_model_dir)/"chkpnt120000.pth"; sm=Path(args.checkpoint)
    prov={"experiment":"white jacket man pose-part-aware vectorized MLP dataflow","started_utc":datetime.now(timezone.utc).isoformat(),"small_mlp_checkpoint":str(sm),"small_mlp_checkpoint_sha256":sha(sm),"source_gaussian_checkpoint":str(sg),"source_gaussian_checkpoint_sha256":sha(sg),"source_model_config":str(Path(args.source_model_dir)/"config.yaml"),"script_path":str(script),"script_sha256":sha(script),"run_command":command,"python_executable":sys.executable,"python_version":sys.version,"platform":platform.platform(),"torch_version":torch.__version__,"cuda":torch.version.cuda,"gpu":torch.cuda.get_device_name(0),"original_sources_modified":False}; jdump(res/"provenance.json",prov)
    device=torch.device("cuda"); src=source_module(Path(args.source_script)); ck=torch.load(sm,map_location="cpu"); sd=ck["state_dict"]; pid=ck["anchor_part_id"].long(); order=torch.argsort(pid,stable=True)
    cfg=src.SmallMlpConfig(**ck["config"]); base=src.PartTrunkAnchorAdapter(cfg).to(device).eval(); base.load_state_dict(sd); opt=RomModel(base,pid).to(device).eval(); pidg=pid.to(device)
    u1,u2=unpack(opt.r1,opt.r2); rwerr=max(float((u1-base.adapter_w1.detach()[order]).abs().max()),float((u2-base.adapter_w2.detach()[order]).abs().max()))
    ars,ms=compile_tables(res,pid,order); analytic_tables(res,ars,ms)
    rec=json.loads(Path(args.poses).read_text(encoding="utf-8")); poses=torch.tensor([x["pose"][3:66] for x in rec[:1000]],dtype=torch.float32,device=device); fp,fpbase=fpcheck(base,opt,poses,pidg); jdump(res/"functional_equivalence_fp32.json",fp)
    sdg={k:v.to(device) for k,v in sd.items()}; pf,tma=fixed_features(sdg,poses[:100].double()); ib,ma1=fixed_model(sdg,pf,pidg,order.to(device),False); iv,ma2=fixed_model(sdg,pf,pidg,order.to(device),True)
    mii=errors(ib,iv); mfi=errors(fpbase[:100],ib.cpu()); mfv=errors(fpbase[:100],iv.cpu()); fixedrows=[{"comparison":"FP32_baseline_vs_original_INT",**mfi},{"comparison":"FP32_baseline_vs_vectorized_INT",**mfv},{"comparison":"original_INT_vs_vectorized_INT",**mii}]; csvdump(res/"fixed_point_equivalence_summary.csv",fixedrows)
    fixed={"scheme":{"weight":"INT8 symmetric per tensor/layer","activation":"INT12 dynamic symmetric","accumulator":"INT32 saturated","coefficient":"INT12"},"frame_count":100,"fp32_vs_original_int":mfi,"fp32_vs_vectorized_int":mfv,"int_baseline_vs_vectorized":mii,"max_abs_integer_accumulator":max(tma,ma1,ma2),"int32_overflow_observed":max(tma,ma1,ma2)>Q32,"passed":mii["max_abs_error"]==0.,"quantization_error_is_not_dataflow_error":True}; jdump(res/"fixed_point_equivalence_summary.json",fixed)
    rr=renders(src,args,base,opt,pidg,rroot,fig,res,device)
    summary={"model_identity":{"name":"white jacket man","source_model_dir":args.source_model_dir,"source_gaussian_checkpoint":str(sg),"source_gaussian_checkpoint_sha256":sha(sg),"small_mlp_checkpoint":str(sm),"small_mlp_checkpoint_sha256":sha(sm)},"source_gaussian_checkpoint":str(sg),"small_mlp_checkpoint":str(sm),"fp32":fp,"fixed":fixed,"anchor":ars,"micro":ms,"rom_weight_max_abs_error":rwerr,"render":rr,"overall_passed":bool(fp["passed"] and fixed["passed"] and rwerr==0 and rr["passed"])}; jdump(res/"experiment_summary.json",summary); report(root/"实验报告-white-jacket-man姿态部位感知向量化MLP数据流-严谨版.md",summary)
    prov.update({"finished_utc":datetime.now(timezone.utc).isoformat(),"overall_passed":summary["overall_passed"],"output_root":str(root)}); jdump(res/"provenance.json",prov); print(json.dumps(summary,ensure_ascii=False,indent=2,allow_nan=True))


if __name__=="__main__": main()

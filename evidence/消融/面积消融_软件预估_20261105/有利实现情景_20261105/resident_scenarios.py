"""Conditional implementation profiles, not a replacement for area-minimal streaming."""
from pathlib import Path
import sys,json,math,itertools,collections,hashlib
R=Path(__file__).resolve().parent;P=Path('/tmp/area_20261105_2030');C3=Path('/tmp/area_c3_reconfig_20261105_v2');U=Path('/tmp/area_five_unified_20261105');O=R/'results';O.mkdir(exist_ok=True)
sys.argv=['estimate_five.py','--previous',str(P),'--c3',str(C3),'--out',str(O)]
namespace={'__file__':str(U/'estimate_five.py'),'__name__':'scenario_helpers'}
exec(compile((U/'estimate_five.py').read_text().split('data={c:load(c)')[0],'scenario_helpers','exec'),namespace)
m=namespace['m'];asset=json.loads((R/'asset_residency_audit.json').read_text());old=json.loads((U/'formal/summary.json').read_text());cases=namespace['CASES']
co=m.primitive_costs();bank=32*1024
def roundup(n,unit=bank):return math.ceil(n/unit)*unit
def memory(case,unit=bank):
 compact='C1' in case;temporal='C2' in case
 layer=asset['student_largest_layer_bytes'] if compact else asset['teacher_largest_layer_bytes']
 skin=asset['shared384_fp32_weights_u16_indices_bytes'] if temporal else asset['dense_weight_bytes_fp32']
 return dict(common_work_bytes=448*1024,network_layer_pingpong_bytes=2*roundup(layer,unit),
  resident_skin_table_bytes=roundup(skin,unit),temporal_window_bytes=roundup(108*1024,unit) if temporal else 0)
def bill(case,cfg,unit=bank):
 # Replace the former generic512KiB scratch with the explicit scenario plan.
 mem=memory(case,unit);b=collections.Counter(namespace['bom'](case,cfg,storage_kib=0))
 b['SRAM_BIT']+=sum(mem.values())*8
 return dict(b),mem
frames={c:namespace['load'](c) for c in cases[:-1]};frames[cases[-1]]=frames['C1+C2']
profiles={};allrows=[];timing=[]
for name in ['fine_grain_resident','RTL_block_resident']:
 selected={}
 for c in cases:
  cfg=old['cases'][c]['config'] if name=='fine_grain_resident' else (1,1,1,1,16)
  b,mem=bill(c,cfg);selected[c]=dict(config=cfg,bom=b,memory=mem,area_GE=m.area(b,co))
  if name=='RTL_block_resident':
   samples=namespace['prepare'](frames[c]);fps=[]
   for seed in namespace['SEEDS']:
    sched=m.schedule(namespace['jobs'](frames[c],cfg,seed,samples,c==cases[-1],False),c==cases[-1]);fps.append(sched['capacity_fps'])
   assert min(fps)>=60,(c,fps)
   timing.append(dict(configuration=c,min_modeled_capacity_fps=min(fps),same_workload=True,shared_memory_bandwidth_B_per_cycle=256))
  print('PROFILE',name,c,selected[c]['area_GE'],flush=True)
 base=selected['Baseline']['area_GE']
 for c in cases:
  rel=100*selected[c]['area_GE']/base
  allrows.append(dict(profile=name,configuration=c,relative_area_pct=rel,saving_pct=100-rel,planned_resident_SRAM_KiB=sum(selected[c]['memory'].values())/1024,
   additional_coefficient_cache_KiB=99000/8/1024,interpretation='conditional resident-table/full-layer-buffer profile; not minimum-area independent sizing'))
 profiles[name]=selected
m.csvout(O/'条件情景_五组面积.csv',allrows);m.csvout(O/'固定规模_吞吐回放.csv',timing)
main='RTL_block_resident';selected=profiles[main];sensitivity=[]
for fa,ff,mux,sram,unit in itertools.product([9,12.5,15],[4,6,8],[2,3,4],[.25,.5,1,2,3],[8*1024,32*1024,64*1024]):
 coeff=m.primitive_costs(fa,ff,mux,sram);areas={c:m.area(bill(c,(1,1,1,1,16),unit)[0],coeff) for c in cases};base=areas['Baseline']
 sensitivity.append(dict(FA=fa,FF=ff,MUX=mux,SRAM_GE_per_bit=sram,bank_KiB=unit/1024,**{c:100*areas[c]/base for c in cases}))
m.csvout(O/'条件情景_敏感性.csv',sensitivity)
rows=[x for x in allrows if x['profile']==main]
for x in rows:
 x['scenario_relative_min_pct']=min(t[x['configuration']] for t in sensitivity)
 x['scenario_relative_max_pct']=max(t[x['configuration']] for t in sensitivity)
m.csvout(O/'有利情景总表_需注明驻留假设.csv',rows)
(O/'summary.json').write_text(json.dumps(dict(primary_profile=main,profiles=profiles,rows=rows,asset_audit=asset,
 assumptions=dict(status='exploratory favorable implementation scenario; not a confirmed residency policy or PDK result',
  comparison='same algorithms/FP32 stored weights/residency policy/physical block sizes/60FPS target for all five cases',
  physical_blocks='frozen64-slot M04 and24-kernel M05 blocks retained; M06 scalar lanes16',
  residency='entire static skinning table plus double-buffered largest one-anchor or one-part network layer resident',
  storage_precision='FP32 weights for teacher/student/dense/shared prototypes; uint16 indices and labels in shared384',
  SRAM_capacity='case-dependent allocation; central32KiB banks; additional region must support up to about6MiB',
  limitations='not jointly optimized for minimum area; streaming Dense55 could avoid this SRAM cost; residency benefits require an actual architectural motivation, not merely desired ratios',
  coefficient='uncalibrated NAND2-equivalent formulas; SRAm coefficient varied0.25..3 GE/bit to expose influence'),
 prior_result='prior streaming/fine-grain result retained; one favorable profile does not overturn that separate design result'),indent=2))
report=['# 有利实现情景：静态表片上常驻与固定物理块','',
 '**这是条件性实现情景，不是已确认的片上驻留方案，也不是重新测得的工艺面积。** 对所有组采用同一规则：FP32存储权重，固定人物蒙皮表片上常驻，网络采用最大单层双缓冲；M04保留64槽物理块、M05保留24物理核。比较500MHz、60FPS，原算法与数据不变。','',
 '| 配置 | 相对面积代理 | 面积减少 | 本情景规划SRAM |','|---|---:|---:|---:|']
for x in rows:report.append(f"| {x['configuration']} | {x['relative_area_pct']:.2f}% | {x['saving_pct']:.2f}% | {x['planned_resident_SRAM_KiB']:.0f} KiB |")
report+=['',
 f"输入资产实读：Dense55有20,000×55个FP32权重，共{asset['dense_weight_bytes_fp32']:,}字节。shared384的384×4个FP32权重、uint16骨骼索引及20,000个uint16标签共{asset['shared384_fp32_weights_u16_indices_bytes']:,}字节。原始教师最大单层（按一个anchor）含bias为{asset['teacher_largest_layer_bytes']:,}字节，a128最大单层为{asset['student_largest_layer_bytes']:,}字节。不是把完整364MB/25MB网络全部放片上。",
 '中心场景按32KiB等规格bank向上取整，两侧使用相同存储成本模型；common工作区448KiB、网络完整单层双缓冲、完整蒙皮表、K4额外108KiB流式窗口分别分配。原来的300×330位系数缓存、FIFO、控制和C3新增路由继续另计，没有因换场景而遗漏。所有组固定规模模型容量均超过60FPS，详见固定规模_吞吐回放.csv；该回放不代表SRAM宏端口/供数已经实现。','',
 '收益主要来源：C1减小网络单层缓冲；C2中的shared384减小常驻蒙皮表，K4仍增加窗口和控制。不能将C2的大部分面积变化归因于K4。C3只节省可重构算术资源，不减少静态表容量；之前18.43%的局部子系统收益仍不能直接乘进整机表。','',
 '为何这种方法更有利：上一版把静态蒙皮表和全部网络权重流式放在片外，固定512KiB公共存储，且让独立阵列也缩到8/16槽。此处用面积换取静态表驻留及完整单层传输，Baseline的Dense55表和教师单层缓冲更大，压缩/共享结构的容量优势才能转为片上面积差。','',
 '**适用条件**：如果你们实际设计确实选择静态表常驻和完整单层缓冲，并能承担Baseline约6MiB的片上容量，可以作为这类实现的面积代理对照。若最终采用片外流式Dense55和小权重tile，本表的存储收益不能沿用。驻留收益应由供数确定性、带宽/功耗目标或实际数据复用来说明，目前没有因这些需求而确认该方案。','',
 '不能把这一有利情景称为“所有实现中最小面积”。在单纯60FPS目标下，允许Baseline流式读表可能显著缩小它的SRAM。固定物理块也与上一版允许细粒度缩放的比较不同；本目录同时保留细粒度资源但使用相同驻留规则的结果，便于看到两项假设的影响。','',
 '条件情景_敏感性.csv同时公开SRAM0.25/0.5/1/2/3 GE/bit、三种bank粒度及算术/触发器/路由系数，避免只展示最有利点。跨情景结果不能当成统计置信区间。没有修改算法或RTL，没有运行DC。','',
 '建议并列展示：流式/面积定容方案、驻留/固定物理块条件方案、C3局部子系统对照。各自注明范围，不将不同口径的最优百分比拼成一张无条件主表。']
(O/'有利情景说明_条件性估算.md').write_text('\n'.join(report),encoding='utf-8')
print(json.dumps(rows,ensure_ascii=False,indent=2),flush=True)

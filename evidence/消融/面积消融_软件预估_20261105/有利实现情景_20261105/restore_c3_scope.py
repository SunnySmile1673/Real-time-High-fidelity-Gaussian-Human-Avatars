"""Retain original C3 resource model and make both denominators explicit."""
from pathlib import Path
import json,csv,math
R=Path(__file__).resolve().parent;B=R.parent;O=R/'results'
original=json.loads((B/'C3可重构重测_20261105_v2/formal/summary.json').read_text())
resident=json.loads((O/'summary.json').read_text());profile=resident['profiles']['RTL_block_resident']
coeff=original['coefficient_definition'];old_a=original['dedicated'];old_b=original['reconfigurable']
full_a=profile['C1+C2'];full_b=profile['C1+C2+C3']
def subtract(a,b):return {k:a.get(k,0)-b.get(k,0) for k in set(a)|set(b) if a.get(k,0)!=b.get(k,0)}
unchanged_a=subtract(full_a['bom'],old_a['bom']);unchanged_b=subtract(full_b['bom'],old_b['bom'])
assert unchanged_a==unchanged_b,'Resident profile differs outside original C3 scope'
core_saving=old_a['area_proxy_GE']-old_b['area_proxy_GE']
assert math.isclose(core_saving,full_a['area_GE']-full_b['area_GE'])
unaffected=full_a['area_GE']-old_a['area_proxy_GE'];coverage=old_a['area_proxy_GE']/full_a['area_GE']
local_gain=100*core_saving/old_a['area_proxy_GE'];total_gain=100*core_saving/full_a['area_GE']
rows=[]
for c,v in profile.items():
 rows.append(dict(configuration=c,total_area_relative_to_Baseline_pct=100*v['area_GE']/profile['Baseline']['area_GE'],
  total_area_saving_vs_Baseline_pct=100*(1-v['area_GE']/profile['Baseline']['area_GE']),
  C3_subsystem_area_relative_to_independent_pct=100 if c=='C1+C2' else original['relative_area_pct'] if c=='C1+C2+C3' else 'N/A',
  C3_subsystem_saving_pct=local_gain if c=='C1+C2+C3' else 'N/A',
  profile='conditional resident-table implementation; original64-slot/24-kernel C3 method retained'))
with (O/'总消融表_C3沿用原方法.csv').open('w',encoding='utf-8-sig',newline='') as f:
 w=csv.DictWriter(f,list(rows[0]));w.writeheader();w.writerows(rows)
detail=dict(C3_method='original fixed64-slot M04 and24-kernel M05 resource/Boolean area proxy',original_model_unchanged=True,
 original_scope_GE=old_a['area_proxy_GE'],reconfigurable_scope_GE=old_b['area_proxy_GE'],saved_GE=core_saving,
 C3_subsystem_saving_pct=local_gain,C3_subsystem_relative_area_pct=original['relative_area_pct'],
 unchanged_other_GE=unaffected,affected_scope_fraction=coverage,resident_C1C2_total_GE=full_a['area_GE'],resident_C1C2C3_total_GE=full_b['area_GE'],
 total_saving_vs_C1C2_pct=total_gain,total_area_relative_to_Baseline_pct=rows[-1]['total_area_relative_to_Baseline_pct'],
 identical_unaffected_resource_counts=unchanged_a,table=rows)
(O/'C3原方法复核.json').write_text(json.dumps(detail,indent=2))
text=f'''# C3 沿用原估算方法：分母说明

按用户要求，C3统一沿用最初可重构架构模型：M04固定64槽、M05固定24物理核，对比独立资源与可重构资源，保持任务、精度和渲染策略相同。**C3子系统面积收益继续为{local_gain:.4f}%，相对面积为{original['relative_area_pct']:.4f}%。**

核对发现，有利驻留情景实际上已经沿用了这套固定规模模型。把其M04/M05资源清单减去原模型资源清单后，独立和可重构两边剩余资源完全相同。因此不是把C3估计从18.43%改低到4.23%，两者使用了不同分母。

| 范围 | 独立资源代理GE | 可重构资源代理GE | 面积收益 |
|---|---:|---:|---:|
| 原C3 M04/M05子系统 | {old_a['area_proxy_GE']:,.0f} | {old_b['area_proxy_GE']:,.0f} | {local_gain:.4f}% |
| 驻留情景的C1+C2整体 | {full_a['area_GE']:,.0f} | {full_b['area_GE']:,.0f} | {total_gain:.4f}% |

两种范围节省的绝对代理面积都为{core_saving:,.0f} GE。子系统以外的{unaffected:,.0f} GE保持不变，原C3子系统仅占联合方案总面积的{coverage*100:.4f}%。所以整体面积收益是{local_gain:.4f}%×{coverage*100:.4f}%={total_gain:.4f}%。

总消融表的整体面积仍以Baseline=100%：C1+C2为{rows[-2]['total_area_relative_to_Baseline_pct']:.4f}%，C1+C2+C3为{rows[-1]['total_area_relative_to_Baseline_pct']:.4f}%。该总表继续依赖静态蒙皮表片上常驻、完整单层双缓冲等有利实现假设。C3列单独注明以独立M04/M05子系统=100%，便于直接呈现可重构架构的复用收益。

不能把整个C1+C2面积直接乘以81.5736%，因为这会同时削减原C3模型并未复用的静态表、权重缓冲和其他模块。若未来把这些存储也纳入实际可重构共享，需要补充存活期、端口和缓冲容量模型，当前数据没有给它们额外收益。

本次没有改算法、资源成本系数或原始工作量，也不需要重跑相同轨迹。只是核对原模型并把子系统与整体分母分开显示。原有产物保留。
'''
(O/'C3沿用原方法_口径说明.md').write_text(text,encoding='utf-8')
print(json.dumps({k:v for k,v in detail.items() if k not in ['table','identical_unaffected_resource_counts']},ensure_ascii=False,indent=2))

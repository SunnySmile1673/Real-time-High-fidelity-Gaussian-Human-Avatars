from pathlib import Path
import json, csv, hashlib, shutil, math
from statistics import mean

OUT = Path(__file__).resolve().parent
ROOT = OUT.parent
SOURCES = {
 '表头': ROOT/'sota表/sota表表头.xlsx',
 '周期活动汇总': ROOT/'消融/三模型重测_20261105/summary.json',
 '周期敏感性': ROOT/'消融/三模型重测_20261105/sensitivity.json',
 '周期方法': ROOT/'消融/三模型重测_20261105/outputs/01a1a96e-c838-7ec0-8b29-fa4bc93358da/三模型_测试方法说明.txt',
 '周期实现': ROOT/'消融/三模型重测_20261105/virtual_cycles.py',
 '原始来源索引': ROOT/'消融/三模型重测_20261105/provenance.json',
 '面积汇总': ROOT/'消融/面积消融_软件预估_20261105/五组统一面积估算_20261105/formal/summary.json',
 '面积分项': ROOT/'消融/面积消融_软件预估_20261105/五组统一面积估算_20261105/formal/逐项面积组成.csv',
 '面积方法': ROOT/'消融/面积消融_软件预估_20261105/五组统一面积估算_20261105/formal/五组统一面积估算说明.md',
 '质量汇总': ROOT/'消融/三模型完整链路PSNR_20261105/PSNR汇总.csv',
 '质量方法': ROOT/'消融/三模型完整链路PSNR_20261105/测试说明与结果.txt',
 'RTL状态': ROOT.parent/'RTL代码/SkeGS_RTL_final_v4/reports/final_release_status.json',
}
snap = OUT/'证据快照'
snap.mkdir(exist_ok=True)
manifest=[]
for name,p in SOURCES.items():
    dest=snap/(name+p.suffix)
    if not dest.exists(): shutil.copy2(p,dest)
    raw=dest.read_bytes()
    manifest.append({'id':name,'original_path':str(p),'snapshot':str(dest.relative_to(OUT)), 'sha256':hashlib.sha256(raw).hexdigest(), 'bytes':len(raw), 'current_source_matches_snapshot':p.read_bytes()==raw})
assert all(r['current_source_matches_snapshot'] for r in manifest), '输入已变更；请另建版本，不覆盖本次冻结证据'
def load(name): return json.loads((snap/(name+'.json')).read_text(encoding='utf-8-sig'))
s=load('周期活动汇总'); a=load('面积汇总')
rows=[]
for subject in ('black','white','zzr'):
    b=next(r for r in s['per_model'] if r['subject']==subject and r['configuration']=='Baseline')
    o=next(r for r in s['per_model'] if r['subject']==subject and r['configuration']=='C1+C2+C3')
    r=o['work_M']/b['work_M']
    # 固定项沿用原报告：以Ours总量归一化，不是以Baseline归一化。
    power_ratio=1/(0.2+0.8/r)
    assert math.isclose(1/power_ratio,b['relative_power'],rel_tol=1e-12)
    rows.append({'subject':subject,'baseline_activity_M':b['work_M'],'ours_activity_M':o['work_M'],'activity_reduction_pct':100*(1-r),'baseline_cycles':b['modeled_cycles_mean'],'ours_cycles':o['modeled_cycles_mean'],'stage_speedup':b['modeled_cycles_mean']/o['modeled_cycles_mean'],'power_proxy_ours_over_baseline':power_ratio,'power_proxy_reduction_pct':100*(1-power_ratio)})
sens=[]
for alpha in (0,.1,.2,.3,.5):
    ratios=[1/(alpha+(1-alpha)*r['baseline_activity_M']/r['ours_activity_M']) for r in rows]
    sens.append({'fixed_share_of_ours':alpha,'mean_ours_over_baseline':mean(ratios),'mean_reduction_pct':100*(1-mean(ratios))})
cycle_sens=load('周期敏感性')
groups={}
for r in cycle_sens:
    if r['configuration']=='C1+C2+C3': groups.setdefault((r['memory_bytes_per_cycle'],r['special_pipeline_cycles']),[]).append(r['ratio_vs_baseline'])
cycle_cases=[{'B_per_cycle':k[0],'special_cycles':k[1],'mean_speedup':mean(v)} for k,v in sorted(groups.items())]
area_b=a['cases']['Baseline']; area_o=a['cases']['C1+C2+C3']
with (snap/'面积分项.csv').open(encoding='utf-8-sig',newline='') as f: bom=list(csv.DictReader(f))
for name in a['cases']:
    items=[r for r in bom if r['configuration']==name]
    for r in items: assert math.isclose(float(r['count'])*float(r['unit_GE']),float(r['area_GE']),abs_tol=1e-6)
    assert math.isclose(sum(float(r['area_GE']) for r in items),a['cases'][name]['area_GE'],abs_tol=1e-6)
with (snap/'质量汇总.csv').open(encoding='utf-8-sig',newline='') as f:
    quality=[r for r in csv.DictReader(f) if r['split']=='development_test']
result={
 'date':'2026-11-06','scope':'既有软件事件驱动的分析估算；非GPU计时/功率，非ASIC实测；不跨架构拼接',
 'per_subject':rows,
 'stage_speedup_mean':mean(r['stage_speedup'] for r in rows),
 'activity_reduction_mean_pct':mean(r['activity_reduction_pct'] for r in rows),
 'power_proxy_reduction_mean_pct':mean(r['power_proxy_reduction_pct'] for r in rows),
 'power_proxy_ratio_mean':mean(r['power_proxy_ours_over_baseline'] for r in rows),
 'power_proxy_fixed_share_sensitivity':sens,
 'cycle_sensitivity':cycle_cases,
 'area_proxy_baseline_GE':area_b['area_GE'],'area_proxy_ours_GE':area_o['area_GE'],
 'area_reduction_pct':100*(1-area_o['area_GE']/area_b['area_GE']),
 'area_model_SRAM_bits':area_o['bom']['SRAM_BIT'],
 'area_model_SRAM_KiB':area_o['bom']['SRAM_BIT']/8192,
 'software_PSNR_excluded_from_ASIC_table':mean(float(r['ours_psnr_db']) for r in quality),
 'software_PSNR_drop_excluded_from_ASIC_table':mean(float(r['psnr_drop_db']) for r in quality),
 'checks':{'area_line_items_and_totals':'PASS','power_proxy_matches_original':'PASS','source_snapshots_match':'PASS'},
}
assert math.isclose(result['stage_speedup_mean'],s['summary'][-1]['predicted_ratio_vs_baseline'],rel_tol=1e-12)
for name,data in [('复算结果.json',result),('证据来源与SHA256.json',manifest)]:
    (OUT/name).write_text(json.dumps(data,ensure_ascii=False,indent=2),encoding='utf-8')
print(json.dumps(result,ensure_ascii=False,indent=2))

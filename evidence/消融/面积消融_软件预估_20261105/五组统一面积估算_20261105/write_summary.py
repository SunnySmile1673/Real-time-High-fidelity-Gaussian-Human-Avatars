from pathlib import Path
import json,csv,hashlib
R=Path(__file__).resolve().parent;O=R/'formal';s=json.loads((O/'summary.json').read_text());table=s['table'];coef=s['coefficients']
def csvout(name,rows):
 with (O/name).open('w',encoding='utf-8-sig',newline='') as f:
  w=csv.DictWriter(f,list(rows[0]));w.writeheader();w.writerows(rows)
base=s['cases']['Baseline'];base_logic=base['area_GE']-base['bom']['SRAM_BIT']*coef['SRAM_BIT'];rows=[];components=[]
for r in table:
 case=r['configuration'];v=s['cases'][case];memory=v['bom']['SRAM_BIT']*coef['SRAM_BIT'];logic=v['area_GE']-memory
 assert abs(sum(n*coef[k] for k,n in v['bom'].items())-v['area_GE'])<1e-6
 rows.append(dict(配置=case,总面积相对Baseline百分比=r['relative_area_pct'],总面积减少百分比=r['area_reduction_vs_Baseline_pct'],
  逻辑面积相对Baseline逻辑百分比=100*logic/base_logic,敏感性下限百分比=r['sensitivity_relative_area_min_pct'],敏感性上限百分比=r['sensitivity_relative_area_max_pct']))
 for k,n in v['bom'].items():components.append(dict(configuration=case,resource=k,count=n,unit_GE=coef[k],area_GE=n*coef[k]))
csvout('五组统一面积估算表.csv',rows);csvout('逐项面积组成.csv',components)
delta=100*(s['cases']['C1+C2']['area_GE']-s['cases']['C1+C2+C3']['area_GE'])/s['cases']['C1+C2']['area_GE']
text=['# 五组统一面积百分比：粗略软件估算','',
 '本轮按照用户允许的“有理由的粗略估算”统一给出五组面积百分比。所有总面积以算法 Baseline 的估算加速器逻辑及片上存储为100%，共同目标500 MHz、60 FPS；主机、GPU芯片及外部DRAM不计面积。下列数字是统一架构假设下的中心估计，没有将运算量直接当面积。','',
 '| 配置 | 总面积相对值 | 面积减少 | 假设敏感性范围 |','|---|---:|---:|---:|']
for r in rows:text.append(f"| {r['配置']} | {r['总面积相对Baseline百分比']:.2f}% | {r['总面积减少百分比']:.2f}% | {r['敏感性下限百分比']:.2f}%～{r['敏感性上限百分比']:.2f}% |")
text+=['','## 估算依据','',
 '先读取上一轮四条算法路径的真实1001帧事件及完整/预测调用数，两轮原始计数一致性重新核对。M05的插值/Basis固定形状工作取自C3重测已标注轨迹，每次完整更新总预处理约10.4M运算。其他阶段保留各组原始计数差异；逐帧重建的总运算与原始计数严格守恒。网络、预处理和其他前端归并为宏任务，组内细粒度交错作粗略处理。',
 '对每组按同一资源集合寻找中心面积代理最小且模型容量达到60 FPS的候选，再以种子1、17、257回放1001帧。比上一轮C3模型更细：网络以8个乘法槽为一档、几何以8槽/引擎为一档、预处理以18乘/15加为一档、核按6个物理核为一档，其他前端使用16/32/64/128标量通道。这是软件中缩放任务分块的假设，没有修改固定规模RTL。',
 '片上统一512 KiB工作SRAM，覆盖64 KiB权重工作块、分桶/瓦片/控制工作集、流式双锚点窗口及shared384紧凑元数据；完整MLP权重和大增量银行、其余锚点缓存放片外。额外300×330位系数缓存及实际接口FIFO另列面积，不把全部模型参数容量算为片上SRAM。各组逻辑带宽统一256 B/周期，是局部逻辑流量模型，未当作实测DRAM带宽。',
 '计算资源包括网络、几何、Basis/3NN、其余前端、骨骼、排序/列表、核和RGB合成；控制、寄存器、FIFO、缓存及C3额外路由均有显式数量。C1另计active-ID/mask控制，C2另计K4/银行控制。共享仍按M04多拍16×16乘法及M05窄槽扩宽计算；比较器共享不计收益。',
 '中心系数沿用前一轮公开的NAND2等效门公式：全加器12.5 GE、触发器6 GE、选择器3 GE/bit、SRAM2 GE/bit；浮点单元按尾数乘法、归一化、舍入和流水寄存器求和。这是布尔结构代理，存储宏真实密度及工艺库可能明显改变相对权重。网络算术服务沿用同一16位物理乘法假设；原FP32软件轨迹提供工作量，没有新增量化质量实验。',
 '', '选中的资源如下；可重构行网络和几何复用同一组槽位，不能把该行两列相加。','',
 '| 配置 | 网络乘法槽 | 几何乘法槽 | 预处理乘法槽 | 物理核 | 其他前端标量通道 | 最低模型容量FPS |','|---|---:|---:|---:|---:|---:|---:|']
for r in table:text.append(f"| {r['configuration']} | {r['network_mul_slots']:.0f} | {r['geometry_mul_slots']:.0f} | {r['pre_mul_slots']:.0f} | {r['physical_kernels']:.0f} | {r['M06_scalar_lanes']} | {r['capacity_fps_min']:.2f} |")
text+=['','## 如何解释这些百分比','',
 f"Baseline 的SRAM代理占估算总面积约{100*base['bom']['SRAM_BIT']*coef['SRAM_BIT']/base['area_GE']:.1f}%。固定存储和渲染后端保留，前端算术资源可缩减的份额相对小，所以软件运算大幅下降时，面积可能只小幅下降。仅看不含SRAM的逻辑部分，最终组相对Baseline逻辑面积为{rows[-1]['逻辑面积相对Baseline逻辑百分比']:.2f}%。",
 'C1和C2都已把网络阵列缩到本模型最小8槽，联合后进一步少做工作仍不能再缩小这一级硬件；新增门控和时间状态控制使联合组面积略高于部分单项组。没有强行让面积单调下降。',
 f'本轮最后两组的总面积相对下降约{delta:.4f}%。此前18.43%是固定64槽M04和24核M05子系统对照；本轮五组都按相同细粒度候选定容，独立实现也已缩小，并且统一计入公共存储和其他逻辑，因此不再套用旧子系统比例。旧结果保留为不同资源假设的对照。',
 '敏感性范围在243个场景中改变全加器、触发器、选择器、SRAM系数以及公用SRAM容量256/512/1024 KiB；范围对应固定的中心资源配置，是假设敏感性，不是统计置信区间。若采用更小存储，应同步缩小流式工作窗口；本轮没有把软件缓存峰值直接全部放在片上。',
 '', '## 文件与复算','',
 '五组统一面积估算表.csv为直接使用的总表；五组面积百分比.csv保留资源与模型容量字段；逐项面积组成.csv可按资源数量×系数逐项复算；假设敏感性.csv保留243个场景；summary.json保存配置、分母、系数及数据守恒口径；搜索过程.json记录选中候选前的失败原因。每组逐帧调度保留在同目录。',
 '服务器目录/tmp/area_five_unified_20261105。复现命令：python estimate_five.py --previous /tmp/area_20261105_2030 --c3 /tmp/area_c3_reconfig_20261105_v2 --out formal；随后python write_summary.py。仅依赖Python标准库及前轮保留的数据和模型源码。',
 '本表为粗略面积估算，适合当前探索阶段的比较；实际工艺、SRAM宏、供数约束和最终资源粒度变化时需要重算。没有运行DC，没有修改RTL。']
(O/'五组统一面积估算说明.md').write_text('\n'.join(text),encoding='utf-8')
manifest={str(p.relative_to(R)):hashlib.sha256(p.read_bytes()).hexdigest() for p in R.rglob('*') if p.is_file() and p.name!='manifest.json' and '__pycache__' not in p.parts}
(R/'manifest.json').write_text(json.dumps(manifest,indent=2))
print(json.dumps(rows,ensure_ascii=False,indent=2))

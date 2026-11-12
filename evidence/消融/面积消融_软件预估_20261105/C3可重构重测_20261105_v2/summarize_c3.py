from pathlib import Path
import json,csv,gzip,hashlib,platform,sys
R=Path(__file__).resolve().parent;O=R/'formal';s=json.loads((O/'summary.json').read_text())
a=json.loads((R/'trace/trace_v2_r1.json').read_text());b=json.loads((R/'trace/trace_v2_r2.json').read_text());assert a['rows']==b['rows'] and a['frames']==b['frames']==1001
with gzip.open(R/'trace/workload_v2_r1.jsonl.gz','rt') as f,gzip.open(R/'trace/workload_v2_r2.jsonl.gz','rt') as g:
 for i,(x,y) in enumerate(zip(f,g)):
  assert json.loads(x)==json.loads(y),i
 assert i==1000
(O/'重复一致性.json').write_text(json.dumps(dict(frames=1001,two_runs_identical=True,all_outputs_match_previous=True),indent=2))
sens=list(csv.DictReader((O/'共同存储敏感性.csv').open(encoding='utf-8-sig')))
mem512=next(x for x in sens if x['additional_common_storage_KiB']=='512' and float(x['area_proxy_GE_per_bit'])==2)
d,r=s['dedicated'],s['reconfigurable'];arch=json.loads((R/'architecture.json').read_text())
report=f'''# C3 可重构架构面积收益重测

在本轮软件模型中，以 C1+C2 的独立资源为100%，C1+C2+C3 的可重构子系统相对面积为 **{s['relative_area_pct']:.4f}%**，面积收益为 **{s['area_saving_pct']:.4f}%**。改变全加器、触发器、选择器和存储面积系数后，收益范围为 **{s['sensitivity_saving_pct'][0]:.4f}%～{s['sensitivity_saving_pct'][1]:.4f}%**。

此处统计 M04/M05 计算子系统及明确列出的上下文队列、核返回 FIFO、系数缓存。它是依据 RTL 结构、真实输入工作量和公开系数公式的软件面积代理，单位为 NAND2 等效门 GE，不是28nm工艺面积；本表的分母是 C1+C2，不能与上一轮“算法 Baseline=100%”混用。

| 比较项 | C1+C2 独立资源 | C1+C2+C3 可重构资源 |
|---|---:|---:|
| 面积代理 GE | {d['area_proxy_GE']:.2f} | {r['area_proxy_GE']:.2f} |
| 相对面积 | 100.0000% | {s['relative_area_pct']:.4f}% |
| 相对面积收益 | 0% | {s['area_saving_pct']:.4f}% |
| 三种扰动下最低模型容量 FPS | {d['capacity_fps_min']:.3f} | {r['capacity_fps_min']:.3f} |
| 输入节拍回放所需输出播放偏移 ms | {d['required_playout_offset_ms']:.3f} | {r['required_playout_offset_ms']:.3f} |

## 模型为何能估算 C3

上一轮模型把 C3 复制为同一套通用通道，未建立两种物理实现的资源差异。本轮重新执行1001帧两次，增加网络、插值/Basis、其余前端的运算标签；逐帧输出哈希、运算总量与上一轮完全一致，两轮新事件轨迹也完全一致。渲染裁剪保持关闭，终止阈值保持1e-4，网络、蒙皮和银行保持不变。C3 不减少算法工作量，收益来自取消阶段间重复的物理单元。

| 资源块 | 独立实现 | 可重构实现 | 计入的代价 |
|---|---|---|---|
| M04 网络/几何 | 各64乘法槽、64加法槽 | 共64乘法槽、64加法槽 | 16×16乘法分4项实现24位尾数几何乘法，几何II=7；新增操作数路由与模式状态 |
| M05 预处理/核求值 | 预处理72乘、60加，核24×(9乘、6加) | 共216乘、144加 | 64个窄核槽扩为FP32能力；保留额外窄格式舍入器及路由 |
| M05 乘法格式 | FP32×96、M10×144、M12×48 | FP32×88、M10×96、M12×32 | 没有把不同位宽乘法器直接等价相加 |
| 逻辑核队列 | 48逻辑通道、24物理核 | 相同 | 每逻辑通道8项返回FIFO，核延迟38周期；按有限credit限流 |

表中为一个冻结规模块；资源搜索允许整块复制1/2/4份。实际选中的独立资源复制数为网络{d['net_replicas']}、几何{d['geometry_replicas']}、预处理{d['pre_replicas']}、核{d['kernel_replicas']}；可重构实现为M04共享块{r['net_replicas']}、M05共享块{r['kernel_replicas']}。资源格式及物理数量依据 architecture.json 的源码哈希和摘录。

调度按500 MHz、60 FPS定容。网络II=1，几何使用RTL的263周期/8点微程序；当前RTL为KERNEL和SCREEN重放全部点，本轮两次计算都计入。M04切换/排空按11周期，M05按42周期，并对M04块交错另留保守切换预算。候选逻辑带宽64/128/256 B/周期；选择两侧共同的 {s['common_logical_B_per_cycle']} B/周期。扰动种子1、17、257，访存延迟增加0～25%，块延迟增加0～7周期。先用全部输入就绪的回放测模型服务容量，再按60 FPS输入节拍回放并报告播放偏移；没有把3帧前视的50 ms隐藏掉。

M04/M05任务在共享池里排队、争用和切换；独立实现允许对应任务并行。排序、列表与合成使用两侧一致的服务模型，其面积不算入C3节省；M08比较器共享没有计入。

## 面积系数与统计范围

中心场景为：全加器12.5 GE、触发器6 GE、每位二选一选择器3 GE、SRAM位2 GE。乘法阵列成本为1.5×w² + 全加器系数×w×(w−1)，另计规格对应的归一化、指数/舍入、流水寄存器；32位浮点加法、几何48位累加器和共享控制单列。系数是布尔结构假设，未套用不匹配的工艺库。

小型FIFO按触发器与写入选择器计，300×330位系数缓存按SRAM及valid触发器计；同样的缓冲在两侧均保留。共享控制新增256位/M04块与512位/M05块为显式预算；没有固定百分比的控制开销。完整资源数、系数和逐项净节省见资源清单.csv。系数敏感性包含81个场景：全加器9/12.5/15 GE、触发器4/6/8 GE、选择器2/3/4 GE、SRAM位1.5/2/3 GE，每个场景重新选择可行候选。

如果另外加入两侧相同的512 KiB公用SRAM，并取2 GE/bit，该扩展统计范围下相对面积为 **{float(mem512['relative_pct']):.4f}%**，收益为 **{float(mem512['saving_pct']):.4f}%**。其他未变化的加速器逻辑继续稀释收益，整机比例可按 `(A独立子系统−A重构子系统)/(A独立子系统+A其他公共逻辑+A公共存储)` 重算。这里没有将子系统的{s['area_saving_pct']:.2f}%写成整芯片收益。

大模型权重、增量银行及大锚点缓存按片外存储处理，不将GPU驻留量当作片上面积。完整参数/缓存容量沿用上一轮独立容量表，未把门控当作删除权重。

本次只对C3的物理复用建立面积代理；冻结预测帧仍为原top2运动，GT缺失不影响本轮同输出的资源对照。a128是软件工作量与扩大网络描述符的建模目标，现有a40固定RTL仅提供单元结构和模式依据。实际实现可能因库映射、存储宏及布线改变面积。

## 产物与复现

结果包括C3面积收益.csv、资源清单.csv、候选资源与面积代理.csv、面积系数敏感性.csv、共同存储敏感性.csv、两种实现逐帧调度、summary.json、两轮新轨迹、重复一致性及完整日志。旧结果保留，本轮目录独立。

服务器 `/tmp/area_c3_reconfig_20261105_v2`；先执行 trace_c3.py 两轮，再执行 reconfig_area.py。命令见运行说明.md。没有启动DC，没有修改RTL。
'''
(O/'C3面积收益报告.md').write_text(report,encoding='utf-8')
coeff=[]
for key,value in s['coefficient_definition'].items():coeff.append(dict(resource=key,GE_per_unit=value,source='explicit Boolean/NAND2 proxy formula in reconfig_area.py; uncalibrated process assumption'))
with (O/'面积系数来源.csv').open('w',encoding='utf-8-sig',newline='') as f:
 w=csv.DictWriter(f,list(coeff[0]));w.writeheader();w.writerows(coeff)
manifest={str(p.relative_to(R)):hashlib.sha256(p.read_bytes()).hexdigest() for p in R.rglob('*') if p.is_file() and p.name != 'manifest.json' and '__pycache__' not in p.parts}
(R/'manifest.json').write_text(json.dumps(dict(files=manifest,python=sys.version,platform=platform.platform()),indent=2))
print(json.dumps(dict(relative_pct=s['relative_area_pct'],saving_pct=s['area_saving_pct'],with_512KiB_common_SRAM_saving_pct=float(mem512['saving_pct'])),indent=2))


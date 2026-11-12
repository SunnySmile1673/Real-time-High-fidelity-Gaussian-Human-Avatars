"""Assemble only new outputs; never imports historical experiment rows."""
from pathlib import Path
import argparse,json,csv,hashlib,statistics,math,shutil
p=argparse.ArgumentParser();p.add_argument('--out',required=True);a=p.parse_args();O=Path(a.out)
cases=['Baseline','C1','C2','C1+C2','C1+C2+C3']
def savecsv(name,rows):
 with (O/name).open('w',encoding='utf-8-sig',newline='') as f:
  w=csv.DictWriter(f,list(rows[0]));w.writeheader();w.writerows(rows)
def pct(v,b):return 100*v/b if b else None
def stats(xs):
 s=sorted(xs);return dict(total=sum(s),mean=statistics.mean(s),p95=s[math.ceil(.95*len(s))-1],max=max(s))
data={};consistency={};allstats={}
for c in cases[:-1]:
 d=json.loads((O/(c+'_r1.json')).read_text());r=json.loads((O/(c+'_r2.json')).read_text())
 # Algorithm output hashes and every deterministic per-frame count must match.
 assert d['counts']==r['counts'],c
 assert len(d['counts'])==1001 and [x['frame'] for x in d['counts']]==list(range(900,1901))
 consistency[c]=dict(counts_identical=True,output_hashes_identical=True,frames=1001)
 data[c]=d
data[cases[-1]]=dict(data['C1+C2'],case=cases[-1],trace_source='C1+C2; C3 changes resource model only')
consistency[cases[-1]]=dict(shared_algorithm_trace=True,source='C1+C2',algorithm_equal_by_construction=True)
for c,d in data.items():
 savecsv(c+'_per_frame.csv',d['counts'])
 if d['quality']:savecsv(c+'_quality.csv',d['quality'])
 metrics=[k for k,v in d['counts'][0].items() if isinstance(v,(float,int)) and k!='frame']
 allstats[c]={split:{k:stats([x[k] for x in d['counts'] if split=='all' or x['kind']==split]) for k in metrics} for split in ['all','full']+(['predicted'] if c in ['C2','C1+C2','C1+C2+C3'] else [])}
(O/'C1+C2+C3_trace_manifest.json').write_text(json.dumps({'source':'C1+C2_r1_events.jsonl.gz','algorithm_workload_modified':False,'all_rows_identical':True},indent=2))
base=allstats['Baseline']['all'];rows=[];capacity=[];quality=[]
for c,d in data.items():
 s=allstats[c]['all'];q=d['quality'];mse=statistics.mean(x['mse_vs_common_baseline'] for x in q) if q else None
 rows.append(dict(configuration=c,frontend_arithmetic_relative_pct=pct(s['frontend_arithmetic_ops']['total'],base['frontend_arithmetic_ops']['total']),
  frontend_mac_relative_pct=pct(s['frontend_mac']['total'],base['frontend_mac']['total']),
  frontend_logical_read_relative_pct=pct(s['frontend_read_bytes']['total'],base['frontend_read_bytes']['total']),frontend_logical_write_relative_pct=pct(s['frontend_write_bytes']['total'],base['frontend_write_bytes']['total']),
  raster_arithmetic_relative_pct=pct(s['raster_arithmetic_ops']['total'],base['raster_arithmetic_ops']['total']),
  cache_live_relative_pct=pct(s['cache_live_bytes']['max'],base['cache_live_bytes']['max']),
  model_parameter_relative_pct=pct(d['parameter_bytes_fp32'],data['Baseline']['parameter_bytes_fp32']),
  quality_common_baseline_psnr_db=(-10*math.log10(mse) if mse and mse>0 else 'identical'),
  whole_pipeline_60fps='N/A',relative_area_pct='N/A',reason='missing full coverage / RTL format mapping / area coefficients'))
 capacity.append(dict(configuration=c,model_parameters_fp32_bytes=d['parameter_bytes_fp32'],software_cache_live_peak_bytes=s['cache_live_bytes']['max'],
  bank_logical_bytes=d['bank_logical_bytes'],bank_runtime_all_storage_bytes=d['bank_runtime_bytes'],shared_asset_tensor_bytes=d['shared_asset_bytes'],
  onchip_resident_bytes='N/A: no residency/bank/port mapping',external_storage_policy='parameters/bank streamed; residency not established'))
 quality.append(dict(configuration=c,frames=len(q),interval='1800..1900',scope='development retest; same P12 renderer',
  GT_PSNR='N/A: GT absent',GT_LPIPS='N/A: GT absent',common_baseline_mean_rgb_mse=mse,
  common_baseline_psnr_db=(-10*math.log10(mse) if mse and mse>0 else 'identical'),max_rgb_abs=max(x['max_abs_vs_common_baseline'] for x in q) if q else None,
  pass_status='no predefined threshold; differences only'))
savecsv('五组对比表.csv',rows);savecsv('容量对比表.csv',capacity);savecsv('质量对比表.csv',quality)
(O/'统计汇总.json').write_text(json.dumps(allstats,indent=2));(O/'重复一致性.json').write_text(json.dumps(consistency,indent=2))
savecsv('面积系数来源表.csv',[
 dict(resource='FP32 / mixed arithmetic unit',source='no matching 28nm library or hierarchical DC available',coefficient='N/A',area_usable=False),
 dict(resource='SRAM / registers',source='no macro width/ports/bank selection or compiler data',coefficient='N/A',area_usable=False),
 dict(resource='C3 control / selectors',source='RTL structure read; not synthesized',coefficient='N/A',area_usable=False)])
model=json.loads((O/'resource_model.json').read_text()) if (O/'resource_model.json').exists() else None
if model:
 resource_rows=[];stage_rows=[]
 for c in cases:
  frontier=model['cases'][c]['frontier']
  resource_rows.append(dict(configuration=c,covered_stage_pareto_candidates='; '.join(f"lanes={x['lanes_per_stage']},logical_B_per_cycle={x['logical_bytes_per_cycle']}" for x in frontier),
   whole_pipeline_60fps='unverified',C3_resource_savings='N/A: no format-specific sharing proof',onchip_bank_count='N/A',area_minimum='N/A'))
  stage_rows.append(dict(configuration=c,network_arithmetic=model['cases'][c]['stage_arithmetic'].get('network',0),
   other_frontend_arithmetic=model['cases'][c]['stage_arithmetic'].get('frontend_other',0),
   skeleton_dispatch_arithmetic=model['cases'][c]['stage_arithmetic'].get('skeleton',0),
   render_scalar_equivalents=allstats[c]['all']['raster_arithmetic_ops']['total'],
   projection_sort_prefix_list='uncovered; not zero',temporal_geometry_split='not yet separated from other_frontend'))
 savecsv('软件资源配置表.csv',resource_rows);savecsv('分阶段工作量表.csv',stage_rows)
(O/'未覆盖项.json').write_text(json.dumps({'protocol_gaps':['GT images absent','shared384 anchor vs top2 prediction motion'],
 'workload':['projection type split','CUDA sort/prefix/list exact counts','CPU FK type/width split','temporal vs geometry stage split','integer indexing exact micro-operations','non-network Gaussian/static attribute deployment capacity not fully inventoried'],
 'trace':['storage identity allocator reuse may produce conservative false dependencies; serialized model does not exploit them','last-use within frame only; cross-frame hardware lifetime not proven'],
 'resources':['finite SRAM banks/ports/residency','mixed RTL format mapping','exact C3 sharing/control cost','500MHz physical timing'],
 'area':['matching process/library coefficients','SRAM compiler/macros','control/interconnect synthesis']},indent=2))
text=['# 五组面积消融：本轮软件测试报告','',
 '本轮重新执行黑裙女 20,000 Gaussian、120,000 步、冻结 a128、1280×720、900～1900 共 1001 帧；四条不同算法路径各计数两次。第五组与 C1+C2 共用同一条算法轨迹，只允许资源模型不同。历史计数没有复用。',
 '', '**验收状态：部分完成。已得到真实输入的软件工作量、软件缓存、共同 P12 输出差异及部分阶段调度；不能报告五组整机面积比例，不能宣称整机达到 60 FPS。**',
 '', '| 配置 | 前端运算相对值 | 前端 MAC 相对值 | 软件活跃缓存峰值相对值 | 整机60 FPS | 相对面积 |',
 '|---|---:|---:|---:|---|---|']
for r in rows:text.append(f"| {r['configuration']} | {r['frontend_arithmetic_relative_pct']:.4f}% | {r['frontend_mac_relative_pct']:.4f}% | {r['cache_live_relative_pct']:.4f}% | 未验证 | N/A |")
text += ['', '以上每列分别以 Baseline 同一指标为分母，不能互换。MAC=一次乘加，计入两次算术运算；激活/特殊函数按一次等价运算，FK 和 SO3 为单列解析补计。比较/转换字段为处理元素数，未声称是精确门级操作数。投影和排序内部缺少精确类型计数，因此不把前端+核计算的和命名为整机运算量。',
 '', '## 配置与实际路径',
 '- Baseline：原始 300 MLP、Dense55、K1。',
 '- C1：冻结 a128 与原门控阈值、Dense55、K1；网络运算减少，但完整 Adapter 权重保留。',
 '- C2：原始 300 MLP、shared384 完整更新、K4；既减少完整网络更新次数，也减少完整更新的蒙皮原型计算，仍保留完整更新路径，并增加银行与多锚点缓存。',
 '- C1+C2：合并前述两项。',
 '- C1+C2+C3：与上一行输出/计数完全相同。RTL 可见 M04 网络/几何模式、M05 预处理/核模式，M08 比较器共享明确未实现；当前事件尚不能严格映射到这些混合格式槽位，不凭通用 FP32 共享假设给 C3 减面积。',
 '', '严格配置缺口：既有冻结 K4 路径预测帧使用 top2 骨骼运动、shared384 用于完整更新锚点，银行也与此算法配套。本轮明确保留该冻结算法，未悄悄改银行或精度。因此 C2 两行属于现有实现的真实复测，尚未满足“预测帧也使用 shared384 运动”的更严格解释；需要先确定预测公式并重新匹配银行后才可验收为该变体。',
 '', '## 输入、预检和重复性',
 '原 avatarrex_lbn1 数据集目录缺失，改从同人物归档 input_traces/black_poses_0_1900.npz 与 black_calibration.json 读取原始输入，哈希在各组 JSON 中。检查点/学生/共享资产/增量银行均实读并哈希；增量银行复制冻结资产，不重新调参。GT 图像缺失，GT PSNR/SSIM/LPIPS 留空，未使用历史质量替代。',
 '正式前四条路径均先通过 20 连续帧；另检查长度 1、2、3、5、7、20，覆盖短尾与 K4 边界、有限值、输入前视和状态重置；a128 检查全开/全关稀疏输出与 dense_mask，容差 2e-5。预热后创建全新 engine，清除时间及骨骼缓存。两轮逐帧计数及输出哈希完全一致，详见重复一致性.json。',
 'K4 的 kind 是当前输出帧类型；预测帧可能提前计算下一锚点，锚点输出帧也可能直接读取已有缓存。实际完整计算次数以 full_calls 为准，不能按 kind 或均值把阵列简单除以4。全段含启动及尾部，没有区间外前视输入。',
 '事件文件保留逐操作顺序、输入输出存储标识、末次使用位置和字节数；字节数是逻辑运算流量，排除视图/空分配重复计数，不是 DRAM 实测流量。存储标识可能受分配器地址复用影响而产生保守的多余依赖，串行模型不利用这些依赖作并行优化；末次使用仅限单帧，尚不能作为精确硬件数据生存期证明。跨帧缓存另计活跃容量。FP32 缓存、INT8 银行以及加载后保留的额外打包/索引数据均报告；软件活跃容量不是已经证明的片上 SRAM 配置。',
 '', '## 调度模型的范围',
 '500 MHz 为假设，60 FPS 每帧预算 8,333,333.33 周期。按真实操作顺序串行排队，显式区分发射间隔 II=1、普通延迟4周期、特殊16周期、归约尾部、组合逻辑访存带宽；三个种子 1/17/257，额外随机延迟0～7周期、访存背压0～25%。候选每阶段16～1024等价通道，16/64/256逻辑字节/周期。',
 '调度保留实际前视，K4 的3帧等待单列50 ms；报告首次输出、完成间隔、队列峰值和固定播放偏移需求。没有用户定义的端到端延迟/截止期约束，不将吞吐预算当延迟通过。',
 '排序、前缀和、列表构建的精确运算/端口/有限缓冲映射尚未补齐；投影算术尚未纳入调度。资源结果仅说明已覆盖阶段在所列假设下的服务能力，不能命名为整机可行配置。记录所有失败候选，保留通道数与带宽的 Pareto 折中，不把两种资源相加宣称最小面积。C3 暂无可验收的共享资源折扣。',
 '', '## 面积结论',
 '没有相同工艺/库/格式的算术单元面积、SRAM 宏和共享控制系数，面积系数来源表逐项为 N/A。本轮不人为设20%控制开销，也不把运算量比例当面积比例。Baseline 面积可作归一化定义100%，其余四组面积数值均尚不能确定；不提供伪精确的敏感性区间。未来单个最终 DC 总面积只能标定总尺度，不能验证其余四组消融比。',
 '', '## 文件与复现',
 'measure_area.py 为入口，run_remote.py 为短序列通过后正式运行的编排器，resource_model.py 为部分阶段排队模型，assemble_results.py 生成本报告与 CSV。保留 runtime 源码副本、日志、配置、哈希、逐帧 CSV、事件压缩文件和模型候选。正式命令见同目录运行说明.md。没有启动 DC，没有修改既有 RTL。']
if model:
 text+=['','模型中的可行 Pareto 候选（仅已覆盖阶段）：']
 for c in cases:
  frontier=model['cases'][c]['frontier'];text.append('- '+c+'：'+('; '.join(f"{x['lanes_per_stage']}通道/阶段，{x['logical_bytes_per_cycle']}B/周期，部分阶段服务能力{x['nominal_capacity_fps']:.2f}FPS" for x in frontier) or '范围内无可行候选'))
(O/'测试报告.md').write_text('\n'.join(text),encoding='utf-8')
print(json.dumps(rows,ensure_ascii=False,indent=2))

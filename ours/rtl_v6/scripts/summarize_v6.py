from pathlib import Path
import json,shutil
r=Path(__file__).resolve().parents[1];source=json.loads((r/'source_manifest.json').read_text())['files'];cases={}
expected={(g,k) for g in ['G0','G1','G2','G3','H0','H1'] for k in ['development','holdout']}|{('G0','backpressure'),('G0','cancel')}
for p in sorted((r/'build/candidate-v6').rglob('run.json')):
 d=json.loads(p.read_text())
 if d.get('selected_design_sha256')!=source or d.get('functional_passed') is None:continue
 if (d.get('v5_config'),d.get('v7_config'),d.get('v6_gate'),d.get('profile'))!=('color1024','T3_Q500',1,'P12'):continue
 if d.get('supplemental') or d.get('legacy_original_three') or d.get('parent_reference') or d.get('ddr_latency',0)!=0:continue
 if d.get('ordinary_policy') not in [None,'holdout_remaining.json'] or d.get('backpressure_seed') not in [None,29]:continue
 label='cancel' if d['cancel_restart'] else 'backpressure' if d['backpressure_seed'] else 'holdout' if d.get('ordinary_policy') else 'development'
 cases[(d['group'],label)]=(p,d)
assert set(cases)==expected,('Incomplete current-source suite',set(cases)^expected)
summary=[];worst=None
for (g,label),(p,d) in sorted(cases.items()):
 out=r/'reports_v6/golden'/g/label;out.mkdir(parents=True,exist_ok=True)
 for name in ['run.json','executed_case.json','executed_manifest.json','executed_tb.v','actual_samples.txt','sample_errors.json','original_golden_errors.json','performance.txt','compare.log','step_0.log','step_2.log','step_3.log']:
  if (p.parent/name).exists():shutil.copy2(p.parent/name,out/name)
 if (p.parent/'execution_support').is_dir():shutil.copytree(p.parent/'execution_support',out/'execution_support',dirs_exist_ok=True)
 original=json.loads((p.parent/'original_golden_errors.json').read_text()) if (p.parent/'original_golden_errors.json').exists() else {}
 summary.append({'group':g,'case':label,'compile':d['compilation_passed'],'functional':d['functional_passed'],'existing_numerical_gate':d['numerical_sample_gate_passed'],'original_golden_measured':bool(original),'original_golden_passed':original.get('passed',False),'samples':original.get('sample_count',0),'channels':original.get('channels',{})})
 for row in original.get('samples',[]):
  for k,re in enumerate(row['relative_error_RGBA']):
   if re is not None and (worst is None or re>worst['relative_error']):worst={'case':g+'/'+label,'pixel_index':row['pixel_index'],'channel':['R','G','B','Alpha'][k],'DUT':row['DUT_RGBA'][k],'Golden':row['Golden_RGBA'][k],'absolute_error':row['absolute_error_RGBA'][k],'relative_error':re}
(r/'reports_v6/regression_summary.json').write_text(json.dumps(summary,indent=2))
(r/'reports_v6/worst_original_golden_sample.json').write_text(json.dumps(worst,indent=2))
passed=all(x['compile'] and x['functional'] and x['existing_numerical_gate'] and x['original_golden_passed'] for x in summary)
n=sum(x['samples'] for x in summary);functional=sum(x['compile'] and x['functional'] for x in summary);raw_pass=sum(x['original_golden_passed'] for x in summary)
failed=', '.join(x['group']+'/'+x['case'] for x in summary if not x['original_golden_passed']) or '无'
baseline_note='v5/v6 DUT 逐项对照尚未完成，不预先归因。'
p=r/'reports_v6/baseline_output_comparison.json'
if p.exists():
 b=json.loads(p.read_text())
 if b.get('current_source_sha256')==source:
  same=sum(x['DUT_samples_bit_exact_to_v5'] for x in b['cases']);inherited=sum(x['classification']=='INHERITED_NUMERICAL_FAILURE' for x in b['cases'])
  baseline_note=f"已完成 {len(b['cases'])} 项 v5/v6 对照，其中 {same} 项图像 DUT 样本逐位相同；确认继承的原始 Golden 数值失败 {inherited} 项。逐位对照只是定位证据，不替代原始 Golden 验收。详见 baseline_output_comparison.json。"
worst_note='尚无原始 Golden 误差样本。' if worst is None else f"最大单样本相对误差：{worst['case']}，pixel {worst['pixel_index']}，{worst['channel']}；DUT={worst['DUT']:.10g}，Golden={worst['Golden']:.10g}，绝对误差={worst['absolute_error']:.10g}，相对误差={worst['relative_error']:.6%}。"
table=['|用例|样本数|R 均相对误差|G 均相对误差|B 均相对误差|Alpha 均相对误差|最大绝对误差|原始 Golden|','|---|---:|---:|---:|---:|---:|---:|---|']
for item in summary:
 channels=item['channels'];means=[]
 for channel in ['R','G','B','Alpha']:
  value=channels.get(channel,{}).get('mean_relative_error');means.append('未测得' if value is None else f'{value:.6%}')
 absolute=max((c['max_absolute_error'] for c in channels.values()),default=None)
 table.append('|'+ '|'.join([item['group']+'/'+item['case'],str(item['samples'])]+means+['未测得' if absolute is None else f'{absolute:.10g}','PASS' if item['original_golden_passed'] else 'FAIL'])+'|')
error_table='\n'.join(table)
text=f'''# v6 实测验证记录

状态：真实 DC 待验证；完整本地验收结果 {'PASS' if passed else 'FAIL，不能宣称全部数值验收通过'}。

功能/协议及编译完成通过 {functional}/14；原始 Golden 数值验收通过 {raw_pass}/14。原始 Golden 未通过项：{failed}。

{baseline_note}

{worst_note}

各通道平均相对误差分别与既有 2.5% 阈值比较；最大绝对误差取本用例全部 RGBA 样本。完整样本和零参考检查见逐用例 original_golden_errors.json。

{error_table}

- 最终 M04 选择器：Icarus -g2001 与 ModelSim -vlog01compat 各 172,908 次精确比较通过；覆盖批次 0–8、首/中/末批、所有片内 bit 偏移、尾部越界、取消和复位。
- 完整生产配置顶层：双工具 Verilog-2001 编译通过。85 个生产 .v；827 个 SRAM 宏，555 个 128×64、272 个 512×32；生产参数未缩小。
- 系统原有 14 项用例：六组开发集与 holdout，加 G0 反压和取消重启；完成 {len(summary)} 项，原始 Golden 共 {n} 条 DUT 样本记录（包含重复测试样本，不是独立样本数）。详细绝对/相对误差和样本见 golden 及 regression_summary.json。
- 系统测试沿用 v5 的 tile/sample 窗口，不是全帧逐像素穷举。系统功能仿真使用 ModelSim；Icarus 对系统用例编译，实际运行 M04 与 SRAM 单元测试。
- DUT 输出来自真实 testbench 捕获，再与原 NPZ 的 rgb_raw/alpha 比较，包含入口量化、计算和输出编码的总影响。维持既有各通道平均相对误差 2.5% 阈值，零参考单列；未改阈值、精度或样本。既有 run.json 中 all_requested_steps_passed 仅指旧脚本检查，不代表本次原始 Golden 验收。
- 工程 SRAM 模型及 M06 scratchpad 厂商模型通过 Icarus 和 ModelSim 实际仿真；厂商模型使用 tt1v25c / TSMC_CM_UNIT_DELAY，不是 0.9V 工艺时序或功耗签核。
- M07 原有合并/反压/取消恢复测试及新增连续输入前递测试，双工具实际仿真通过。后者强制产生同地址读写且 SRAM 读输出为 X，逐个检查 128 个真实 DUT 输出及阻塞稳定性。系统日志中的 M07 SRAM_COLLISION 不能单独认定数据错误；此结论限定于已检查的路径与用例。
- M06 固定指令 bank 检查：618 条指令、15,600 条有向冲突边通过；重新生成的银行连接 RTL 与交付源码一致。
- v5 的 1,763 个文件 SHA-256 前后相同。初期受限启动/中文目录失败已通过本机工具权限和 ASCII 目录别名解决，旧源码、失败和中断结果未计入本次结论。

未完成：真实 DC analyze/elaborate/link/compile、工艺库及 SRAM 功耗模型覆盖检查、真实网表/DDC/SDC/SDF、面积、功耗、2ns 时序、DC 峰值内存与耗时。以上均未测得。Tcl 仅检查普通语法完整性及配置读取，没有模拟 DC 通过。未做 FPGA 布局布线，未做 28nm 签核。

功能/性能：M04 仅组合选择等价替换，状态机和握手不变，新增流水延迟 0 拍，吞吐不变；格式、精度、舍入及门控不变。DC 较低优化强度可能带来面积/功耗/时序代价，需服务器实测。既有数值偏差的根因仍待独立定位，不能靠放宽阈值或改变精度掩盖。
'''
(r/'reports_v6/VALIDATION.md').write_text(text,encoding='utf-8',newline='\n')
readme=(r/'README.md').read_text(encoding='utf-8').splitlines()
for i,line in enumerate(readme):
 if line.startswith('状态：'):
  readme[i]=f'状态：可提交候选包，真实 DC 待验证。系统功能/协议及编译 {functional}/14 通过，原始 Golden 数值验收 {raw_pass}/14 通过；完整本地验收 {"PASS" if passed else "FAIL"}，详见 reports_v6/VALIDATION.md。由 v5 隔离开发，生产顶层 skegs_top，容量和算法保持不变。'
(r/'README.md').write_text('\n'.join(readme)+'\n',encoding='utf-8',newline='\n')
print('cases',len(summary),'functional',functional,'original Golden passed',raw_pass,'samples',n,'accepted',passed)

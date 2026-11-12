from pathlib import Path
import json
r=Path(__file__).resolve().parents[1]
(r/'reports_v6/ISSUE_AUDIT.md').write_text('''# v6 问题审计与改动边界

基线仅为本地 SkeGS_RTL_final_v5；before/after 全文件 SHA-256 在本目录。

|位置|已确认结构及规模|推断和处理|代价/验证边界|
|---|---|---|---|
|M04/m04_geometry.v 输出 always 块，原第 27 行|unsigned rel[31:0] /384 和 %384；8 × 384 bit saved；batch_count <=8|改为 8 个常量区间比较与常量减法，9 bit 片内偏移。去掉该处通用除法/取模；不认定它是 OPT-1603 唯一根因|周期与协议不变；增加显式范围译码。实际面积/内存改善未测|
|M05/m05_pre.v:387–540、647–827|4096 bit buffer、5120 bit records；45 product、15 sum、60 bp、56 bt、96 block_disp；最多 60 路 basis 乘法操作数动态选取，已有 480×32 SRAM|宽选择和并行译码可能增加映射压力；当前保留数值运算和存储，先改变综合策略|不引入多周期功能风险；此风险尚未消除，真实 DC 仍需验证|
|M10/m10_dma.v:93–189；M10/m10_regions.v|并行身份、地址范围匹配及广播取消/复位；实际展开数组明细见 reports/storage_remaining.csv|保留小队列与并行控制表；本地统计不能当作已映射触发器数或高扇出网数|未将控制表盲目改 SRAM；高扇出实际网数待 DC|
|M06/m06_work_sram.v:14–30|每个 scratchpad 8×512×32，4 cluster 两组工作存储合计 1,048,576 物理 bit；有效工作数据 61,440 bit（约 5.86%，来自需求）|保留现有银行布局。28 byte 连续读最多跨 8 个四字节 bank；16 byte 写最多跨 5 个 bank，同次访问每 bank 至多一行；跨 32 byte 边界由 row+1 处理|未引入新访问冲突；小 bank 混合方案暂不实施，避免扩大时序与 SRAM 风险|
|scripts/dc/run_synth.tcl|v5 compile_ultra 允许自动解组；逐个 net/all_connected 遍历连接|改为 compile -map_effort medium -area_effort low，set_ungroup 禁止层级解组；关闭生产流程全网连接遍历|可能牺牲面积和时序优化；保留 2ns，报告所有违例；无法保证峰值内存下降|

v4 的 OPT-1603、12,810 高扇出网及 v5 的 synthetic/divider 失败位置均为用户提供历史证据，未从本机新日志独立复现。v5 进入 Pass 1 Mapping 证明有进展，Processing m05_pre 停留不等于死锁。LSF SWAP 不是实际磁盘换页量；其他挂载点 94% 使用率也不能直接解释本次内存分配失败。

本轮真实 DC 不可用。提交脚本记录 /usr/bin/time -v 的实际资源，不猜测 LSF 内存单位或高内存队列。标准单元和 SRAM DB 仍为外部依赖，不写入历史库目录。
''',encoding='utf-8',newline='\n')
(r/'DC_README.md').write_text('''# SkeGS v6 DC 候选包：真实 DC 待验证

解压后进入 SkeGS_RTL_final_v6，在已有 LSF 登录环境执行：

```csh
csh scripts/dc/submit_v6.csh
```

统一生产入口为 `0412DGStop_syn_v6_sram.tcl`。脚本以 centos8 队列、1 核提交；作业内加载 syn/202009。没有指定未经确认的内存申请。默认真实完整 skegs_top、生产参数、2 ns、关闭时钟门控。终端遗留诊断顶层/样本参数/配置不会改变标准入口。

外部依赖：DC 2020.09 及许可证；`$HOME/libs/tcbn28hpcplusbwp7t35p140tt0p9v25c.db`；SRAM DB 目录 `/projects/share/Shaoke_wang_SkeGS/v4/SkeGS_RTL_final_v4/build/sram_db/job_119246` 下的 `tsdn28hpcpuhdb128x64m4mwa_tt0p9v25c.db` 和 `tsdn28hpcpuhdb512x32m4mwa_tt0p9v25c.db`。启动检查可读性，无需修改路径，不会修改历史库。

LSF 输出在 `build/dc/lsf_<jobid>.log`，资源记录在 `build/dc/resources_*.txt`。用 `bjobs -l <jobid>` 查看状态，用 `tail -f build/dc/lsf_<jobid>.log` 查看进展。每次输出位于 `build/dc/skegs_top/<时间_PID>/`；不复用旧检查点。stages.log 记录阶段开始、结束、耗时、错误。

映射后先保存 mapped.ddc，再保存完整网表、SDC、SDF；随后生成总体/层级面积、总体/层级功耗、时序、约束违例、SRAM、引用和映射覆盖检查。FLOW_COMPLETE.txt 仅在这些步骤成功后生成；不能把 elaborated.ddc 或非空报告当作最终结果。报告内容检查还会核对设计名和关键字段；若工具版本导致格式检查拒绝，需保留报告人工审核，不可直接删检查后宣称成功。

功耗：TT / 0.9 V / 25 C，500 MHz，无代表性活动文件，使用工具默认/传播活动估算。SRAM DB 功耗模型覆盖未验证，必须检查报告和库模型；缺项应记录 unknown/missing，不能按零功耗理解。映射成功不代表 2ns 收敛，更不是 28nm 签核。
''',encoding='utf-8',newline='\n')
(r/'README.md').write_text('''# SkeGS_RTL_final_v6

状态：可提交候选包，真实 DC 待验证。由 v5 隔离复制开发；生产顶层 skegs_top，容量和算法保持不变。

实际变更：M04 输出地址选择由通用 /384、%384 改为八条记录的精确范围译码；无新增延迟、吞吐变化或格式/舍入调整。DC 改为保留层级的普通中等优化映射，关闭全网连接遍历，保留 2ns 约束和强制完整报告。

提交命令与依赖见 DC_README.md；问题证据见 reports_v6/ISSUE_AUDIT.md；最终实测结论见 reports_v6/VALIDATION.md。SHA256SUMS 是当前包的文件校验清单。

本地验证（Python、numpy、Icarus、ModelSim）：生产编译 `python scripts/compile_local.py --mode asic-interface`；模块测试 `python M04/verification/run_selector.py`；系统回归 `python scripts/run_goldentest.py --design candidate-v6 --workers 2`；原始 Golden 比较 `python scripts/compare_original_v6.py`。使用 UTF-8 Python 模式。旧版 ModelSim 在中文目录下需要先用 subst 将本目录映射为未占用的 ASCII 盘符，并设置 SKEGS_ASCII_ROOT 指向该盘符；所有文件仍位于 v6 内。

profiles/asic_design.f 仅包含生产 RTL；profiles/local_sim.f 与 SRAM/verification 提供仿真替代。IP 是 v5 已有 SRAM 文件，未包含服务器商业 DB、标准单元库或许可证。verification/baseline_v3 为既有回归支持数据，不参与生产综合。
''',encoding='utf-8',newline='\n')
(r/'CHANGELOG.md').write_text('''# v6 变更

- 基线 v5 文件逐个 SHA-256 冻结，输出隔离。
- M04 精确消除输出选择器中的 32 位 /384、%384；所有合法输入行为和周期不变。
- DC 保留层级，普通 compile 中等映射/低面积优化；关闭全网遍历；标准生产入口消除遗留诊断配置影响。
- 每次独立输出，先保存映射检查点，完整报告和未映射检查后才产生完成标志。
- 新增双模拟器穷举 M04 选择测试，重新执行生产展开与既有 Golden，保留原始 Golden 误差核对。
- 未改 M05/M06 数值路径与 SRAM 容量，未声称解决全部内存问题。
''',encoding='utf-8',newline='\n')

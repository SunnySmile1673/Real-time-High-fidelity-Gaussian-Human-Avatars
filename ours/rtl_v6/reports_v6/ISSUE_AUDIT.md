# v6 问题审计与改动边界

基线仅为本地 SkeGS_RTL_final_v5；before/after 全文件 SHA-256 在本目录。

|位置|已确认结构及规模|推断和处理|代价/验证边界|
|---|---|---|---|
|M04/m04_geometry.v 输出 always 块，原第 27 行|unsigned rel[31:0] /384 和 %384；8 × 384 bit saved；batch_count <=8|改为 8 个常量区间比较与常量减法，9 bit 片内偏移。去掉该处通用除法/取模；不认定它是 OPT-1603 唯一根因|周期与协议不变；增加显式范围译码。实际面积/内存改善未测|
|M05/m05_pre.v:387–540、647–827|4096 bit buffer、5120 bit records；45 product、15 sum、60 bp、56 bt、96 block_disp；最多 60 路 basis 乘法操作数动态选取，已有 480×32 SRAM|宽选择和并行译码可能增加映射压力；当前保留数值运算和存储，先改变综合策略|不引入多周期功能风险；此风险尚未消除，真实 DC 仍需验证|
|M10/m10_dma.v:93–189；M10/m10_regions.v|并行身份、地址范围匹配及广播取消/复位；实际展开数组明细见 reports/storage_remaining.csv|保留小队列与并行控制表；本地统计不能当作已映射触发器数或高扇出网数|未将控制表盲目改 SRAM；高扇出实际网数待 DC|
|M06/m06_cluster.v:281 与 m06_banked_register_file.vh|每 cluster 480×32 有效工作位分配至 32 个 128×64 SRAM；4 cluster 共 61,440 有效 bit / 1,048,576 物理 bit，5.86%|按固定指令表重新检查同时读/写的不同逻辑字不能落入同一 bank，结果见 m06_bank_audit.json。维持银行布局和原调度；现有两种宏均不提供更小物理容量|无新增访问冲突或拍数代价；改小 bank 需增加寄存器/调度修改，本轮不以面积优化冒综合风险|
|scripts/dc/run_synth.tcl|v5 compile_ultra 允许自动解组；逐个 net/all_connected 遍历连接|改为 compile -map_effort medium -area_effort low，set_ungroup 禁止层级解组；关闭生产流程全网连接遍历|可能牺牲面积和时序优化；保留 2ns，报告所有违例；无法保证峰值内存下降|

v4 的 OPT-1603、12,810 高扇出网及 v5 的 synthetic/divider 失败位置均为用户提供历史证据，未从本机新日志独立复现。v5 进入 Pass 1 Mapping 证明有进展，Processing m05_pre 停留不等于死锁。LSF SWAP 不是实际磁盘换页量；其他挂载点 94% 使用率也不能直接解释本次内存分配失败。

本轮真实 DC 不可用。提交脚本记录 /usr/bin/time -v 的实际资源，不猜测 LSF 内存单位或高内存队列。标准单元和 SRAM DB 仍为外部依赖，不写入历史库目录。

综合命令依据：Synopsys《Design Compiler Optimization Reference Manual》C-2009.06 第 2-5 页列出了普通 compile 的 map_effort/area_effort 选项，并说明 medium 避免部分高 CPU 开销策略。本轮据此采用中等映射强度；这是降低优化开销的选择依据，不能据此量化本设计内存余量，也不代替 syn/202009 实机验证。[Synopsys 原始手册的大学归档](https://users.ece.utexas.edu/~mcdermot/vlsi1/VLSI2_SP_2017/synopsys/doc/Design_Compiler/dcorm.pdf)。

## 已确认的历史数值验收缺口

v5 冻结报告、DUT 捕获、原始 Golden 引用已重新核验哈希；13 项已完成用例中只有 6 项达到原始 Golden 的既有 2.5% 平均相对误差阈值。另 7 项失败，不能以同编码参考检查通过替代。v6 本轮状态和实测结果以 VALIDATION.md 为准；数值偏差的算法/量化根因尚未定位，不能简单归因于量化，也不能为通过而调整精度、阈值或样本。同一输入的 v5/v6 实际 DUT 输出对照用于判断是否继承，原始 Golden 误差仍独立报告。

## SRAM 冲突提示的补充核对

系统仿真中 M07 combine payload SRAM 的同地址读写提示也出现在冻结的 v5 日志中。实际 RTL 的 bp_data/bp_tag/bp_mask 路径为刚写入的记录前递，不能将提示本身当作错误或直接屏蔽模型的 X。新增 tb_combine_forwarding 使用连续输入和输出反压，保持原 SRAM 模型碰撞读值为 X，双工具均逐项校验 128 条 DUT 输出及阻塞稳定性通过，每切片 112 次真实冲突；原有稀疏/冲突/反压/取消恢复测试也通过。该定向验证不替代系统端到端数值验收。

# SkeGS_RTL_final_v6

状态：可提交候选包，真实 DC 待验证。系统功能/协议及编译 14/14 通过，原始 Golden 数值验收 7/14 通过；完整本地验收 FAIL，详见 reports_v6/VALIDATION.md。由 v5 隔离开发，生产顶层 skegs_top，容量和算法保持不变。

实际变更：M04 输出地址选择由通用 /384、%384 改为八条记录的精确范围译码；无新增延迟、吞吐变化或格式/舍入调整。DC 改为保留层级的普通中等优化映射，关闭全网连接遍历，保留 2ns 约束和强制完整报告。

提交命令与依赖见 DC_README.md；问题证据见 reports_v6/ISSUE_AUDIT.md；最终实测结论见 reports_v6/VALIDATION.md。SHA256SUMS 是当前包的文件校验清单。

本地验证（Python、numpy、Icarus、ModelSim）：生产编译 `python scripts/compile_local.py --mode asic-interface`；模块测试 `python M04/verification/run_selector.py`；系统验收 `python scripts/verify_v6.py --workers 2`（同时运行原始 Golden 比较，未通过时返回非零；既有同编码参考检查仅作补充）。使用 UTF-8 Python 模式。旧版 ModelSim 在中文目录下需要先用 subst 将本目录映射为未占用的 ASCII 盘符，并设置 SKEGS_ASCII_ROOT 指向该盘符；所有文件仍位于 v6 内。

profiles/asic_design.f 仅包含生产 RTL；profiles/local_sim.f 与 SRAM/verification 提供仿真替代。IP 是 v5 已有 SRAM 文件，未包含服务器商业 DB、标准单元库或许可证。verification/baseline_v3 为既有回归支持数据，不参与生产综合。

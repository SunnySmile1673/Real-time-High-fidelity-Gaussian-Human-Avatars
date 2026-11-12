# SkeGS v6 DC 候选包：真实 DC 待验证

解压后进入 SkeGS_RTL_final_v6，在已有 LSF 登录环境执行：

```csh
csh scripts/dc/submit_v6.csh
```

统一生产入口为 `0412DGStop_syn_v6_sram.tcl`。脚本以 centos8 队列、1 核提交；作业内加载 syn/202009。没有指定未经确认的内存申请。默认真实完整 skegs_top、生产参数、2 ns、关闭时钟门控。终端遗留诊断顶层/样本参数/配置不会改变标准入口。

外部依赖：DC 2020.09 及许可证；`$HOME/libs/tcbn28hpcplusbwp7t35p140tt0p9v25c.db`；SRAM DB 目录 `/projects/share/Shaoke_wang_SkeGS/v4/SkeGS_RTL_final_v4/build/sram_db/job_119246` 下的 `tsdn28hpcpuhdb128x64m4mwa_tt0p9v25c.db` 和 `tsdn28hpcpuhdb512x32m4mwa_tt0p9v25c.db`。启动检查可读性，无需修改路径，不会修改历史库。

LSF 输出在 `build/dc/lsf_<jobid>.log`，资源记录在 `build/dc/resources_*.txt`。用 `bjobs -l <jobid>` 查看状态，用 `tail -f build/dc/lsf_<jobid>.log` 查看进展。每次输出位于 `build/dc/skegs_top/<时间_PID>/`；不复用旧检查点。stages.log 记录阶段开始、结束、耗时、错误。

映射后先保存 mapped.ddc，再保存完整网表、SDC、SDF；随后生成总体/层级面积、总体/层级功耗、时序、约束违例、SRAM、引用和映射覆盖检查。FLOW_COMPLETE.txt 仅在这些步骤成功后生成；不能把 elaborated.ddc 或非空报告当作最终结果。报告内容检查还会核对设计名和关键字段；若工具版本导致格式检查拒绝，需保留报告人工审核，不可直接删检查后宣称成功。

功耗：TT / 0.9 V / 25 C，500 MHz，无代表性活动文件，使用工具默认/传播活动估算。SRAM DB 功耗模型覆盖未验证，必须检查报告和库模型；缺项应记录 unknown/missing，不能按零功耗理解。映射成功不代表 2ns 收敛，更不是 28nm 签核。

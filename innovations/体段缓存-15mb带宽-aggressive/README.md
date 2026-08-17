# 体段缓存 15MB 带宽约束实验索引

## 创新点设计思想

这个实验是在体段缓存的基础上再加一个更接近硬件系统的问题：如果每帧只有约 15MB 的片外带宽预算，激进缓存策略能不能通过调度把更新任务塞进预算里。它关心的不只是平均带宽低不低，还关心每一帧是否爆峰、任务队列是否积压、缓存命中是否稳定。通俗地说，这是把“缓存能省多少”推进到“在真实带宽上限下能不能跑稳”。

## 实验条件对照

| 实验条件 | 主要问题 | 实验方案 | 实验报告 | 实验产物 |
|---|---|---|---|---|
| cache_aggressive_15mb_scheduled | 在 15MB/帧预算下调度激进体段缓存更新 | [实验方案-给我看的.md](实验方案-给我看的.md)、[实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-体段缓存-15mb带宽-aggressive.md](实验报告-体段缓存-15mb带宽-aggressive.md) | [results/summary.csv](results/summary.csv)、[results/scheduler_summary.csv](results/scheduler_summary.csv)、[results/per_frame_bandwidth_cache_aggressive_15mb_scheduled.csv](results/per_frame_bandwidth_cache_aggressive_15mb_scheduled.csv) |
| scheduler simulation | 只看调度队列、任务延迟和预算压力 | [实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-体段缓存-15mb带宽-aggressive.md](实验报告-体段缓存-15mb带宽-aggressive.md) | [results/scheduler_trace.csv](results/scheduler_trace.csv)、[results/task_trace.csv](results/task_trace.csv)、[results/task_trace_render.csv](results/task_trace_render.csv) |
| 整理后论文图 | 把原始结果转换成论文图和统一 CSV | [代码/organize_15mb_experiment.py](代码/organize_15mb_experiment.py) | [实验报告-体段缓存-15mb带宽-aggressive.md](实验报告-体段缓存-15mb带宽-aggressive.md) | [整理结果/csv](整理结果/csv)、[整理结果/figures_paper_style](整理结果/figures_paper_style)、[整理结果/manifest.json](整理结果/manifest.json) |

## 文件夹内容说明

- [results](results)：原始实验输出，包含质量指标、带宽轨迹、调度摘要和任务轨迹。
- [figures](figures)：原始 bandwidth、queue 和代表帧对比图。
- [整理结果/csv](整理结果/csv)：整理后的详细 CSV，适合后续制表和复核。
- [整理结果/figures_paper_style](整理结果/figures_paper_style)：硬件论文风格图像，含 PNG/PDF/SVG。
- [代码/runtime_part_pose_cache_15mb.py](代码/runtime_part_pose_cache_15mb.py)：15MB 约束下的缓存运行逻辑。
- [代码/simulate_15mb_scheduler.py](代码/simulate_15mb_scheduler.py)：调度模拟脚本。
- [代码/run_15mb_scheduled_experiment.py](代码/run_15mb_scheduled_experiment.py)：端到端实验入口。

后续修改实验条件时，优先改带宽预算、任务优先级、每帧可执行任务数、缓存阈值和队列回退策略。

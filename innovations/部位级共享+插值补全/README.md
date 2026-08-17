# 部位级共享与插值补全实验索引

## 创新点设计思想

这个创新点把人体部位级共享和时间插值结合起来：部位之间有共享结构，时间上也不一定每帧都要完整更新。对于变化较平滑的部位，可以只在关键帧计算，再在中间帧插值补全；对于变化剧烈的部位，再提高更新频率。通俗地说，就是让不同身体部位按自己的运动节奏工作，快的多算，慢的少算，中间缺的用插值补回来。

## 实验条件对照

| 实验条件 | 主要问题 | 实验方案 | 实验报告 | 实验产物 |
|---|---|---|---|---|
| part_async | 部位异步更新与插值补全是否能降低平均带宽 | [实验方案-给我看的.md](实验方案-给我看的.md)、[实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-部位级共享插值补全.md](实验报告-部位级共享插值补全.md) | [results/part_async_summary.csv](results/part_async_summary.csv)、[results/part_async_per_frame.csv](results/part_async_per_frame.csv)、[results/bandwidth_trace.csv](results/bandwidth_trace.csv) |
| keyframe schedule | 检查关键帧和各部位更新计划 | [实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-部位级共享插值补全.md](实验报告-部位级共享插值补全.md) | [results/keyframe_schedule.json](results/keyframe_schedule.json)、[results/part_counts.json](results/part_counts.json) |
| staggered prefetch | 在异步更新基础上增加错峰预取，降低带宽峰值 | [补充实验-错峰预取调度.md](补充实验-错峰预取调度.md) | [补充实验-错峰预取调度.md](补充实验-错峰预取调度.md) | [results/staggered_prefetch_summary.csv](results/staggered_prefetch_summary.csv)、[results/staggered_bandwidth_trace.csv](results/staggered_bandwidth_trace.csv)、[figures/staggered_bandwidth_curve.png](figures/staggered_bandwidth_curve.png) |

## 文件夹内容说明

- [results/part_async_summary.csv](results/part_async_summary.csv)：部位异步与插值补全的总结果。
- [results/part_async_per_frame.csv](results/part_async_per_frame.csv)：逐帧指标。
- [results/bandwidth_trace.csv](results/bandwidth_trace.csv)：原始带宽轨迹。
- [results/staggered_bandwidth_trace.csv](results/staggered_bandwidth_trace.csv)：错峰预取后的带宽轨迹。
- [figures](figures)：带宽曲线和代表帧对比图。
- [代码/part_async_inference.py](代码/part_async_inference.py)：部位异步推理逻辑。
- [代码/run_part_async_experiment.py](代码/run_part_async_experiment.py)：主实验入口。
- [代码/run_staggered_prefetch_experiment.py](代码/run_staggered_prefetch_experiment.py)：错峰预取实验入口。

后续继续实验时，优先改部位划分、关键帧间隔、插值方式、预取窗口和带宽峰值约束。

# 体段缓存实验索引

## 创新点设计思想

体段缓存把人体按部位拆开看：并不是每一帧、每个身体部位都发生同样剧烈的变化。对于变化较慢的部位，可以复用上一些帧的结果，只在动作变化明显时重新计算或重新传输。通俗地说，它不是让整个人每帧都“全量刷新”，而是让头、躯干、手臂、腿等部位按自己的变化节奏更新，从而降低平均带宽。

## 实验条件对照

| 实验条件 | 主要问题 | 实验方案 | 实验报告 | 实验产物 |
|---|---|---|---|---|
| baseline | 不启用体段缓存，作为画质和带宽基线 | [实验方案-给我看的.md](实验方案-给我看的.md)、[实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-体段缓存-120k.md](实验报告-体段缓存-120k.md) | [results/per_image_metrics_baseline.csv](results/per_image_metrics_baseline.csv)、[results/per_frame_bandwidth_baseline.csv](results/per_frame_bandwidth_baseline.csv)、[results/cache_trace_baseline.csv](results/cache_trace_baseline.csv) |
| cache_safe | 保守缓存，尽量少牺牲画质 | [实验方案-给我看的.md](实验方案-给我看的.md) | [实验报告-体段缓存-120k.md](实验报告-体段缓存-120k.md) | [results/per_image_metrics_cache_safe.csv](results/per_image_metrics_cache_safe.csv)、[results/per_frame_bandwidth_cache_safe.csv](results/per_frame_bandwidth_cache_safe.csv)、[results/cache_trace_cache_safe.csv](results/cache_trace_cache_safe.csv) |
| cache_medium | 中等缓存，平衡质量和带宽 | [实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-体段缓存-120k.md](实验报告-体段缓存-120k.md) | [results/per_image_metrics_cache_medium.csv](results/per_image_metrics_cache_medium.csv)、[results/per_frame_bandwidth_cache_medium.csv](results/per_frame_bandwidth_cache_medium.csv)、[results/cache_trace_cache_medium.csv](results/cache_trace_cache_medium.csv) |
| cache_aggressive | 激进缓存，优先压低带宽 | [实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-体段缓存-120k.md](实验报告-体段缓存-120k.md) | [results/per_image_metrics_cache_aggressive.csv](results/per_image_metrics_cache_aggressive.csv)、[results/per_frame_bandwidth_cache_aggressive.csv](results/per_frame_bandwidth_cache_aggressive.csv)、[results/cache_trace_cache_aggressive.csv](results/cache_trace_cache_aggressive.csv) |

## 文件夹内容说明

- [results/summary.csv](results/summary.csv) 和 [results/summary.json](results/summary.json)：四种条件的汇总结果。
- [results](results)：保存逐图像质量、逐帧带宽和缓存命中轨迹。
- [figures](figures)：保存代表帧渲染对比图。
- [代码/runtime_part_pose_cache.py](代码/runtime_part_pose_cache.py)：体段缓存运行逻辑。
- [代码/run_runtime_part_pose_cache_experiment.py](代码/run_runtime_part_pose_cache_experiment.py)：实验入口脚本。

后续继续实验时，重点修改缓存阈值、部位划分、关键帧间隔和 safe/medium/aggressive 三档策略。

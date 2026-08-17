# 大小 MLP 实验索引

## 创新点设计思想

原始 MMLP Human 中大量 anchor 使用各自独立的大 MLP，参数量和逐帧权重读取量都很高。大小 MLP 的思路是把人体划分为少数几个大部位，每个部位使用一个较大的共享 MLP，再给每个 anchor 配一个很小的 adapter 表达局部差异。通俗地说，就是把 300 个“完整小专家”改成“几个部位老师加很多轻量学生”，目标是在画质可接受的前提下显著减少权重体积和带宽。

## 实验条件对照

| 实验条件 | 主要问题 | 实验方案 | 实验报告 | 实验产物 |
|---|---|---|---|---|
| baseline | 原始大 MLP 基线，用于比较质量和资源 | [实验方案-给我看的.md](实验方案-给我看的.md)、[实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-大小MLP-120k.md](实验报告-大小MLP-120k.md)、[SmallMLP_Experiment_Report.md](SmallMLP_Experiment_Report.md) | [results/per_image_metrics_baseline.csv](results/per_image_metrics_baseline.csv)、[results/small_mlp_resource_summary.csv](results/small_mlp_resource_summary.csv) |
| smallmlp_safe | 保守压缩，优先保画质 | [实验方案-给我看的.md](实验方案-给我看的.md) | [实验报告-大小MLP-120k.md](实验报告-大小MLP-120k.md) | [results/per_image_metrics_smallmlp_safe.csv](results/per_image_metrics_smallmlp_safe.csv)、[results/smallmlp_safe_train_history.json](results/smallmlp_safe_train_history.json) |
| smallmlp_medium | 中等压缩，平衡参数和质量 | [实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-大小MLP-120k.md](实验报告-大小MLP-120k.md) | [results/per_image_metrics_smallmlp_medium.csv](results/per_image_metrics_smallmlp_medium.csv)、[results/smallmlp_medium_train_history.json](results/smallmlp_medium_train_history.json) |
| smallmlp_aggressive | 激进压缩，尽量降低权重体积 | [改进实验方案-给我看的.md](改进实验方案-给我看的.md)、[改进实验方案-给Codex看的.md](改进实验方案-给Codex看的.md) | [实验报告-大小MLP创新点总结.md](实验报告-大小MLP创新点总结.md) | [results/per_image_metrics_smallmlp_aggressive.csv](results/per_image_metrics_smallmlp_aggressive.csv)、[results/smallmlp_aggressive_train_history.json](results/smallmlp_aggressive_train_history.json) |

## 文件夹内容说明

- [results/small_mlp_summary.json](results/small_mlp_summary.json)：全部实验条件的总摘要。
- [results/small_mlp_render_metrics.csv](results/small_mlp_render_metrics.csv)：渲染质量汇总。
- [results/small_mlp_coeff_metrics.csv](results/small_mlp_coeff_metrics.csv)：MLP 输出系数误差。
- [results/small_mlp_resource_summary.csv](results/small_mlp_resource_summary.csv)：参数量、权重体积和理论带宽统计。
- [results/anchor_part_counts.json](results/anchor_part_counts.json)：anchor 到人体部位的划分统计。
- [figures](figures)：代表帧渲染对比图。
- [代码/small_mlp_experiment.py](代码/small_mlp_experiment.py)：主实验脚本。
- [source_model_files/config.yaml](source_model_files/config.yaml)：对应模型配置备份。

后续继续实验时，优先修改大部位数量、adapter 宽度、safe/medium/aggressive 的网络宽度和训练轮数。

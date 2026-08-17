# 码本实验索引

## 创新点设计思想

码本压缩的想法是：MLP 或高斯属性中有些输出模式会反复出现，不一定每个位置都保存完整连续值。可以先学习一组常用“模板”或“字典项”，每个位置只保存索引和少量系数。通俗地说，就是把大量细碎参数改成“查表 + 小修正”，目标是降低存储和带宽，同时尽量不明显破坏颜色、透明度和尺度等渲染属性。

## 实验条件对照

| 实验条件 | 主要问题 | 实验方案 | 实验报告 | 实验产物 |
|---|---|---|---|---|
| baseline | 不使用码本，作为画质和 basis 体积基线 | [实验方案-给我看的.md](实验方案-给我看的.md)、[实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-Stage5码本压缩-120k.md](实验报告-Stage5码本压缩-120k.md) | [results/per_image_metrics_baseline.csv](results/per_image_metrics_baseline.csv)、[results/basis_size_baseline.json](results/basis_size_baseline.json)、[results/basis_size_baseline.md](results/basis_size_baseline.md) |
| sh_only | 只对球谐颜色相关参数使用码本 | [实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-Stage5码本压缩-120k.md](实验报告-Stage5码本压缩-120k.md) | [results/per_image_metrics_sh_only.csv](results/per_image_metrics_sh_only.csv)、[results/codebook_stats.csv](results/codebook_stats.csv) |
| sh_opacity | 对球谐颜色和透明度使用码本 | [实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-Stage5码本压缩-120k.md](实验报告-Stage5码本压缩-120k.md) | [results/per_image_metrics_sh_opacity.csv](results/per_image_metrics_sh_opacity.csv)、[results/render_metrics_codebook.csv](results/render_metrics_codebook.csv) |
| sh_opacity_scaling | 对球谐颜色、透明度和尺度使用码本 | [实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-Stage5码本压缩-120k.md](实验报告-Stage5码本压缩-120k.md) | [results/per_image_metrics_sh_opacity_scaling.csv](results/per_image_metrics_sh_opacity_scaling.csv)、[results/codebook_stats.json](results/codebook_stats.json) |

## 文件夹内容说明

- [results/render_metrics_codebook.csv](results/render_metrics_codebook.csv)：不同码本条件的渲染质量汇总。
- [results/codebook_stats.csv](results/codebook_stats.csv)：码本大小、索引开销和压缩相关统计。
- [figures](figures)：代表帧对比图。
- [代码/codebook_experiment_tools.py](代码/codebook_experiment_tools.py)：码本构建和评估工具函数。
- [代码/run_codebook_experiment.py](代码/run_codebook_experiment.py)：主实验入口。
- [代码/make_codebook_comparison_figure.py](代码/make_codebook_comparison_figure.py)：对比图生成脚本。

后续继续实验时，优先修改码本大小、量化对象、索引位宽和是否保留残差补偿。

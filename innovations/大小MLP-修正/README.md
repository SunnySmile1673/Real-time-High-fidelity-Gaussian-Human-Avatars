# 大小 MLP 修正实验索引

## 创新点设计思想

大小 MLP 修正实验延续“少数部位级大 MLP + 多个 anchor 小 adapter”的思路，但把验证方式做得更严格。早期实验更多是在已有 teacher 和有限测试片段上验证压缩效果，修正版则重点检查泛化：换成 white jacket man 12w teacher、固定相机、不同训练帧采样方式、heldout 动作和 full-GT 设置。通俗地说，这一组实验不是重新发明大小 MLP，而是在追问“这个压缩方案离开训练帧以后还稳不稳，能不能作为论文主结果”。

## 实验总览

| 实验条件 | 实验目的 | 实验报告 | 实验产物文件夹 |
|---|---|---|---|
| 早期 v2 / old teacher | 最早一版泛化验证，保留作历史对照 | [改进实验方案-给我看的.md](改进实验方案-给我看的.md)、[改进实验方案-给Codex看的.md](改进实验方案-给Codex看的.md) | [实验报告-大小MLP泛化验证-v2.md](实验报告-大小MLP泛化验证-v2.md) | [results_generalization_v2](results_generalization_v2)、[renders_generalization_v2](renders_generalization_v2)、[figures](figures)、[整理结果](整理结果) |
| fullgt 旧模型重跑 | 使用旧 teacher 的 full-GT 版本，作为修正过程中的过渡对照 | [实验报告-大小MLP泛化验证-v2-fullgt.md](实验报告-大小MLP泛化验证-v2-fullgt.md) | [fullgt_rerun](fullgt_rerun) |
| white jacket 严格 0-899 蒸馏 | 使用新训练的 white jacket man 12w teacher，只用 `0-899` 连续帧蒸馏，测试后续动作泛化 | [实验报告-大小MLP泛化验证-v2-white-jacket-fullgt.md](实验报告-大小MLP泛化验证-v2-white-jacket-fullgt.md) | [white_jacket_fullgt_rerun](white_jacket_fullgt_rerun) |
| white jacket 全序列每 3 帧取 1 帧 | 全序列 `0,3,6,...,3108` 片外蒸馏，验证连续序列稀疏采样对质量的收益 | [实验报告-大小MLP泛化验证-v2-white-jacket-stride3.md](实验报告-大小MLP泛化验证-v2-white-jacket-stride3.md) | [white_jacket_stride3_rerun](white_jacket_stride3_rerun) |
| white jacket 前 2000 帧每 2 帧取 1 帧外推 | 用 `0-1998` 偶数帧蒸馏，测试 `2000` 之后的外推片段 | [实验报告-大小MLP泛化验证-v2-white-jacket-first2000-stride2-extrap.md](实验报告-大小MLP泛化验证-v2-white-jacket-first2000-stride2-extrap.md) | [white_jacket_first2000_stride2_extrap](white_jacket_first2000_stride2_extrap) |
| white jacket paper 配置固定相机 | 最终对齐当前主模型训练配置：蒸馏 `0-1900`，测试 `cam00` 的 `0-499`，主模型为服务器 12w white jacket checkpoint | [实验报告-大小MLP-paper配置固定相机验证-white-jacket-120k.md](实验报告-大小MLP-paper配置固定相机验证-white-jacket-120k.md) | [white_jacket_paper_config_cam00](white_jacket_paper_config_cam00) |
| heldout 无 GT 渲染一致性 | 在没有真实 GT 的 heldout 动作上，用 teacher/student 渲染一致性补充观察 | [改进实验方案-给Codex看的.md](改进实验方案-给Codex看的.md) | [补充报告-大小MLP-heldout无GT渲染一致性.md](补充报告-大小MLP-heldout无GT渲染一致性.md) | [figures](figures) 中 `reference_comparison_*` 图 |

## 最终推荐实验

当前最适合写入论文主结果的是 `white_jacket_paper_config_cam00`：

- teacher：服务器现有 `white_jacket_man_full/chkpnt120000.pth`
- 蒸馏训练帧：`0-1900`，共 `1901` 帧，与当前主模型训练集一致
- 测试集：`paper_test_cam00`，即固定相机 `cam00` 的 `0-499` 帧，共 `500` 帧
- 结论：`safe` 平均 PSNR 下降 `0.4842 dB`，`medium` 平均 PSNR 下降 `0.8356 dB`

关键文件：

- 汇总 CSV：[white_jacket_paper_config_cam00/results_generalization_v2/render_metrics_summary.csv](white_jacket_paper_config_cam00/results_generalization_v2/render_metrics_summary.csv)
- 资源 CSV：[white_jacket_paper_config_cam00/results_generalization_v2/resource_summary.csv](white_jacket_paper_config_cam00/results_generalization_v2/resource_summary.csv)
- 系数误差 CSV：[white_jacket_paper_config_cam00/results_generalization_v2/coeff_metrics_summary.csv](white_jacket_paper_config_cam00/results_generalization_v2/coeff_metrics_summary.csv)
- 时间连续性 CSV：[white_jacket_paper_config_cam00/results_generalization_v2/temporal_metrics_summary.csv](white_jacket_paper_config_cam00/results_generalization_v2/temporal_metrics_summary.csv)
- 论文风格图表：[white_jacket_paper_config_cam00/整理结果/figures_paper_style](white_jacket_paper_config_cam00/整理结果/figures_paper_style)
- 渲染对比图：[white_jacket_paper_config_cam00/figures/comparison_paper_test_cam00_00000311.png](white_jacket_paper_config_cam00/figures/comparison_paper_test_cam00_00000311.png)
- 完整渲染产物：[white_jacket_paper_config_cam00/renders_generalization_v2](white_jacket_paper_config_cam00/renders_generalization_v2)
- 实验代码备份：[white_jacket_paper_config_cam00/代码](white_jacket_paper_config_cam00/代码)

## 目录说明

- [代码](代码)：本地保存的实验脚本与辅助整理脚本，均为非破坏性新增文件。
- [代码/white_jacket_man_training_README.md](代码/white_jacket_man_training_README.md)：white jacket teacher 训练与数据准备说明。
- `*/results_generalization_v2`：每轮实验的 CSV、JSON、逐帧指标和训练历史。
- `*/renders_generalization_v2`：每轮实验的 baseline 和大小 MLP 渲染图。
- `*/figures`：每轮实验挑选的代表性渲染对比图。
- `*/整理结果`：每轮实验整理后的 CSV 和论文风格图表。

## 注意事项

- 带宽指标指的是“MLP 权重若按帧流式读取时的理论权重带宽”，不是完整渲染系统的端到端片外带宽。
- 最终固定相机实验没有使用完整 3000 帧做蒸馏，而是严格使用当前 teacher 主模型训练配置对应的 `0-1900` 帧。
- 早期实验和外推实验适合放在消融或补充分析中，最终主表建议优先使用 `white_jacket_paper_config_cam00`。
- `fullgt_rerun/`、`white_jacket_*`、`results_generalization_v2/` 和 `renders_generalization_v2/` 属于本地全量运行归档，体量较大，默认不进入 Git；公开仓库主要保留外层报告、代码、整理结果和代表性图。

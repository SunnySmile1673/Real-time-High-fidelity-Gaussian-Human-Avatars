# 颜色压缩实验

本目录保存颜色表示压缩实验，用于评估颜色 LUT、SH 简化或其他颜色参数压缩方式对存储、访存和渲染质量的影响。

## 内容说明

- `实验报告-颜色压缩.md`：颜色压缩实验报告。
- `color_compression_experiment.py`：早期或根目录实验入口。
- `代码/`：整理后的实验代码。
- `config_color_eval.yaml`：颜色压缩评估配置。
- `results/`：颜色指标、参数统计、profile 和逐帧指标。
- `figures/`：代表性对比图。
- `white_jacket_man/`：white-jacket-man 数据上的复现实验材料。

## 不提交内容

`torch_extensions/` 和 `renders/` 属于本地编译/完整输出目录，已通过 `.gitignore` 排除。若需要复现实验，应在本地重新编译扩展并生成完整渲染结果。


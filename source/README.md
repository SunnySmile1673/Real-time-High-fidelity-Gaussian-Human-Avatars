# Source 源代码目录

本目录用于保存项目主线源代码。当前主项目位于：

```text
source/mmlphuman-master/
```

`mmlphuman-master/` 中包含训练、测试、渲染、场景表示、配置文件和工具代码。该目录尽量保持为项目主线代码，便于和创新点实验代码区分。

## 主要入口

- `mmlphuman-master/train.py`：训练入口。
- `mmlphuman-master/test.py`：测试或评估入口。
- `mmlphuman-master/visualize.py`：可视化相关入口。
- `mmlphuman-master/config/`：配置文件。
- `mmlphuman-master/scene/`：场景和高斯表示相关代码。
- `mmlphuman-master/utils/`：通用工具函数。
- `mmlphuman-master/experiments/`：实验相关代码。

## 与创新点实验代码的关系

创新点实验的独立材料统一整理在仓库根目录的 `innovations/` 下。若某个创新点需要直接嵌入项目源代码运行，建议放在：

```text
source/mmlphuman-master/experiments/innovation/
```

并在对应子目录中保留说明文件，明确标注该部分为实验代码，不属于原始主线实现。

## 本地依赖文件

以下文件通常需要用户在本地自行准备，不应提交到 GitHub：

- SMPL / SMPL-X 模型文件。
- 训练 checkpoint。
- PyTorch 下载缓存。
- 数据集和大体积临时结果。

这些内容已在仓库根目录 `.gitignore` 中排除。

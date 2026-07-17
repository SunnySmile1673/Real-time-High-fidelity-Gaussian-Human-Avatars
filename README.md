# Avatar 人体渲染与创新实验整理仓库

本仓库用于整理基于 MMLP Human / Gaussian Avatar 相关方法的人体渲染项目代码、创新点实验方案、实验报告、硬件数据流分析与调研资料。

仓库目标不是直接保存所有训练产物，而是保存可以复现和理解实验过程的关键材料：源代码、实验脚本、方案、报告、指标表格和代表性结果图。模型 checkpoint、SMPL-X 模型文件、PyTorch 缓存和大体积临时文件不纳入 Git 管理。

## 目录结构

```text
.
├── source/             # 项目源代码入口
├── innovations/        # 创新点实验方案、报告、结果和实验代码
├── hardware docs/      # 硬件相关分析、数据流图和报告
├── search docs/        # 调研资料和外部参考文档
├── .gitignore          # 防止大文件、缓存、模型权重误提交
└── README.md           # 仓库总说明
```

## 各目录说明

- `source/`：保存主项目源代码。当前主要代码位于 `source/mmlphuman-master/`。
- `innovations/`：保存各个创新点实验，包括实验方案、执行版说明、结果表格、可视化图片和独立实验代码。
- `hardware docs/`：保存面向硬件实现或硬件映射的数据流、管线、压力分析等资料。
- `search docs/`：保存调研过程中使用的参考文档。

## 不上传的内容

以下内容不适合直接提交到 GitHub：

- 训练 checkpoint：如 `.pth`、`.pt`、`.ckpt`。
- SMPL / SMPL-X 模型文件和压缩包。
- PyTorch 自动下载缓存：如 `.torch/`。
- 临时网格、缓存、日志和试运行目录。
- 其他大体积压缩包或生成文件。

如需复现实验，应在本地按说明准备这些文件，并保持路径与实验脚本中的配置一致。

## 推荐使用方式

1. 阅读 `source/README.md` 了解源代码组织方式。
2. 阅读 `innovations/README.md` 了解创新点实验的分类和材料位置。
3. 根据具体实验目录中的方案文档准备环境、数据和 checkpoint。
4. 在本地运行对应实验脚本，生成结果后再将轻量级指标表格和代表性图片整理回仓库。

## GitHub 提交前检查

提交前建议执行：

```powershell
git status --short
```

确认待提交列表中没有以下内容：

- `.torch/`
- `smpl_model/`
- `models_smplx_v1_1.zip`
- `.pth`、`.pt`、`.ckpt`
- 大体积临时文件和压缩包

如果发现这些文件进入待提交列表，先检查 `.gitignore` 是否覆盖到了对应路径。


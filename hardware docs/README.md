# Hardware Docs 硬件相关文档

本目录用于保存人体渲染项目面向硬件实现、硬件映射或硬件加速分析的资料。

当前内容包括：

- `pose_render_hardware_pipeline.pdf`：姿态驱动渲染硬件管线相关文档。
- `Pose-render 3D Gaussian Avatar 硬件加速器 Pipeline v1 v1.pdf`：面向硬件加速器的 pipeline 文档。
- `Pose-render_Gaussian_Avatar_Dataflow_Architecture_v1.pdf`：数据流架构说明。
- `Pose-render_Gaussian_Avatar_Dataflow_Architecture_v1_latex.tex`：数据流架构文档的 LaTeX 源文件。
- `可变K值乘加器阵列设计说明_v1.md`：可变 K 乘加器阵列设计说明。
- `可变K乘加器阵列_创新点计算结果_v1.csv`：可变 K 阵列相关计算结果。
- `MLP稀疏性检验/`：大小 MLP 稀疏性、隐藏层复用、Morton 顺序复用等检验脚本和结果。
- `dataflow-report/`：数据流分析报告及其相关资源。

## 使用说明

这些资料主要用于理解算法流程如何映射到硬件执行路径，包括数据搬运、模块划分、带宽压力和流水线组织等问题。

如果后续继续补充硬件实验或硬件估算，建议按以下方式整理：

```text
hardware docs/
├── README.md
├── dataflow-report/
├── MLP稀疏性检验/
├── pipeline-design/
├── multiplier-array/
└── figures/
```

其中，轻量级图表、Markdown 报告、LaTeX 源文件、PDF 和 CSV 可以提交；LaTeX 辅助文件、临时日志、编译缓存和大体积仿真输出不建议提交。

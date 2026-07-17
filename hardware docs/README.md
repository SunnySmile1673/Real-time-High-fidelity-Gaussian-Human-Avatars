# Hardware Docs 硬件相关文档

本目录用于保存人体渲染项目面向硬件实现、硬件映射或硬件加速分析的资料。

当前内容包括：

- `pose_render_hardware_pipeline.pdf`：姿态驱动渲染硬件管线相关文档。
- `dataflow-report/`：数据流分析报告及其相关资源。

## 使用说明

这些资料主要用于理解算法流程如何映射到硬件执行路径，包括数据搬运、模块划分、带宽压力和流水线组织等问题。

如果后续继续补充硬件实验或硬件估算，建议按以下方式整理：

```text
hardware docs/
├── README.md
├── dataflow-report/
├── bandwidth-analysis/
├── pipeline-design/
└── figures/
```

其中，轻量级图表、Markdown 报告和 PDF 可以提交；大体积仿真输出、临时日志和生成缓存不建议提交。


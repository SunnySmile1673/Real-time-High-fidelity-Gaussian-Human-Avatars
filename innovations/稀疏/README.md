# 稀疏实验索引

## 创新点设计思想

稀疏实验的核心是减少没有必要参与渲染的高斯点或中间结果。原始流程为了保证质量会处理大量候选高斯，但其中一部分透明度很低、贡献很小，或者后续才被筛掉。这个创新点比较“后置筛选”和“前置透明度筛选”：前者更接近保守基线，后者希望更早地少算一些内容。通俗地说，就是把“算完再扔”尽量改成“明显没用的先别算”。

## 实验条件对照

| 实验条件 | 主要问题 | 实验方案 | 实验报告 | 实验产物 |
|---|---|---|---|---|
| 常规后置筛选 | 在较保守位置做筛选，观察能节省多少 | [常规后置筛选-给我看的实验方案.md](常规后置筛选-给我看的实验方案.md)、[常规后置筛选-给Codex看的实验方案.md](常规后置筛选-给Codex看的实验方案.md) | [稀疏实验报告-120k.md](稀疏实验报告-120k.md) | [results/sparse_summary_metrics.csv](results/sparse_summary_metrics.csv)、[results/sparse_per_frame_metrics.csv](results/sparse_per_frame_metrics.csv) |
| 前置透明度筛选 | 在更早阶段按透明度过滤，测试算力节省和画质风险 | [前置透明度筛选-给我看的实验方案.md](前置透明度筛选-给我看的实验方案.md)、[前置透明度筛选-给Codex看的实验方案.md](前置透明度筛选-给Codex看的实验方案.md) | [稀疏实验报告-120k.md](稀疏实验报告-120k.md) | [results/sparse_summary_metrics.json](results/sparse_summary_metrics.json)、[figures](figures) |

## 文件夹内容说明

- [results/sparse_summary_metrics.csv](results/sparse_summary_metrics.csv)：不同稀疏条件的总体指标。
- [results/sparse_per_frame_metrics.csv](results/sparse_per_frame_metrics.csv)：逐帧质量和稀疏统计。
- [figures](figures)：代表帧可视化对比图。
- [代码/run_sparse_experiment.py](代码/run_sparse_experiment.py)：主实验脚本。

后续继续实验时，优先改透明度阈值、筛选发生阶段、是否按 tile/部位自适应阈值，以及被过滤高斯的恢复策略。

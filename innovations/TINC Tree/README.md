# TINC Tree 实验索引

## 创新点设计思想

TINC Tree 的核心想法是：原始系统里有很多独立 MLP，每个 MLP 都要各自保存和读取参数，硬件上会形成很大的权重访问压力。这个创新点把语义或空间上相近的 MLP 组织成树状共享结构，让一组相近部位共用代表 MLP 或共享层，只在必要位置保留少量差异。通俗地说，就是把“每个点都单独算一套网络”改成“相似的点先借用同一个大方向，再用少量补偿修正”，以换取更低的模型存储和带宽。

## 实验条件对照

| 实验条件 | 主要问题 | 实验方案 | 实验报告 | 实验产物 |
|---|---|---|---|---|
| 语义分层共享 MLP | 验证按人体语义层级共享 MLP 是否能压低权重规模并保持渲染质量 | [语义分层共享MLP实验方案_Codex执行版.md](语义分层共享MLP实验方案_Codex执行版.md)、[语义分层共享MLP实验方案.html](语义分层共享MLP实验方案.html) | [代表MLP语义分层共享推理实验报告.md](代表MLP语义分层共享推理实验报告.md) | 根目录下的 [实验结果图.png](实验结果图.png) |
| 代表 MLP 共享推理 | 进一步测试代表 MLP 替代多个原始 MLP 的效果 | [代表MLP语义分层共享推理测试方案_Codex执行版.md](代表MLP语义分层共享推理测试方案_Codex执行版.md)、[代表MLP语义分层共享推理测试方案.html](代表MLP语义分层共享推理测试方案.html) | [代表MLP语义分层共享推理实验报告.md](代表MLP语义分层共享推理实验报告.md) | 根目录下的 [实验结果图.png](实验结果图.png) |
| 代表 MLP 选取策略：mean / medoid / spatial | 比较不同代表 MLP 选择方式对画质和资源的影响 | [选取策略/代表MLP选取策略实验报告_Codex执行版.md](选取策略/代表MLP选取策略实验报告_Codex执行版.md) | [选取策略/实验报告-代表MLP选取策略-120k.md](选取策略/实验报告-代表MLP选取策略-120k.md)、[选取策略/代表MLP选取策略实验报告_人类阅读版.md](选取策略/代表MLP选取策略实验报告_人类阅读版.md) | [选取策略/results](选取策略/results)、[选取策略/figures](选取策略/figures) |
| 代表 MLP 选取强度：medium / aggressive | 比较中等共享和激进共享下的资源节省与质量损失 | [选取策略/代表MLP选取策略实验报告_Codex执行版.md](选取策略/代表MLP选取策略实验报告_Codex执行版.md) | [选取策略/实验报告-代表MLP选取策略-120k.md](选取策略/实验报告-代表MLP选取策略-120k.md) | [选取策略/results/selection_metrics.csv](选取策略/results/selection_metrics.csv)、[选取策略/results/selection_resources.csv](选取策略/results/selection_resources.csv) |

## 文件夹内容说明

- [选取策略/results](选取策略/results)：保存不同策略、不同压缩强度的逐图像指标、汇总指标和资源统计。
- [选取策略/figures](选取策略/figures)：保存代表帧可视化对比图，用来观察共享后是否出现明显画质退化。
- [选取策略/代码/representative_selection](选取策略/代码/representative_selection)：保存代表 MLP 选择、推理、评估和资源统计脚本。

后续若要继续做实验，优先改 [选取策略/代码/representative_selection/run_all_selection_tests.py](选取策略/代码/representative_selection/run_all_selection_tests.py) 中的策略集合、压缩强度和测试帧范围。

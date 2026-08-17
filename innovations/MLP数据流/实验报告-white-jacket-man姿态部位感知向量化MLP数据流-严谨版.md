# 实验报告：white jacket man 姿态-部位感知向量化 MLP 数据流（严谨版）

## 1. 实验对象与目标

本轮明确使用 white jacket man Gaussian 源模型 `/root/autodl-tmp/models/white_jacket_man_full/chkpnt120000.pth`，以及其配套 `smallmlp_medium` checkpoint `/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/results_generalization_v2/checkpoints/smallmlp_medium.pth`。本实验是硬件制作前的软件验证，不是 RTL/综合/功耗实测。

## 2. 方法

采用 `1+2+3`：16 lane×4 neuron 向量 ROM；anchor 按六个部位稳定重排；24,000 条静态 micro-op 驱动并按原 anchor id 写回。

## 3. Baseline 与消融

原 anchor 顺序有 238 次 part 切换，重排后 5 次，减少 97.90%。ROM layout 将事务从 16 个 INT8 word 规整为 64 个。消融证明 ROM、重排分别贡献连续性和 feature 复用，micro-op 只提供静态控制并产生表开销。

## 4. 功能等价

1000 帧输出 shape `[1000, 300, 30]`；FP32 MAE=0.000e+00、max abs=0.000e+00，通过。ROM pack/unpack 权重误差=0.000e+00。

## 5. 定点一致性

medium 规则：INT8 权重、INT12 激活/系数、INT32 偏置与累加器。100 帧原始 INT vs 向量化 INT 的 MAE=0.000e+00、max abs=0.000e+00，通过。FP32 vs INT MAE=0.068187，这是量化误差而非数据流误差。

## 6. 访存、周期和利用率

full 每帧读取 1,536,000 个物理 INT8 ROM 槽位（真实权重 1,516,800，W2 padding 19,200）；part feature 外部加载模型由 300 次降为 6 次。W1/W2 合计 24,000 theoretical cycles；总阵列槽位利用率 98.75%。这些可由软件模型证明，但不是实际 SRAM/ROM 面积或功耗。

## 7. 控制开销

24,000 条展开 micro-op：16B/op=375.0 KiB，32B/op=750.0 KiB，约占真实 adapter INT8 权重的 25.32%/50.63%。loop/per-anchor/part-level 压缩描述符估算 5544 B。

## 8. white jacket man 渲染验证

使用正确的 `white_jacket_man_full/chkpnt120000.pth` 渲染 4 帧。baseline small MLP 与 optimized 的 8-bit 结果逐像素完全一致；对比图见 `figures/`。首次渲染含 CUDA 扩展加载/预热，因此本轮计时不得用于速度结论。

## 9. 代价、风险与论文口径

关键收益：权重事务规整、part 切换降低、feature 可驻留。关键代价：W2 padding、writeback 表、micro-op 表与离线重新编译。可以写功能等价、访问规整和 98.75% 理论槽位利用率；不能写真实功耗/面积显著下降或端到端硬件 FPS 已提升。

## 10. Provenance

两个 checkpoint 的 SHA256、脚本、环境、运行命令与最终文件清单见 `results/provenance.json` 和 `results/output_manifest.json`。

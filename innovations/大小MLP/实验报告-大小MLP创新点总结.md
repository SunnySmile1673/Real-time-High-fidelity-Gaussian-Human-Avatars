# 大小 MLP 创新点实验报告

## 一、创新点介绍

### 1.1 原始方案是什么

在原始 MMLP-Human 中，场景被离散化为 300 个 anchor（锚点），每个 anchor 对应一个人体表面位置。为了让每个 anchor 都能根据人体姿态变化生成正确的 Gaussian 参数，原始方案为这 300 个 anchor 各自配备了一套完整的 MLP（多层感知机，一种小型神经网络）。这个 MLP 的结构是：

```
63（pose 输入） → 512 → 256 → 256 → 256 → 30（系数输出）
```

每一帧，系统输入当前的人体姿态（63 维 SMPL pose），300 个 MLP 分别独立运行一次前向推理，各自输出一个 30 维系数。这 30 维系数由两部分组成：15 维 Gaussian 属性 basis 系数和 15 维控制点位移 basis 系数。这些系数随后被用于生成每个 Gaussian 的颜色、透明度、位置偏移等渲染参数。

原始方案的问题是：**300 套完整大 MLP 意味着 91,017,000 个参数（约 9,100 万参数）**。在 FP16 精度下，每帧需读取约 **182.034 MB** 的 MLP 权重。在 60fps 目标帧率下，这对应约 **10,922 MB/s** 的等效带宽需求——这是一个远超当前移动端或边缘芯片带宽预算的数字。

### 1.2 新方案的核心思想

新方案的核心思想可以概括为：**把"每个 anchor 一个完整 MLP"拆成"部位共享的大 trunk + 每个 anchor 一个极小的 adapter"。**

具体来说：

- **6 个部位级大 MLP（part trunk）**：将人体分为 torso（躯干）、head_neck（头颈）、left_arm（左臂）、right_arm（右臂）、left_leg（左腿）、right_leg（右腿）六个部位。每个部位配备一个大 MLP，负责学习该部位所有 anchor 共享的"公共运动表达"。部位级大 MLP 接收 63 维 pose，输出一个公共的 feature 向量（如 128 维）。

- **300 个小 adapter**：每个 anchor 保留一个极小的 adapter，负责把这个公共 feature 转换为该 anchor 专属的 30 维系数。adapter 的参数量远小于原始 MLP（仅几千参数 vs 原始 MLP 的几十万参数）。

- **Residual / Part Head 结构**：部位公共 head 先输出一个"部位公共 30 维系数"，然后每个 anchor 的 adapter 输出一个"私人 Delta 修正"，最终系数 = 部位公共结果 + anchor 私人修正。这样既保证了大趋势由部位 trunk 决定，又允许每个 anchor 保留微调能力。

最终输出仍然是 300 × 30 的系数矩阵，后续的 Gaussian basis 展开和 gsplat 渲染接口完全不需要改变。

### 1.3 一个通俗的类比

想象一个学校有 300 个学生：

- **原始方案**：给每个学生配一套完整的教师团队（语文老师、数学老师、英语老师……），300 个学生就是 300 套教师团队。虽然教得好，但师资成本（= 权重读取）极高。

- **大小 MLP 方案**：同一个班级（= 身体部位，例如"躯干班"）共享一套教师团队（= 部位大 MLP）。每个学生只需要保留一个"私人辅导员"（= 小 adapter），帮自己把班级公共课程的内容转化成针对自己的学习笔记。公共知识由教师团队覆盖（大 trunk 学习），个体差异由私人辅导员弥补（小 adapter 微调）。

在这个类比中，"教师团队的人头费"就是 MLP 权重的读取带宽。少雇 294 套教师团队，带宽开销从 182 MB/帧骤降到个位数 MB/帧。

### 1.4 三档配置

实验设计了三种从小到大递进的配置，越往后参数量越小、带宽越低，但学习能力也相应减弱：

| 配置 | 部位 trunk 结构 | adapter 结构 |
|---|---|---|
| **safe**（保守） | 63 → 256 → 256 → 128 | 128 → 64 → 30 |
| **medium**（适中） | 63 → 192 → 128 | 128 → 32 → 30 |
| **aggressive**（激进） | 63 → 128 | 128 → 16 → 30 |

- safe 的 trunk 最深（3 隐藏层，128 维 feature）、adapter 最宽（64 维隐藏层），学习能力最强，画质最接近 baseline。
- medium 的 trunk 适中（2 隐藏层，128 维 feature）、adapter 适中（32 维隐藏层），在画质和压缩之间取得平衡。
- aggressive 的 trunk 最浅（1 隐藏层，128 维 feature）、adapter 最窄（16 维隐藏层），压缩率最高但画质下降最大。

---

## 二、创新点实验

### 2.1 实验目标

本次实验要回答三个问题：

1. 大小 MLP 结构是否能显著降低 MLP 权重读取带宽？
2. 降低带宽后，渲染质量是否仍接近 baseline？
3. safe、medium、aggressive 三档配置的性能与画质权衡如何？

需要特别说明的是，本轮实验是 **Stage A coefficient distillation + render evaluation**——即用教师 MLP（原始大 MLP）的输出系数作为训练目标，训练小 MLP 去拟合这些系数，然后渲染评估。这还不是完整的端到端重新训练（Stage B render finetune），因此报告中的画质数字应理解为"蒸馏拟合的上限"，而非最终渲染质量的绝对上限。

### 2.2 Baseline 设置

| 项目 | 说明 |
|---|---|
| Checkpoint | 12 万步 checkpoint（chkpnt120000.pth） |
| 数据集 | `/root/autodl-tmp/avatarrex_lbn1` |
| 训练帧 | 900 帧连续 pose |
| 评估帧 | 80 帧连续序列 |
| 训练轮次 | 300 epochs |
| 批大小 | 64 |
| 原始参数量 | 91,017,000（约 9,100 万） |
| 原始 FP32 权重 | 364.068 MB |
| 原始 FP16 权重 | 182.034 MB |
| 原始 INT8 权重 | 91.017 MB |
| Baseline PSNR | 29.5542 dB |
| Baseline SSIM | 0.980039 |
| LPIPS / FID | NaN（本轮环境未配置对应依赖，因此未统计） |

### 2.3 资源配置对比

以下数据来自 `results/small_mlp_resource_summary.csv`：

| 方法 | 参数量 | FP32 MB | FP16 MB | INT8 MB | 参数降低比例 | 60fps 下 FP16 等效带宽 |
|---|---|---|---:|---:|---:|---:|---:|
| baseline | 91,017,000 | 364.068 | 182.034 | 91.017 | — | 10,922 MB/s |
| smallmlp_safe | 3,775,452 | 15.102 | 7.551 | 3.775 | 95.85% | 453 MB/s |
| smallmlp_medium | 1,780,572 | 7.122 | 3.561 | 1.781 | 98.04% | 214 MB/s |
| smallmlp_aggressive | 844,572 | 3.378 | 1.689 | 0.845 | 99.07% | 101 MB/s |

从参数角度看，medium 配置将 9,100 万参数压缩至 178 万，降低 **98.04%**；从带宽角度看，FP16 权重读取从 182 MB/帧降至 3.56 MB/帧，在 60fps 下等效带宽从 10,922 MB/s 降至 214 MB/s——约 **51 倍**降低。

### 2.4 渲染质量与系数拟合误差

以下渲染质量数据来自 `results/small_mlp_render_metrics.csv`，系数误差来自 `results/small_mlp_coeff_metrics.csv`：

| 方法 | PSNR | SSIM | PSNR drop | SSIM drop | FPS | FP16 MB/frame | peak BW @60fps | coeff MSE | coeff MAE |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| baseline | 29.5542 | 0.980039 | — | — | 0.64 | 182.034 | 10,922 | 0.000000 | 0.000000 |
| smallmlp_safe | 29.4134 | 0.979787 | -0.1408 | -0.000252 | 0.64 | 7.551 | 453 | 0.013352 | 0.062151 |
| smallmlp_medium | 29.2591 | 0.979551 | -0.2952 | -0.000488 | 0.64 | 3.561 | 214 | 0.021470 | 0.073317 |
| smallmlp_aggressive | 28.6899 | 0.978720 | -0.8643 | -0.001319 | 0.64 | 1.689 | 101 | 0.063628 | 0.125790 |

值得注意的几点：

- **safe** 的 PSNR 仅下降 0.1408 dB，SSIM 仅下降 0.000252。对于大多数应用场景，这个画质损失几乎不可感知，但带宽已从 182 MB/帧降至 7.55 MB/帧（约 24 倍降低）。
- **medium** 的 PSNR 下降 0.2952 dB，SSIM 下降 0.000488。画质代价仍然很小，但带宽进一步压缩到 3.56 MB/帧，是推荐的主方案。
- **aggressive** 的 PSNR 下降 0.8643 dB，画质退化开始变得可感知，但带宽仅 1.69 MB/帧。适合作为极限压缩档或低带宽场景的备选方案。
- 三档配置的 Python FPS 几乎一致（约 0.64），说明在 Python 原型阶段，MLP 计算时间差异被数据加载、渲染等其他环节掩盖，并不是真正的硬件速度对比。

### 2.5 分部位系数拟合误差

来自 `results/small_mlp_coeff_metrics.csv` 的分部位 coefficient MSE：

| 部位 | smallmlp_safe | smallmlp_medium | smallmlp_aggressive |
|---|---:|---:|---:|
| torso（躯干） | 0.003106 | 0.004096 | 0.015461 |
| head_neck（头颈） | 0.062874 | 0.112925 | 0.266708 |
| left_arm（左臂） | 0.011220 | 0.021183 | 0.084662 |
| right_arm（右臂） | 0.013611 | 0.019934 | 0.077561 |
| left_leg（左腿） | 0.009277 | 0.011981 | 0.042366 |
| right_leg（右腿） | 0.007815 | 0.010058 | 0.035607 |

一个非常明显的规律是：**head_neck 的拟合误差在所有配置下都是最高的**。在 medium 配置中，head_neck 的 coeff MSE 为 0.112925，是 torso（0.004096）的约 28 倍。在 aggressive 配置中差距更大（0.266708 vs 0.015461，约 17 倍）。

这说明头颈部位的 anchor 对姿态变化的响应更复杂、更非线性，用部位公共 trunk + 小 adapter 的结构去拟合时，头颈的残余误差最大。**head_neck 是后续优化应优先关注的重点部位**——可以通过为该部位独立设计更大的 adapter、增加 trunk 隐藏层、或引入更精细的部位细分来改进。

> 注意：本轮实验的 LPIPS 和 FID 均记录为 NaN，因为服务器环境未安装 `lpips` 和 `fid` 依赖包。后续若需要更完整的感知质量评估（特别是因为 PSNR/SSIM 对局部纹理变化不敏感），建议安装补齐。

### 2.6 关于带宽模型的说明

本轮带宽统计使用的是"每帧完整读取大小 MLP 全部权重"的模型——即当前 avg、peak、p95 三者数值相同。这对应一个最简单的假设：每帧都从片外 DRAM 全量读取 MLP 权重。

实际硬件实现中，这些数值会进一步分化：

- **trunk 常驻 SRAM**：如果 6 个部位 trunk 的权重被常驻在片上 SRAM 中（因为它们被所有帧共享），那每帧只需要从片外读取 300 个 adapter 的权重——而每个 adapter 仅几千参数，片外带宽可以进一步大幅下降。
- **缓存与错峰预取**：如果对 adapter 权重也加入运行时缓存或错峰预取策略（如之前体段缓存实验探索的方向），平均带宽和峰值带宽之间的差距会进一步拉开。

因此，本轮的带宽数字应理解为"当前未优化版本的上限"，实际硬件部署后的收益可能远大于此。

---

## 三、产物展示

以下四张对比图展示了 baseline 与三种大小 MLP 配置在 4 个采样帧上的渲染效果（从左到右：GT、baseline、smallmlp_safe、smallmlp_medium、smallmlp_aggressive）：

![comparison_00000000](figures/comparison_00000000.png)

![comparison_00000020](figures/comparison_00000020.png)

![comparison_00000040](figures/comparison_00000040.png)

![comparison_00000060](figures/comparison_00000060.png)

从对比图中可以看出，safe 和 medium 的渲染结果在视觉上与 baseline 几乎无法区分，aggressive 则在一些局部细节上有轻微的模糊或错位。

---

## 四、结论

本次实验结论可以分三个层面概括：

**第一，压缩方向成立。** "部位公共 trunk + anchor 局部 adapter"的结构能够有效替代原始 300 个独立大 MLP。medium 配置将参数量从 9,100 万降至 178 万（降低 98.04%），FP16 权重读取从 182 MB/帧降至 3.56 MB/帧（约 51 倍降低），同时 PSNR 仅下降 0.295 dB、SSIM 仅下降 0.000488。这说明"公共表达 + 局部修正"的结构设计比直接代表 MLP 硬共享更合理——每个 anchor 的 adapter 虽然很小，但足以保留 anchor 之间的合理差异。

**第二，画质-带宽存在可调节的权衡。**
- **smallmlp_safe**（95.85% 参数降低）：画质最接近 baseline，但参数量比 medium 多约 200 万，带宽也高一倍。适合画质要求极严格的场景。
- **smallmlp_medium**（98.04% 参数降低）：画质和带宽之间最均衡，是推荐主方案。3.56 MB/帧的 FP16 权重读取量已经进入低功耗芯片的可行区间。
- **smallmlp_aggressive**（99.07% 参数降低）：带宽最低（1.69 MB/帧），但 PSNR 下降 0.864 dB，画质退化可感知。适合作为极限压缩档或带宽极受限场景的兜底方案。

**第三，head_neck 是当前方案的薄弱环节。** 该部位的系数拟合误差在所有配置中最高（medium 下 coeff MSE 为 0.112925，而 torso 仅为 0.004096），说明头颈的复杂运动模式难以被浅层 trunk + 微型 adapter 充分捕获。

---

## 五、下一步建议

1. **对 medium 配置做更长训练或 Stage B render finetune。** 本轮训练为 300 epoch 的系数蒸馏（Stage A），尚未进行端到端渲染损失微调（Stage B）。加入 render loss 监督（如 L1 + LPIPS）有可能在保持同等压缩率的前提下进一步提升画质。

2. **针对 head_neck 等高误差部位优化。** 可行的方向包括：为 head_neck 独立设计更宽的 adapter（如 64 维隐藏层）、增加 head_neck trunk 的层数、或将头部进一步细分为"头部"和"颈部"两个子部位。

3. **叠加 FP16 / INT8 量化。** 当前带宽数字基于 FP32 参数换算。如果直接使用 FP16 推理，medium 的权重读取将从 7.122 MB（FP32）降至 3.561 MB（FP16）；如果再叠加 INT8 量化，可进一步降至 1.781 MB/帧。量化引入的额外精度损失需要单独测试。

4. **探索将 trunk 或全部 small MLP 权重常驻片上 SRAM。** 6 个部位 trunk 的总参数量很小（medium 中 trunk 合计约 102 万参数，即约 2 MB FP16），完全有条件常驻在片上 SRAM 中。如果 trunk 常驻，则每帧仅需从片外读取 300 个 adapter 的权重（合计约 76 万参数，即约 1.5 MB FP16），片外带宽可进一步降至约 90 MB/s @60fps。

5. **结合其他创新点做叠加实验。** 大小 MLP 与体段缓存、码本压缩、部位级共享等方向是正交的——大小 MLP 减少权重大小，体段缓存减少读取频率，码本压缩减少 basis 存储。三者的叠加效果值得在后续实验中进行量化评估。

---

## 附录：实验文件索引

| 类型 | 本地路径 |
|---|---|
| 实验代码 | `创新点实验/大小MLP/代码/small_mlp_experiment.py` |
| 资源配置表 | `创新点实验/大小MLP/results/small_mlp_resource_summary.csv` |
| 渲染指标表 | `创新点实验/大小MLP/results/small_mlp_render_metrics.csv` |
| 系数误差表 | `创新点实验/大小MLP/results/small_mlp_coeff_metrics.csv` |
| 完整汇总 JSON | `创新点实验/大小MLP/results/small_mlp_summary.json` |
| 自动生成报告 | `创新点实验/大小MLP/实验报告-大小MLP-120k.md` |
| 渲染对比图 | `创新点实验/大小MLP/figures/comparison_*.png` |
| 学生 checkpoint | `创新点实验/大小MLP/student_checkpoints/` |
| 资源分布统计 | `body_part_gaussian_counts.csv` |

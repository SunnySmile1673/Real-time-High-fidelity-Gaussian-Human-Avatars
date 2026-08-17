# 实验报告-大小MLP稀疏性检验-硬件结论

## 1. 实验设置

- 服务器：`avat3r`
- 远端实验目录：`/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806`
- 模型：`/root/autodl-tmp/models/white_jacket_man_full/chkpnt120000.pth`
- 数据：`/root/autodl-tmp/dataset/subject02/subject02`
- 大小 MLP 代码：复用现有 `small_mlp_generalization_v2_first2000_stride2.py`
- 训练设置：`first2000_stride2`，`500 epochs`，`batch_size=64`
- 评估：`train_fit_probe`、`near_heldout`、`main_heldout_motion`、`stress_heldout_motion`
- 稀疏统计：读取本次 run 生成的 safe / medium / aggressive checkpoint，不修改原始源码

## 2. 全流程运行结果

本次完整跑完了大小 MLP 三档训练、系数评估、时间稳定性评估和渲染评估。渲染输出共 `3840` 个 PNG 文件，对应：

`4 splits x 4 methods x 80 frames x (result/gt/mask)`

medium 档主要渲染结果如下：

| split | baseline PSNR | medium PSNR | PSNR drop | medium SSIM |
|---|---:|---:|---:|---:|
| train_fit_probe | 34.6667 | 33.7933 | 0.8734 | 0.991210 |
| near_heldout | 25.4923 | 24.9597 | 0.5326 | 0.961229 |
| main_heldout_motion | 24.0367 | 21.4723 | 2.5644 | 0.946642 |
| stress_heldout_motion | 26.3093 | 26.3177 | -0.0084 | 0.970808 |

注意：本次重跑的 `main_heldout_motion` 中 medium 的 PSNR drop 为 `2.5644 dB`，比旧报告中的部分结果更差；但本报告的主要目标是稀疏性检验，硬件结论主要依赖本次生成 checkpoint 的权重和激活分布。

## 3. Medium 档权重稀疏性

| group | numel | exact zero | <=1e-3 | <=1e-2 | INT8 zero per tensor | INT8 zero per anchor |
|---|---:|---:|---:|---:|---:|---:|
| adapter | 1,535,400 | 0.0002% | 1.1775% | 11.2888% | 7.6915% | 3.6777% |
| part_head | 23,220 | 0.0000% | 2.1662% | 20.6245% | 1.0121% | 1.0121% |
| trunk | 221,952 | 0.0000% | 0.5109% | 4.9614% | 2.4708% | 2.4708% |

结论：medium 档权重几乎没有自然 exact-zero 稀疏。即使按 INT8 量化后，adapter 的零值率也只有 `3.68%` 到 `7.69%`，不足以支撑复杂的权重稀疏硬件作为主设计。

## 4. Medium 档行级稀疏性

adapter 行级近零统计显示：

- `adapter_w1` 在阈值 `1e-2` 下，平均元素近零率约 `9.60%`，几乎没有可整行跳过的 row。
- `adapter_w2` 在阈值 `1e-2` 下，平均元素近零率约 `18.64%`。
- `adapter_w2` 在阈值 `1e-2` 下，元素近零比例超过 50% 的 row 只有 `6.40%`，超过 75% 的 row 只有 `1.10%`，超过 90% 的 row 只有 `0.13%`。

结论：ZeroBlade 式 row skipping 如果直接套在当前 medium checkpoint 上，收益不会大。为了让 row skipping 成为主卖点，需要额外做结构化剪枝或近零截断训练。

## 5. Medium 档激活稀疏性

| activation | exact zero | <=1e-3 | <=1e-2 | mean abs |
|---|---:|---:|---:|---:|
| trunk_output_feature | 0.0000% | 0.0690% | 0.6882% | 1.07088 |
| adapter_hidden_pre_relu | 0.0000% | 0.0144% | 0.1462% | 4.54652 |
| adapter_hidden_post_relu | 52.0304% | 52.0375% | 52.1034% | 2.17756 |
| adapter_delta | 0.0000% | 0.2180% | 2.1967% | 1.01418 |
| output_coeff | 0.0000% | 0.2298% | 2.2787% | 1.04551 |

结论：真正有价值的是 `adapter_hidden_post_relu`，exact-zero 激活率约 `52.03%`。这说明 adapter 第一层 ReLU 后有明显动态激活稀疏，可以考虑做轻量 activation skipping。

## 6. 对 Booth + ZeroBlade 路线的判断

### Booth 风格原型

仍然推荐作为主线。medium 量化方案天然对应：

`INT8 weight x INT12 activation -> INT32 accumulation -> INT12 coefficient`

这非常适合 Booth / modified Booth 定点乘法器阵列。硬件设计可以先做：

- trunk 权重常驻 SRAM；
- adapter 权重按 anchor 分块预取；
- INT8 x INT12 Booth MAC 阵列；
- INT32 accumulator；
- INT12 coefficient 输出；
- 固定位宽数据路，不引入可变 bit-width metadata。

### ZeroBlade 风格稀疏化

不建议作为当前主硬件方案直接使用。原因是：

- medium 权重 exact-zero 近乎为 0；
- INT8 后 adapter 零值率偏低；
- adapter row 级可跳过比例很低；
- 复杂 HiSparse / row-skipping 控制逻辑的面积和调度成本可能大于收益。

更合适的说法是：ZeroBlade 风格思想可作为二阶段增强：

1. 先完成 Booth 定点 MLP 原型；
2. 再加入 adapter hidden ReLU 的 activation-zero skipping；
3. 如果后续引入结构化剪枝或近零截断训练，再评估 row skipping / HiSparse 是否值得硬件化。

## 7. 最终结论

当前大小 MLP medium checkpoint 的稀疏性结论是：

- **权重稀疏性弱**：不适合直接主打 ZeroBlade 式权重/行级稀疏硬件。
- **激活稀疏性明显**：adapter hidden ReLU 后约 `52.03%` 为 0，适合做轻量 activation skipping。
- **主硬件路线应保持 Booth 定点 MAC 原型**：ZeroBlade 放在“后续可叠加的稀疏优化”位置更稳。

完整产物：

- 稀疏统计目录：`remote_sparsity/`
- 参数稀疏表：`remote_sparsity/parameter_sparsity_by_group.csv`
- 行级稀疏表：`remote_sparsity/adapter_row_sparsity.csv`
- 激活稀疏表：`remote_sparsity/activation_sparsity.csv`
- 渲染汇总：`render_metrics_summary.csv`
- 系数汇总：`coeff_metrics_summary.csv`
- 运行日志：`run.log`

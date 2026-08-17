# Codex 实验提示词：姿态-部位感知的向量化 MLP 数据流

请你作为 Codex，在不破坏现有源码的前提下，完成“姿态-部位感知的向量化 MLP 数据流”的软件验证实验。这个实验不是最终 RTL / 芯片实验，而是用于支撑硬件制作前的论文论证：证明现有 white jacket man 的 `smallmlp_medium` 可以被离线编译成硬件友好的数据流，并用 baseline、消融、定点一致性、访存模型和 provenance 留痕形成完整证据链。

## 一、实验定位

本实验只验证三件事：

| 目标 | 说明 |
|---|---|
| 功能是否等价 | 向量化 ROM、anchor 重排、micro-op 表不能改变 MLP 输出 |
| 数据流是否更规整 | 权重读取、part feature 复用、控制地址生成是否更适合硬件 |
| 硬件代价是否可接受 | micro-op 表、写回表、padding、离线编译流程是否值得 |

不要把实验结论写成“真实硬件功耗/面积已经显著下降”。软件实验只能支撑：

> 该数据流具有可实施性和硬件友好潜力。

## 二、实验背景

当前大小 MLP medium 结构：

| 模块 | 结构 |
|---|---|
| part trunk | 6 个部位，每个 trunk 为 `63 -> 192 -> 128` |
| adapter W1 | `300 x 32 x 128` |
| adapter W2 | `300 x 30 x 32` |
| weight | INT8 |
| activation | INT12 |
| accumulator | INT32 |
| 目标阵列 | `16 lane x 4 neuron`，共 64 个 MAC |

本创新点采用 `1 + 2 + 3`：

| 编号 | 方法 | 作用 |
|---|---|---|
| 1 | 向量块 ROM 排布 | 权重按 `16 lane x 4 neuron` 每拍需要的数据打包 |
| 2 | 部位内 anchor 离线重排 | 同一部位 anchor 连续计算，复用当前 pose 下的 part feature |
| 3 | 固定 micro-op 表 | 运行时按表读权重、取输入、写回输出 |

论文主故事：

> 将大小 MLP 离线编译为姿态-部位感知的向量化 ROM 数据流。权重按阵列宽度打包，anchor 按部位重排，控制逻辑由 micro-op 表驱动，从而降低运行时数据调度复杂度，并在不引入近似误差的前提下形成硬件友好的执行路径。

## 三、远端环境

使用：

```powershell
ssh avat3r
```

优先使用已有目录：

```text
/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806
```

关键文件：

```text
/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/results_generalization_v2/checkpoints/smallmlp_medium.pth
/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/source_model_files/poses.json
/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/results_generalization_v2/anchor_part_counts.json
```

Python 环境：

```text
/root/miniconda3/envs/mmlphuman/bin/python
```

新增脚本放在远端实验目录，例如：

```text
/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/analyze_vectorized_dataflow_v2.py
```

本地结果目录：

```text
D:\aWORK\aYDXS\3dgs-2\avatar\Avatargit\innovations\MLP数据流
```

要求：

1. 不修改原训练脚本。
2. 不覆盖 checkpoint。
3. 所有新增脚本、表格、日志、报告都使用增量文件。
4. 远端结果必须拉回本地结果目录。

## 四、必须新增的严谨性要求

这版实验必须补上以下内容：

| 必补项 | 目的 |
|---|---|
| baseline 数据流对比 | 证明新数据流相对“原始顺序 + 原始布局”到底改善了什么 |
| 三项消融 | 分清收益来自 ROM layout、anchor reorder，还是 micro-op 固化 |
| 定点一致性 | 验证 INT8/INT12/INT32 数据流，而不是只验证 FP32 |
| 访存模型 | 统计权重读取、part feature 读取/切换、hidden buffer 读写、coeff 写回 |
| 控制开销模型 | 正面说明 micro-op 表大小和每帧读取开销 |
| provenance 留痕 | 保存脚本 hash、checkpoint hash、运行命令、环境信息、输出文件清单 |

## 五、实验 0：provenance 与环境留痕

先生成审计文件，不要等实验最后再补。

输出：

| 文件 | 内容 |
|---|---|
| `provenance.json` | checkpoint 路径、checkpoint SHA256、脚本 SHA256、运行命令、Python 路径、torch 版本、CUDA 信息、时间戳 |
| `run_commands.txt` | 实际执行过的命令 |
| `output_manifest.json` | 最终生成的所有文件、大小、SHA256 |

验收：

| 指标 | 目标 |
|---|---|
| checkpoint hash | 必须记录 |
| 脚本 hash | 必须记录 |
| 输出文件清单 | 必须完整 |

## 六、实验 1：baseline 数据流定义与统计

必须定义一个 baseline，否则无法证明新数据流更好。

Baseline A：原始 PyTorch / 原始 anchor 顺序

| 项目 | 定义 |
|---|---|
| anchor 顺序 | `0 -> 299` |
| 权重布局 | 原始 `adapter_w1[anchor, hidden, input]` 和 `adapter_w2[anchor, output, hidden]` |
| 控制方式 | 运行时按 anchor/layer/block 生成地址 |
| part feature 使用 | 按原始 anchor 顺序切换 part_id |

Optimized：`1 + 2 + 3`

| 项目 | 定义 |
|---|---|
| anchor 顺序 | 按部位连续重排 |
| 权重布局 | 向量化 ROM block |
| 控制方式 | micro-op 表 |
| part feature 使用 | 当前部位 feature 常驻小 buffer，连续服务同部位 anchor |

输出：

| 文件 | 内容 |
|---|---|
| `baseline_vs_optimized_summary.csv` | baseline 与 optimized 的核心指标对比 |
| `baseline_access_trace_sample.csv` | baseline 前若干步访问轨迹 |
| `optimized_access_trace_sample.csv` | optimized 前若干步访问轨迹 |

必须统计：

| 指标 | baseline | optimized |
|---|---|---|
| part_id 切换次数 | 原始 anchor 顺序统计 | 理论应为 5 |
| 权重地址连续访问比例 | 原始布局统计 | 向量化 ROM 应接近 100% |
| 权重 burst 平均长度 | 原始布局统计 | optimized 应显著更长 |
| 运行时地址计算字段数 | 估算 | micro-op 查表 + 自增 |

注意：如果原始 anchor 顺序本身已经接近按部位排列，必须如实写明收益会变小。

## 七、实验 2：三项消融

必须做 4 组配置：

| 配置 | ROM layout | anchor reorder | micro-op 表 |
|---|---|---|---|
| baseline | 否 | 否 | 否 |
| ablation-1 | 是 | 否 | 否 |
| ablation-2 | 否 | 是 | 否 |
| ablation-3 | 否 | 否 | 是 |
| full | 是 | 是 | 是 |

输出：

| 文件 | 内容 |
|---|---|
| `ablation_summary.csv` | 每组配置的访存、切换、控制表、周期和利用率 |
| `ablation_summary.json` | 同上，便于脚本读取 |

每组至少统计：

| 指标 | 说明 |
|---|---|
| part feature 切换次数 | anchor reorder 的收益来源 |
| ROM / 权重访问连续性 | ROM layout 的收益来源 |
| micro-op 表大小 | micro-op 固化的代价 |
| adapter 周期 | 是否改变理论执行周期 |
| 阵列槽位利用率 | W1/W2 padding 后的有效比例 |

报告里必须回答：

| 问题 | 目的 |
|---|---|
| ROM layout 单独带来什么 | 证明 1 的价值 |
| anchor reorder 单独带来什么 | 证明 2 的价值 |
| micro-op 表单独带来什么 | 证明 3 是控制支撑，不是免费收益 |
| full 组合是否值得 | 证明 1+2+3 是否成立 |

## 八、实验 3：部位内 anchor 重排表

读取 checkpoint 中的 `anchor_part_id`，生成按部位连续的 anchor 顺序：

```text
torso -> head_neck -> left_arm -> right_arm -> left_leg -> right_leg
```

输出：

| 文件 | 内容 |
|---|---|
| `anchor_reorder_table.csv` | `reordered_index, original_anchor_id, part_id, part_name` |
| `anchor_reorder_summary.json` | 每个部位 anchor 数、尾部 padding、part_id 切换次数 |

必须统计：

| 指标 | 说明 |
|---|---|
| 原始 part_id 切换次数 | baseline |
| 重排后 part_id 切换次数 | optimized |
| 切换减少比例 | 证明部位重排收益 |
| coefficient 写回表大小 | 证明写回代价 |

## 九、实验 4：向量化 ROM layout

根据 `16 lane x 4 neuron` 生成 W1/W2 ROM block。

W1：

```text
adapter_w1[anchor, hidden, input]
hidden 每 4 个一组
input 每 16 个一组
每个 ROM block = 4 hidden x 16 input = 64 个 INT8 权重
每个 anchor 的 W1 = 8 hidden-block x 8 input-block = 64 block
```

W2：

```text
adapter_w2[anchor, output, hidden]
output 每 4 个一组
hidden 每 16 个一组
每个 ROM block = 4 output x 16 hidden = 64 个 INT8 权重
每个 anchor 的 W2 = ceil(30/4) output-block x 2 hidden-block = 16 block
最后一个 output-block 只有 2 个真实 output，需要 padding 到 4
```

输出：

| 文件 | 内容 |
|---|---|
| `rom_layout_summary.csv` | W1/W2 block 数、真实权重数、padding 数、padding 比例 |
| `rom_access_trace_sample.csv` | 前若干 micro-op 的 ROM 地址、layer、anchor、block |

必须给出以下理论校验：

| 项目 | 目标值 |
|---|---:|
| W1 ROM block | `300 x 8 x 8 = 19200` |
| W2 ROM block | `300 x 8 x 2 = 4800` |
| 总 ROM block | `24000` |
| 总权重槽位 | `24000 x 64 = 1,536,000` |
| 真实 adapter 权重 | `1,516,800` |
| padding 槽位 | `19,200` |
| 阵列槽位利用率 | `1,516,800 / 1,536,000 = 98.75%` |

报告里要把“98.75%”写成阵列槽位利用率，不要写成真实硬件吞吐。

## 十、实验 5：micro-op 表与控制开销

为每个 anchor 的 W1/W2 生成 micro-op 表。

字段至少包含：

| 字段 | 含义 |
|---|---|
| `op_id` | micro-op 序号 |
| `part_id` | 当前部位 |
| `original_anchor_id` | 原始 anchor id |
| `reordered_anchor_index` | 重排后 anchor 序号 |
| `layer` | `W1` 或 `W2` |
| `neuron_block` | W1 hidden block 或 W2 output block |
| `input_block` | 输入分块 |
| `rom_addr` | ROM block 地址 |
| `input_source` | `part_feature` 或 `hidden_buffer` |
| `output_target` | `hidden_buffer` 或 `coeff_buffer` |
| `writeback_anchor_id` | 写回原 anchor id |

输出：

| 文件 | 内容 |
|---|---|
| `micro_op_table.csv` | 完整 micro-op 表 |
| `micro_op_summary.json` | op 数量、字段宽度、表大小估算 |

必须正面评估 micro-op 表不是“免费”的：

| 项目 | 目标值/估算 |
|---|---:|
| W1 micro-op 数 | `19200` |
| W2 micro-op 数 | `4800` |
| 总 micro-op 数 | `24000` |
| 16B/op 表大小 | `384 KB` |
| 32B/op 表大小 | `768 KB` |
| adapter 权重大小 | 约 `1.52 MB` |
| 16B/op 占 adapter 权重比例 | 约 `25.3%` |
| 32B/op 占 adapter 权重比例 | 约 `50.6%` |

报告中必须讨论是否可以压缩 micro-op 表。例如：

| 压缩方式 | 说明 |
|---|---|
| loop descriptor | 不存 24000 条完整 op，只存嵌套循环参数 |
| per-anchor descriptor | 每个 anchor 存 W1/W2 base 地址和 part_id |
| part-level descriptor | 每个部位存 anchor range 和 feature id |

如果使用压缩 micro-op 表，请同时报告“展开表大小”和“压缩描述符大小”。

## 十一、实验 6：FP32 功能等价

用生成的重排顺序、ROM layout、micro-op 表模拟 `smallmlp_medium` 的 adapter 计算。

步骤：

1. 使用 checkpoint 中的 `adapter_w1 / adapter_b1 / adapter_w2 / adapter_b2 / trunks / part_heads`。
2. 从 `poses.json` 取前 1000 帧。
3. 按训练脚本逻辑抽取 `pose[3 : 22 * 3]` 得到 63 维 pose。
4. 用原始 PyTorch forward 计算 baseline coefficient。
5. 用向量化数据流计算 coefficient。
6. 按 `original_anchor_id` 写回原顺序。
7. 对比两个输出。

输出：

| 文件 | 内容 |
|---|---|
| `functional_equivalence_fp32.json` | MAE、RMSE、max abs error、输出 shape、是否通过 |

验收标准：

| 指标 | 目标 |
|---|---:|
| MAE | `< 1e-6` |
| max abs error | `< 1e-5` |
| output shape | `[frame_count, 300, 30]` |

## 十二、实验 7：定点一致性

必须验证定点路径，不能只做 FP32。

做三组对比：

| 组别 | 含义 |
|---|---|
| FP32 baseline | 原模型浮点输出 |
| 原始 INT 数据流 | 原始顺序下的 INT8/INT12/INT32 仿真 |
| 向量化 INT 数据流 | 重排 + ROM layout + micro-op 表下的 INT8/INT12/INT32 仿真 |

要求：

| 项目 | 说明 |
|---|---|
| weight | INT8，使用当前 medium 量化方案 |
| activation | INT12 |
| accumulator | INT32 |
| bias / scale | 使用与 medium 量化实验一致的规则 |

输出：

| 文件 | 内容 |
|---|---|
| `fixed_point_equivalence_summary.csv` | FP32 vs 原始 INT、FP32 vs 向量化 INT、原始 INT vs 向量化 INT |
| `fixed_point_equivalence_summary.json` | 同上 |

验收重点：

| 指标 | 目标 |
|---|---|
| 原始 INT vs 向量化 INT | 应完全一致或误差为 0 |
| FP32 vs INT | 记录量化误差，但不要归因给数据流 |

如果当前无法复用 medium 量化脚本，必须在报告中标注“定点路径未完成”，不能用 FP32 结果冒充硬件精度结论。

## 十三、实验 8：访存模型

统计不是只看 MAC 周期，还必须看数据搬运。

至少统计：

| 访存对象 | 统计内容 |
|---|---|
| W1/W2 权重 | 读取量、访问连续性、平均 burst 长度 |
| part feature | 读取次数、part_id 切换次数、是否可常驻 |
| hidden buffer | W1 写入、W2 读取、是否可用小 buffer 替代 SRAM |
| coefficient buffer | 写回次数、是否需要重排写回 |
| micro-op 表 | 每帧读取量、压缩前后大小 |

输出：

| 文件 | 内容 |
|---|---|
| `memory_model_summary.csv` | baseline、各消融、full 的访存统计 |
| `memory_model_summary.json` | 同上 |

报告中必须区分：

| 类型 | 是否可由软件实验证明 |
|---|---|
| 访问次数、连续性、burst 长度 | 可以证明 |
| 真实 SRAM/ROM 面积 | 不能证明，只能估算 |
| 真实功耗 | 不能证明，需要工艺库/RTL/综合 |

## 十四、实验 9：周期与阵列利用率

按 `16 lane x 4 neuron` 估算周期。

规则：

| 层 | 周期 |
|---|---:|
| W1 per anchor | `ceil(32/4) x ceil(128/16) = 64` |
| W2 per anchor | `ceil(30/4) x ceil(32/16) = 16` |
| adapter total | `300 x (64 + 16) = 24000 cycles` |

输出：

| 文件 | 内容 |
|---|---|
| `cycle_model_summary.csv` | W1/W2 周期、有效 MAC、padding MAC、槽位利用率 |
| `cycle_model_summary.json` | 同上 |

必须给出：

| 指标 | 目标/说明 |
|---|---|
| adapter 理论周期 | `24000 cycles` |
| W1 利用率 | `100%` |
| W2 利用率 | 受 30 output padding 影响 |
| 总槽位利用率 | 约 `98.75%` |

不要把周期模型写成真实频率或真实 FPS，除非明确说明是假设频率下的理论估算。

## 十五、最终报告

生成中文报告：

```text
实验报告-姿态部位感知向量化MLP数据流-严谨版.md
```

放到本地：

```text
D:\aWORK\aYDXS\3dgs-2\avatar\Avatargit\innovations\MLP数据流
```

报告结构：

| 章节 | 内容 |
|---|---|
| 实验目标 | 说明这是硬件制作前的软件论证 |
| 方法 | 解释 1+2+3 数据流 |
| baseline 与消融 | 对比 baseline、1、2、3、full |
| 功能等价 | FP32 结果 |
| 定点一致性 | INT8/INT12/INT32 结果 |
| 访存模型 | 权重、feature、hidden、coeff、micro-op |
| 周期与利用率 | 24000 cycles、98.75% 槽位利用率 |
| 控制开销 | micro-op 展开表和压缩表大小 |
| 代价与风险 | 离线编译、写回表、ROM 灵活性、无法证明真实功耗 |
| 论文口径 | 哪些结论能写，哪些不能写 |
| provenance | hash、命令、环境和文件清单 |

报告里的收益和代价请只保留最关键的 2 到 4 条，不要堆指标。

## 十六、推荐论文口径

可以写：

| 可接受表述 | 原因 |
|---|---|
| 软件实验验证该 MLP adapter 可被离线编译为规整的向量化数据流 | 有功能等价和 layout 证据 |
| 该数据流在功能等价前提下改善访问顺序和执行规整性 | 有 baseline/消融/访存统计 |
| 周期模型显示 MAC 阵列槽位利用率理论上约 98.75% | 有明确阵列假设 |
| micro-op 表将运行时控制转化为离线静态任务流，但存在表开销 | 正面说明代价 |

不要写：

| 不建议表述 | 原因 |
|---|---|
| 已证明真实硬件功耗显著下降 | 软件实验不能证明真实功耗 |
| 已证明端到端 avatar 渲染 FPS 提升 | 没有完整渲染系统硬件模型 |
| micro-op 表开销可以忽略 | 24000 条展开表可能达到 384KB/768KB |
| ROM 一定比 SRAM 省多少面积 | 需要工艺库或存储编译器 |

## 十七、最终验收清单

完成后，本地目录至少应包含：

| 文件 | 必须 |
|---|---|
| `analyze_vectorized_dataflow_v2.py` | 是 |
| `provenance.json` | 是 |
| `run_commands.txt` | 是 |
| `output_manifest.json` | 是 |
| `baseline_vs_optimized_summary.csv` | 是 |
| `ablation_summary.csv` | 是 |
| `anchor_reorder_table.csv` | 是 |
| `anchor_reorder_summary.json` | 是 |
| `rom_layout_summary.csv` | 是 |
| `micro_op_table.csv` 或压缩版 micro-op 描述符 | 是 |
| `micro_op_summary.json` | 是 |
| `functional_equivalence_fp32.json` | 是 |
| `fixed_point_equivalence_summary.csv` | 是，若未完成需明确说明 |
| `memory_model_summary.csv` | 是 |
| `cycle_model_summary.csv` | 是 |
| `实验报告-姿态部位感知向量化MLP数据流-严谨版.md` | 是 |

最终回复用户时，只汇报：

1. 实验是否通过。
2. 最关键的收益和代价。
3. 哪些结论能支撑论文，哪些还只能作为估算。
4. 本地结果文件路径。

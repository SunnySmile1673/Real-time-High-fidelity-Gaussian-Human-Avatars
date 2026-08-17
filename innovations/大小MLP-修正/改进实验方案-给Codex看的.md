# 大小 MLP 改进实验方案（Codex 执行版）

## 0. 实验目标

执行一个更规范的 small MLP 潜力验证实验，修复旧实验的两个主要问题：

1. 旧实验把训练 pose 当测试 pose。
2. 旧实验只覆盖很窄的连续片段。

本实验只评估 `pose -> Gaussian coefficient / Gaussian 参数生成器` 的替代潜力，不把结论外推为完整端到端硬件系统已经验证。

## 1. 路径约定

本地项目根目录：

`D:\aWORK\aYDXS\3dgs-2\avatar`

实验目录：

`D:\aWORK\aYDXS\3dgs-2\avatar\创新点实验\大小MLP-修正`

泛化数据目录：

`D:\aWORK\aYDXS\3dgs-2\avatar\dataset\subject02\subject02`

该数据目录包含 3110 帧，24 个相机：

- images: `cam00` 到 `cam23`，每个相机 `00000000.jpg` 到 `00003109.jpg`
- masks: `cam00` 到 `cam23`，每个相机 `00000000.jpg` 到 `00003109.jpg`
- SMPL 参数：`smpl_params.npz`，长度 3110
- 相机标定：`calibration.json`

## 2. 必须使用的 split

不要修改以下 split，除非用户明确要求。

| Split 名称 | 帧范围 | 帧数 | 用途 |
|---|---:|---:|---|
| `train_distill` | `00000000-00000899` | 900 | 训练 small MLP |
| `train_fit_probe` | `00000000-00000079` | 80 | 仅用于和旧实验对齐 |
| `near_heldout` | `00000900-00000979` | 80 | 邻近未见 pose 泛化 |
| `main_heldout_motion` | `00001680-00001759` | 80 | 主泛化连续动作序列 |
| `stress_heldout_motion` | `00002320-00002399` | 80 | 第二压力泛化段 |

主报告必须以 `main_heldout_motion = 1680-1759` 为核心。

## 3. 实验方法

### 3.1 Teacher

加载原始 MMLP-Human checkpoint，保留原始大 MLP 作为 teacher。

对所有 split 的每一帧 pose，抽取 teacher coefficients：

- `teacher_coeff[frame_id] = original_MMLP(pose[frame_id])`
- 输出形状应为 `[num_anchors, coeff_dim]` 或等价结构。

### 3.2 Student

训练以下三档 student：

| 方法 | trunk | adapter |
|---|---|---|
| `smallmlp_safe` | `63 -> 256 -> 256 -> 128` | `128 -> 64 -> 30` |
| `smallmlp_medium` | `63 -> 192 -> 128` | `128 -> 32 -> 30` |
| `smallmlp_aggressive` | `63 -> 128` | `128 -> 16 -> 30` |

训练数据只能来自 `train_distill = 0-899`。

禁止将 `near_heldout`、`main_heldout_motion`、`stress_heldout_motion` 的 teacher coefficients 放入训练或调参过程。

### 3.3 Loss

建议沿用旧实验：

`loss = coeff_mse + 0.1 * coeff_mae + lambda_reg * mean(pred_coeff^2)`

具体权重可以沿用旧代码；如果修改，必须在报告中记录。

## 4. 需要输出的目录结构

在实验目录下创建新结果目录，避免覆盖旧结果：

`results_generalization_v2`

建议结构：

```text
results_generalization_v2/
  split_manifest.json
  resource_summary.csv
  coeff_metrics_summary.csv
  render_metrics_summary.csv
  temporal_metrics_summary.csv
  per_frame/
    coeff_train_fit_probe.csv
    coeff_near_heldout.csv
    coeff_main_heldout_motion.csv
    coeff_stress_heldout_motion.csv
    render_train_fit_probe.csv
    render_near_heldout.csv
    render_main_heldout_motion.csv
    render_stress_heldout_motion.csv
    temporal_train_fit_probe.csv
    temporal_near_heldout.csv
    temporal_main_heldout_motion.csv
    temporal_stress_heldout_motion.csv
  worst_frames/
    main_heldout_motion_top5.json
    stress_heldout_motion_top5.json
  checkpoints/
    smallmlp_safe.pth
    smallmlp_medium.pth
    smallmlp_aggressive.pth
```

渲染图像建议放在：

```text
renders_generalization_v2/
  baseline/{split}/result
  baseline/{split}/gt
  smallmlp_safe/{split}/result
  smallmlp_medium/{split}/result
  smallmlp_aggressive/{split}/result
```

## 5. 必须计算的指标

### 5.1 Resource

对 baseline 和三档 small MLP 输出：

- `param_count`
- `fp32_mb`
- `fp16_mb`
- `int8_mb`
- `param_reduction_percent`
- `fp16_weight_MB_per_frame`
- `theoretical_fp16_weight_MBps_at_60fps`
- `theoretical_reduction_vs_baseline`

注意：该表只表示 MLP 权重 footprint / 理论权重流量，不表示端到端系统带宽。

### 5.2 Coefficient metrics

对每个 split、每个方法输出：

- `coeff_mse_mean`
- `coeff_mae_mean`
- `coeff_mse_median`
- `coeff_mse_p95`
- `coeff_mse_max`
- `worst_frame_id`
- `torso_coeff_mse`
- `head_neck_coeff_mse`
- `left_arm_coeff_mse`
- `right_arm_coeff_mse`
- `left_leg_coeff_mse`
- `right_leg_coeff_mse`

per-frame CSV 至少包含：

```csv
split,method,frame_id,coeff_mse,coeff_mae,torso_coeff_mse,head_neck_coeff_mse,left_arm_coeff_mse,right_arm_coeff_mse,left_leg_coeff_mse,right_leg_coeff_mse
```

### 5.3 Render metrics

如果渲染链路可用，对每个 split、每个方法输出：

- `psnr_mean`
- `ssim_mean`
- `psnr_drop_vs_baseline_mean`
- `psnr_drop_vs_baseline_p95`
- `psnr_drop_vs_baseline_max`
- `ssim_drop_vs_baseline_mean`
- `worst_frame_id_by_psnr_drop`

per-frame CSV 至少包含：

```csv
split,method,frame_id,psnr,ssim,psnr_drop_vs_baseline,ssim_drop_vs_baseline
```

### 5.4 Temporal metrics

对每个 split、每个方法输出：

令：

- teacher delta: `dt = teacher_coeff[t] - teacher_coeff[t-1]`
- student delta: `ds = student_coeff[t] - student_coeff[t-1]`
- temporal error: `||ds - dt||`

输出：

- `temporal_delta_error_mean`
- `temporal_delta_error_median`
- `temporal_delta_error_p95`
- `temporal_delta_error_max`
- `worst_frame_pair`

per-frame CSV 至少包含：

```csv
split,method,frame_id_prev,frame_id,temporal_delta_error
```

## 6. 判断规则

主结论必须基于 `main_heldout_motion = 1680-1759`，不能基于 `train_fit_probe`。

推荐判断阈值：

| 方法 | 潜力判断 |
|---|---|
| `smallmlp_safe` | `main_heldout_motion` PSNR drop <= 0.8 dB，且 temporal p95 无异常尖峰 |
| `smallmlp_medium` | `main_heldout_motion` PSNR drop <= 1.3 dB，理论 FP16 权重流量约 50x 降低 |
| `smallmlp_aggressive` | 作为极限压缩边界，不要求接近 baseline |

如果没有渲染指标，则以 coefficient metrics 和 temporal metrics 为主，但必须明确写“本轮未完成 render evaluation”。

## 7. 报告要求

在实验目录下生成：

`实验报告-大小MLP泛化验证-v2.md`

报告必须包含：

1. 实验目标和研究边界。
2. 数据集说明，明确写入 `subject02` 的 3110 帧和 24 个相机。
3. split 表，明确写入：
   - train: `0-899`
   - train-fit probe: `0-79`
   - near held-out: `900-979`
   - main held-out: `1680-1759`
   - stress held-out: `2320-2399`
4. resource summary 表。
5. coefficient metrics 表。
6. render metrics 表；如果无法渲染，写明原因。
7. temporal metrics 表。
8. worst-frame 分析，至少列出 `main_heldout_motion` 的最差 5 帧。
9. 结论必须区分：
   - “训练分布内拟合结果”
   - “未见 pose 泛化结果”
   - “理论 MLP 权重带宽下降”
   - “尚未证明的端到端硬件收益”

## 8. 禁止事项

- 禁止把 `900-979`、`1680-1759`、`2320-2399` 的 pose 或 teacher coefficients 用于训练。
- 禁止只报告 `train_fit_probe`。
- 禁止把理论 MLP 权重流量写成真实端到端系统带宽。
- 禁止把 Python FPS 写成硬件推理速度。
- 禁止覆盖旧目录 `results`、`renders`、`student_checkpoints`，除非用户明确要求。

## 9. 给 AI 执行实验的通用提示词

```text
你是一个严谨的科研实验执行代理。请在不破坏现有结果的前提下，围绕“pose -> Gaussian coefficient / Gaussian 参数生成器”评估大小 MLP 替代原始 MMLP 的潜力。

必须遵守：
1. 训练数据只能使用 subject02 的 frame 0-899。
2. 主测试必须使用 held-out 连续动作序列 frame 1680-1759。
3. 还要报告 frame 900-979 的近邻泛化和 frame 2320-2399 的压力泛化。
4. frame 0-79 只能作为 train-fit sanity check，不能作为主结论。
5. 不要覆盖旧实验目录；新结果写入 results_generalization_v2 和 renders_generalization_v2。
6. 对 baseline、smallmlp_safe、smallmlp_medium、smallmlp_aggressive 分别计算参数量、理论 FP16 权重流量、coefficient MSE/MAE、per-part error、per-frame p95/max、temporal delta error。
7. 如果渲染链路可用，计算 PSNR/SSIM 和 PSNR drop vs baseline；如果不可用，明确说明原因，不要编造。
8. 报告中必须把“理论 MLP 权重带宽下降”和“真实端到端硬件带宽/速度”区分开。
9. 最终生成 实验报告-大小MLP泛化验证-v2.md，并在结论中明确判断 smallmlp_medium 是否仍值得继续做硬件。

请先检查数据完整性和 split 是否互斥，再执行训练、评估、汇总和报告生成。所有随机种子、checkpoint、配置、命令和输出路径都必须记录到报告中。
```


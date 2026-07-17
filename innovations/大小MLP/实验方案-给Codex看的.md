# 大小 MLP 实验方案（给 Codex 看的）

## 1. 任务目标

在当前仓库中新增一套独立实验，验证“part-level big trunk + anchor-level small adapter”的大小 MLP 结构能否替代原始 300 个独立 MLP。

不要直接修改原始训练和测试主路径，优先新增实验代码：

```text
D:\aWORK\aYDXS\3dgs-2\avatar\创新点实验\大小MLP
```

建议目录：

```text
代码/
  small_mlp_model.py
  run_small_mlp_distill.py
  run_small_mlp_render_eval.py
  eval_small_mlp_metrics.py
  count_small_mlp_resources.py
results/
  small_mlp_resource_summary.csv
  small_mlp_render_metrics.csv
  small_mlp_coeff_metrics.csv
  small_mlp_summary.json
renders/
  baseline/
  smallmlp_safe/
  smallmlp_medium/
  smallmlp_aggressive/
```

本实验必须输出：

1. 参数量和等效权重带宽。
2. FPS 和分阶段耗时。
3. PSNR / SSIM / LPIPS(optional) 等渲染质量指标。
4. coeff MSE / MAE 以及 per-part coeff MSE。

## 2. 必须参考的原始路径

原始 MLP 定义：

```text
mmlphuman-master/scene/mlp.py
```

原始 300 MLP 初始化：

```text
mmlphuman-master/scene/gaussian_model.py
create_from_pcd()
models = [MLP(layers_size_list=[63, 512, 256, 256, 256, self.num_basis+self.num_vt_basis]) for i in range(len(xyz_ft))]
```

原始 coefficients 生成：

```text
mmlphuman-master/scene/gaussian_model.py
get_encoded_feature()
```

原始 Gaussian 参数生成和渲染：

```text
get_encoded_feature_gsparam_weight()
get_dxyz_vt()
get_sh()
get_opacity()
get_cano_scaling()
get_cano_rotation()
render()
```

可复用的已有实验：

```text
mmlphuman-master/experiments/representative_mlp/
创新点实验/部位级共享+插值补全/
创新点实验/体段缓存/
```

已有统计文件：

```text
param_counts.csv
render_metrics.csv
body_part_gaussian_counts.csv
```

## 3. Baseline 设置

### 3.1 原始 MLP baseline

baseline 使用原始 300 个独立 MLP：

```text
MLP: 63 -> 512 -> 256 -> 256 -> 256 -> 30
num_features: 300
num_basis: 15
num_vt_basis: 15
output_dim: 30
```

参数统计固定为：

```text
single_mlp_params = 303390
baseline_params = 91017000
baseline_fp32_mb = 364.068
baseline_fp16_mb = 182.034
baseline_int8_mb = 91.017
baseline_fp32_MBps_60fps = 21844.08
baseline_fp16_MBps_60fps = 10922.04
baseline_int8_MBps_60fps = 5461.02
```

baseline 需要保存：

```text
teacher_coeffs: [num_frames, 300, 30]
baseline rendered images
baseline GT images
baseline timing
```

### 3.2 数据设置

主数据集：

```text
D:\aWORK\aYDXS\3dgs-2\avatar\dataset\subject02\subject02
```

如果在服务器上执行，先同步同一数据集，保证测试帧一致。

推荐测试帧：

```text
num_eval_frames = 80
camera = 0 或现有 baseline 使用的 camera
sequence_type = continuous
```

报告中必须写明：

```text
dataset
checkpoint
num_train_frames
num_eval_frames
camera_ids
image resolution
device
```

## 4. Anchor 部位标签

复用 LBS 权重给每个 `xyz_ft` anchor 生成 part id。part 定义：

```text
0 torso
1 head_neck
2 left_arm
3 right_arm
4 left_leg
5 right_leg
```

建议实现：

```python
def build_anchor_part_id(weights_grid_info, xyz_ft):
    anchor_lbs = interpolate_skinningfield(weights_grid_info, xyz_ft)
    anchor_joint_id = torch.argmax(anchor_lbs, dim=-1)
    joint_to_part = torch.tensor([
        0, 4, 5, 0, 4, 5, 0, 4,
        5, 0, 4, 5, 1, 2, 3, 1,
        2, 3, 2, 3, 2, 3, 2, 3,
    ], device=xyz_ft.device)
    return joint_to_part[anchor_joint_id]
```

如果数据使用 SMPL-X 扩展关节，参考已有代表 MLP 实验里的扩展映射，确保 jaw/eyes/hands 不越界。

## 5. Small MLP 模型接口

新增 `代码/small_mlp_model.py`，实现统一接口：

```python
class PartTrunkAnchorAdapter(nn.Module):
    def __init__(self, config, num_parts=6, num_anchors=300, out_dim=30):
        ...

    def forward(self, pose, anchor_part_id):
        """
        pose: [63] or [B, 63]
        anchor_part_id: [300]
        return: [300, 30] or [B, 300, 30]
        """
```

推荐 forward 逻辑：

```text
1. 对每个 part trunk 计算 part feature。
2. 根据 anchor_part_id 为 300 个 anchor 选择对应 part feature。
3. 每个 anchor 用自己的 adapter 生成 30D coefficient。
4. 可选 residual form: coeff = part_head(part_feature) + anchor_adapter(part_feature)。
```

建议优先用 residual form：

```text
part_head: shared per part, 输出公共 30D
anchor_adapter: per anchor, 输出 delta 30D
final_coeff = part_coeff[anchor_part_id] + delta_coeff
```

这样更接近“部位公共表达 + anchor 局部修正”。

## 6. 三套参数配置

### 6.1 safe

```yaml
name: smallmlp_safe
num_parts: 6
num_anchors: 300
pose_dim: 63
part_trunk_layers: [63, 256, 256, 128]
adapter_layers: [128, 64, 30]
use_part_head: true
part_head_layers: [128, 30]
adapter_residual: true
activation: relu
```

资源估算：

```text
trunk_params = 690432
adapter_params = 3061800
part_head_params = 23220
total_params_with_part_head = 3775452
fp32_mb = 15.102
fp16_mb = 7.551
int8_mb = 3.775
```

注：如果不启用 `part_head`，总参数约 `3,752,232`。

### 6.2 medium

```yaml
name: smallmlp_medium
num_parts: 6
num_anchors: 300
pose_dim: 63
part_trunk_layers: [63, 192, 128]
adapter_layers: [128, 32, 30]
use_part_head: true
part_head_layers: [128, 30]
adapter_residual: true
activation: relu
```

资源估算：

```text
trunk_params = 221952
adapter_params = 1535400
part_head_params = 23220
total_params_with_part_head = 1780572
fp32_mb = 7.122
fp16_mb = 3.561
int8_mb = 1.781
```

注：如果不启用 `part_head`，总参数约 `1,757,352`。

### 6.3 aggressive

```yaml
name: smallmlp_aggressive
num_parts: 6
num_anchors: 300
pose_dim: 63
part_trunk_layers: [63, 128]
adapter_layers: [128, 16, 30]
use_part_head: true
part_head_layers: [128, 30]
adapter_residual: true
activation: relu
```

资源估算：

```text
trunk_params = 49152
adapter_params = 772200
part_head_params = 23220
total_params_with_part_head = 844572
fp32_mb = 3.378
fp16_mb = 1.689
int8_mb = 0.845
```

注：如果不启用 `part_head`，总参数约 `821,352`。

## 7. 训练流程

### 7.1 Stage A：coeff distillation

目标：让 student 输出拟合 baseline teacher 的 `300 x 30` coefficients。

输入：

```text
poses: [F, 63]
teacher_coeffs: [F, 300, 30]
anchor_part_id: [300]
```

损失：

```python
loss_coeff = mse(student_coeff, teacher_coeff)
loss_mae = l1(student_coeff, teacher_coeff)
loss_part = optional_same_part_smoothness(student_coeff, anchor_part_id)
loss = loss_coeff + 0.1 * loss_mae + lambda_part * loss_part
```

建议：

```text
optimizer: AdamW
lr: 1e-3 起步，plateau 后降到 1e-4
batch_size_pose: 32 或 64
epochs: 200 到 1000，视收敛而定
early_stop_metric: val_coeff_mse
```

### 7.2 Stage B：render finetune

目标：接入 GaussianModel 的 coefficient 生成路径，用渲染图继续微调。

损失：

```python
loss_render = l1(render, gt) + lambda_ssim * (1 - ssim(render, gt))
loss_coeff = mse(student_coeff, teacher_coeff)
loss_reg = adapter_l2_or_delta_l2
loss = loss_render + lambda_coeff * loss_coeff + lambda_reg * loss_reg
```

推荐参数：

| method | lambda_ssim | lambda_coeff | lambda_reg |
|---|---:|---:|---:|
| smallmlp_safe | 0.2 | 1.0 | 0.001 |
| smallmlp_medium | 0.2 | 1.0 | 0.003 |
| smallmlp_aggressive | 0.2 | 1.5 | 0.005 |

如果 render finetune 成本太高，第一轮可以只跑 Stage A 并通过替换 coefficients 做推理评估；第二轮再加 Stage B。

## 8. 带宽和资源统计

新增 `代码/count_small_mlp_resources.py`。

必须输出 CSV：

```text
method,param_count,fp32_mb,fp16_mb,int8_mb,
fp32_mb_s_60fps,fp16_mb_s_60fps,int8_mb_s_60fps,
param_reduction_percent,
avg_weight_mb_per_frame,peak_weight_mb_per_frame,p95_weight_mb_per_frame,
avg_bandwidth_MBps_60fps,peak_bandwidth_MBps_60fps
```

计算公式：

```python
fp32_mb = param_count * 4 / 1_000_000
fp16_mb = param_count * 2 / 1_000_000
int8_mb = param_count / 1_000_000
fp32_mb_s_60fps = fp32_mb * 60
fp16_mb_s_60fps = fp16_mb * 60
int8_mb_s_60fps = int8_mb * 60
param_reduction_percent = (1 - param_count / 91_017_000) * 100
```

对于大小 MLP，如果推理每帧完整读取所有权重，则：

```text
avg_weight_mb_per_frame = peak_weight_mb_per_frame = model_size_mb
```

如果后续叠加 SRAM 常驻 trunk 或 adapter 分块预取，需要另加字段：

```text
resident_trunk_mb
streamed_adapter_mb_per_frame
prefetch_window
```

本轮基础实验先统计完整模型权重规模，便于和 baseline 对齐。

## 9. 渲染和质量指标

新增 `代码/eval_small_mlp_metrics.py`。

必须输出：

```text
method,frames,psnr,ssim,lpips,fid,
psnr_drop_vs_baseline,ssim_drop_vs_baseline,
coeff_mse,coeff_mae,
torso_coeff_mse,head_neck_coeff_mse,left_arm_coeff_mse,right_arm_coeff_mse,left_leg_coeff_mse,right_leg_coeff_mse,
coeff_build_ms,param_build_ms,render_ms,total_ms,fps
```

指标定义：

| 指标 | 说明 |
|---|---|
| PSNR | render vs GT |
| SSIM | render vs GT |
| LPIPS | optional，依赖不存在时填 NaN |
| FID | optional，样本太少时可填 NaN |
| coeff_mse | student coefficients vs teacher coefficients |
| coeff_mae | student coefficients vs teacher coefficients |
| per-part coeff_mse | 按 anchor_part_id 分组 |
| coeff_build_ms | 大小 MLP forward 时间 |
| param_build_ms | Gaussian 参数生成时间 |
| render_ms | gsplat 渲染时间 |
| total_ms | 单帧总时间 |
| fps | frames / elapsed_sec |

## 10. 实验矩阵

必须跑：

```text
baseline
smallmlp_safe
smallmlp_medium
smallmlp_aggressive
```

每个方法至少输出：

```text
80 frames render
80 frames metrics
resource summary
coefficient error summary
timing summary
```

推荐结果表：

| method | params | FP16 MB | avg MB/frame | peak MB/frame | peak MB/s@60 | FPS | PSNR | SSIM | LPIPS | coeff MSE | coeff MAE |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| baseline | 91,017,000 | 182.034 | 182.034 | 182.034 | 10922.04 | measured | measured | measured | measured | 0 | 0 |
| smallmlp_safe | measured | measured | measured | measured | measured | measured | measured | measured | measured | measured | measured |
| smallmlp_medium | measured | measured | measured | measured | measured | measured | measured | measured | measured | measured | measured |
| smallmlp_aggressive | measured | measured | measured | measured | measured | measured | measured | measured | measured | measured | measured |

注意：表中 FP16 MB 用于硬件主对比；也要保留 FP32 和 INT8。

## 11. 通过标准

按以下规则给结论：

```text
strong:
  smallmlp_medium PSNR drop <= 0.6 dB
  smallmlp_medium SSIM drop <= 0.002
  smallmlp_medium FP16 <= 4 MB/frame

acceptable:
  smallmlp_safe PSNR drop <= 0.3 dB
  smallmlp_safe SSIM drop <= 0.001
  smallmlp_safe FP16 <= 8 MB/frame

bandwidth_only:
  aggressive bandwidth is excellent
  but PSNR drop > 1.0 dB or visible artifacts exist
```

最终报告必须明确写：

```text
大小 MLP 是否优于代表 MLP 硬共享
推荐保守/适中/激进中的哪一档
主要失败模式在哪里：coeff 误差、局部区域伪影、时序闪烁、还是训练不收敛
下一轮是否需要叠加量化、码本或部位缓存
```

## 12. 注意事项

1. 不要把未重新训练的代表 MLP 硬共享结果当作大小 MLP 结果。
2. 如果只做 Stage A，需要在报告里标注 `coeff_distill_only`。
3. 如果做 Stage B，需要保存 student checkpoint 和训练曲线。
4. 所有方案必须使用同一测试帧、同一相机、同一 GT。
5. LPIPS/FID 依赖缺失时填 `NaN`，不要伪造。
6. Python FPS 是软件原型指标，不等于硬件最终吞吐。硬件论证优先看权重带宽和参数驻留模型。

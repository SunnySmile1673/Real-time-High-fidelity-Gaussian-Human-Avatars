# 代表 MLP 选取策略实验报告（Codex 执行版）

## 1. 任务目标

在不修改训练过程、不重新训练 avatar、不训练新共享 MLP 的前提下，比较三种共享层来源策略：

```text
A. 空间中心代表 MLP
B. 权重平均
C. 权重 medoid 代表 MLP
```

每种策略分别测试两种共享强度：

```text
1. 适中共享: Root 共享 L1+L2，Part 共享 L3，Anchor 保留 L4+L5
2. 激进共享: Root 共享 L1+L2+L3，Part 共享 L4，Anchor 保留 L5
```

共测试：

```text
Baseline + 3 × 2 = 7 组结果
```

所有方案必须加载同一个训练好的原版 checkpoint。

## 2. 严格限制

不要修改原始训练或模型文件：

```text
mmlphuman-master/train.py
mmlphuman-master/test.py
mmlphuman-master/scene/gaussian_model.py
mmlphuman-master/scene/mlp.py
mmlphuman-master/scene/scene.py
```

实验代码新增到：

```text
mmlphuman-master/experiments/representative_selection/
```

## 3. 原始 MLP 层定义

原版每个 MLP：

```text
L1: layers.0, 63  -> 512
L2: layers.2, 512 -> 256
L3: layers.4, 256 -> 256
L4: layers.6, 256 -> 256
L5: layers.8, 256 -> 30
```

参数 key：

```text
layers.0.weight [300, 512, 63]
layers.0.bias   [300, 512]
layers.2.weight [300, 256, 512]
layers.2.bias   [300, 256]
layers.4.weight [300, 256, 256]
layers.4.bias   [300, 256]
layers.6.weight [300, 256, 256]
layers.6.bias   [300, 256]
layers.8.weight [300, 30, 256]
layers.8.bias   [300, 30]
```

参数量：

```text
L1 = 32,768
L2 = 131,328
L3 = 65,792
L4 = 65,792
L5 = 7,710
单 MLP = 303,390
Baseline = 91,017,000
```

## 4. 需要新增的脚本

建议新增：

```text
mmlphuman-master/experiments/representative_selection/selection_inference.py
mmlphuman-master/experiments/representative_selection/test_selection.py
mmlphuman-master/experiments/representative_selection/count_selection_resources.py
mmlphuman-master/experiments/representative_selection/eval_selection_metrics.py
mmlphuman-master/experiments/representative_selection/run_all_selection_tests.ps1
```

## 5. 语义标签生成

每个 MLP 对应一个 anchor 点 `xyz_ft[j]`。使用 LBS 权重给 anchor 打身体部位标签。

复用：

```python
from utils.smpl_utils import interpolate_skinningfield
```

语义标签：

```text
0 torso
1 head_neck
2 left_arm
3 right_arm
4 left_leg
5 right_leg
```

实现：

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

如果 checkpoint 不保存 `weights_grid_info`，从以下路径读取：

```text
{data_dir}/gaussian/lbs_weights_grid.npz
```

## 6. 三种共享层来源策略

### 6.1 空间中心代表 MLP

全局代表：

```python
global_centroid = xyz_ft.mean(dim=0)
global_rep_id = argmin(norm(xyz_ft - global_centroid))
```

部位代表：

```python
for each part:
    ids = where(anchor_part_id == part)
    centroid = mean(xyz_ft[ids])
    part_rep_id = ids[argmin(norm(xyz_ft[ids] - centroid))]
```

该策略返回真实 MLP id，不生成新权重。

### 6.2 权重平均

对共享层的 weight 和 bias 求平均。

全局 root：

```python
shared_root_layer = mean(params[layer][all_anchors], dim=0)
```

身体部位：

```python
shared_part_layer[part] = mean(params[layer][ids_of_part], dim=0)
```

注意：

```text
权重平均生成的是虚拟共享权重，不对应某个真实 MLP。
```

### 6.3 权重 medoid 代表 MLP

对候选 MLP 的指定层参数展平，计算两两距离，选择平均距离最小的真实 MLP。

```python
def flatten_layers(params, anchor_ids, layer_ids):
    vecs = []
    for aid in anchor_ids:
        chunks = []
        for lid in layer_ids:
            chunks.append(params[f"layers.{lid}.weight"][aid].reshape(-1))
            chunks.append(params[f"layers.{lid}.bias"][aid].reshape(-1))
        vecs.append(torch.cat(chunks))
    return torch.stack(vecs, dim=0)


def choose_medoid(params, anchor_ids, layer_ids):
    vecs = flatten_layers(params, anchor_ids, layer_ids)
    dists = torch.cdist(vecs, vecs)
    score = dists.mean(dim=1)
    local_idx = torch.argmin(score)
    return anchor_ids[local_idx]
```

适中方案建议：

```text
global medoid 基于 L1+L2，即 layer_ids = [0, 2]
part medoid 基于 L3，即 layer_ids = [4]
```

激进方案建议：

```text
global medoid 基于 L1+L2+L3，即 layer_ids = [0, 2, 4]
part medoid 基于 L4，即 layer_ids = [6]
```

## 7. 适中共享推理

适中共享：

```text
Root 共享 L1 + L2
Part 共享 L3
Anchor 保留 L4 + L5
```

推理：

```python
def forward_medium(params, pose, anchor_part_id, shared):
    x = linear(shared["root_L1_w"], shared["root_L1_b"], pose)
    x = torch.relu(x)
    x = linear(shared["root_L2_w"], shared["root_L2_b"], x)
    x = torch.relu(x)

    part_feats = []
    for pid in range(6):
        y = linear(shared["part_L3_w"][pid], shared["part_L3_b"][pid], x)
        y = torch.relu(y)
        part_feats.append(y)
    x = torch.stack(part_feats, dim=0)[anchor_part_id]

    x = batched_linear(params["layers.6.weight"], params["layers.6.bias"], x)
    x = torch.relu(x)
    x = batched_linear(params["layers.8.weight"], params["layers.8.bias"], x)
    return x
```

适中方案理论参数量：

```text
22,609,448
FP32 = 90.44 MB
FP16 = 45.22 MB
INT8 = 22.61 MB
```

## 8. 激进共享推理

激进共享：

```text
Root 共享 L1 + L2 + L3
Part 共享 L4
Anchor 保留 L5
```

推理：

```python
def forward_aggressive(params, pose, anchor_part_id, shared):
    x = linear(shared["root_L1_w"], shared["root_L1_b"], pose)
    x = torch.relu(x)
    x = linear(shared["root_L2_w"], shared["root_L2_b"], x)
    x = torch.relu(x)
    x = linear(shared["root_L3_w"], shared["root_L3_b"], x)
    x = torch.relu(x)

    part_feats = []
    for pid in range(6):
        y = linear(shared["part_L4_w"][pid], shared["part_L4_b"][pid], x)
        y = torch.relu(y)
        part_feats.append(y)
    x = torch.stack(part_feats, dim=0)[anchor_part_id]

    x = batched_linear(params["layers.8.weight"], params["layers.8.bias"], x)
    return x
```

激进方案理论参数量：

```text
2,937,640
FP32 = 11.75 MB
FP16 = 5.88 MB
INT8 = 2.94 MB
```

## 9. 实验命名

输出目录建议：

```text
render_baseline
render_spatial_medium
render_spatial_aggressive
render_mean_medium
render_mean_aggressive
render_medoid_medium
render_medoid_aggressive
```

方法名：

```text
baseline
spatial_medium
spatial_aggressive
mean_medium
mean_aggressive
medoid_medium
medoid_aggressive
```

## 10. 测试命令模板

Baseline：

```bash
cd mmlphuman-master
python test.py --config ./config/avrex_lbn1.yaml --model_dir ./exp_baseline --out_dir ./render_baseline --data_dir ../avatarrex_lbn1
```

改进方案：

```bash
python experiments/representative_selection/test_selection.py \
  --config ./config/avrex_lbn1.yaml \
  --model_dir ./exp_baseline \
  --out_dir ./render_spatial_medium \
  --data_dir ../avatarrex_lbn1 \
  --selection spatial \
  --share_mode medium
```

其余组合：

```text
--selection spatial --share_mode aggressive
--selection mean    --share_mode medium
--selection mean    --share_mode aggressive
--selection medoid  --share_mode medium
--selection medoid  --share_mode aggressive
```

## 11. 存储和带宽统计

`count_selection_resources.py` 输出 CSV：

```text
method,param_count,fp32_mb,fp16_mb,int8_mb,fp32_mb_s_60fps,fp16_mb_s_60fps,int8_mb_s_60fps,param_reduction_percent
```

计算：

```python
fp32_mb = param_count * 4 / 1_000_000
fp16_mb = param_count * 2 / 1_000_000
int8_mb = param_count / 1_000_000
fp32_mb_s_60fps = fp32_mb * 60
fp16_mb_s_60fps = fp16_mb * 60
int8_mb_s_60fps = int8_mb * 60
reduction = (1 - param_count / 91_017_000) * 100
```

注意：

```text
空间中心代表和 medoid 代表使用相同参数量。
权重平均也使用相同参数量。
区别在共享权重数值来源，不在参数个数。
```

## 12. 渲染质量统计

`eval_selection_metrics.py` 输出 CSV：

```text
method,psnr,ssim,lpips,fid,fps,coeff_mse,coeff_mae
```

PSNR / SSIM / LPIPS / FID 对渲染图和 GT 计算。

Coeff MSE / MAE 对 MLP 输出系数计算：

```python
baseline_coeff = forward_baseline(params, pose)
test_coeff = forward_medium_or_aggressive(...)
coeff_mse = mean((test_coeff - baseline_coeff) ** 2)
coeff_mae = mean(abs(test_coeff - baseline_coeff))
```

可以对所有测试 pose 求平均。

## 13. 最终结果表

| 方法 | 参数量 | FP32 MB | FP16 MB | INT8 MB | FP32 MB/s@60 | FP16 MB/s@60 | INT8 MB/s@60 | 参数减少 | PSNR | SSIM | LPIPS | FID | FPS | Coeff MSE | Coeff MAE |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| baseline | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 0% | 实测 | 实测 | 实测 | 实测 | 实测 | 0 | 0 |
| spatial_medium | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 |
| spatial_aggressive | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 |
| mean_medium | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 |
| mean_aggressive | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 |
| medoid_medium | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 |
| medoid_aggressive | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 |

## 14. 执行注意事项

1. 不训练任何新模型。
2. 所有方案加载同一个原版 checkpoint。
3. 不用预测指标代替真实指标。
4. 权重平均策略生成虚拟权重，medoid 和空间中心策略选择真实 MLP 权重。
5. 如果测试脚本需要复制原 `test.py` 或 `gaussian_model.py`，复制到实验目录后修改副本，不要改原文件。
6. 最终报告必须同时写存储、带宽、Coeff MSE、PSNR、SSIM、LPIPS、FID、FPS。

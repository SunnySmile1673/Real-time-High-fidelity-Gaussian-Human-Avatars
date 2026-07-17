# 代表 MLP 语义分层共享推理测试方案 Codex 执行版

本文件是给 Codex 执行实验时使用的操作说明。用户明确要求：不修改任何训练过程，不重新训练 avatar，不训练新的共享 MLP。Baseline、适中方案、激进方案全部使用同一个训练好的原版 checkpoint。两种改进方案只在推理阶段用“代表 MLP”的层参数替换部分共享层。

## 1. 实验目标

原版模型中，300 个 spatially distributed MLP 各自保存完整参数：

```text
63 -> 512 -> 256 -> 256 -> 256 -> 30
```

每个 MLP 参数量：

```text
L1: 63  -> 512 = 32,768
L2: 512 -> 256 = 131,328
L3: 256 -> 256 = 65,792
L4: 256 -> 256 = 65,792
L5: 256 -> 30  = 7,710
合计: 303,390
```

300 个 MLP 总参数量：

```text
91,017,000 参数
FP32 约 364 MB
```

本实验验证两种推理替换方案：

```text
适中方案:
Root 共享 L1+L2，使用全局代表 MLP 的 L1+L2
身体部位共享 L3，使用该部位代表 MLP 的 L3
每个 MLP 保留自己的 L4+L5

激进方案:
Root 共享 L1+L2+L3，使用全局代表 MLP 的 L1+L2+L3
身体部位共享 L4，使用该部位代表 MLP 的 L4
每个 MLP 保留自己的 L5
```

## 2. 严格限制

不要修改训练流程。不要运行新的训练。不要改这些原始源码文件：

```text
mmlphuman-master/scene/gaussian_model.py
mmlphuman-master/scene/mlp.py
mmlphuman-master/scene/scene.py
mmlphuman-master/train.py
mmlphuman-master/test.py
```

只新增实验文件：

```text
mmlphuman-master/experiments/representative_mlp/
```

## 3. 需要新增的文件

```text
mmlphuman-master/experiments/representative_mlp/representative_inference.py
mmlphuman-master/experiments/representative_mlp/test_representative.py
mmlphuman-master/experiments/representative_mlp/count_representative_params.py
mmlphuman-master/experiments/representative_mlp/eval_render_metrics.py
mmlphuman-master/experiments/representative_mlp/config_representative_medium.yaml
mmlphuman-master/experiments/representative_mlp/config_representative_aggressive.yaml
```

`test_representative.py` 可以复制原 `test.py`，只改模型加载后 MLP 推理函数的调用。不要修改原 `test.py`。

## 4. 共同 Baseline

Baseline 使用同一个原版 checkpoint 和原始推理：

```bash
cd mmlphuman-master
python test.py --config ./config/avrex_lbn1.yaml --model_dir ./exp_baseline --out_dir ./render_baseline --data_dir ../avatarrex_lbn1
```

适中方案和激进方案都必须加载：

```text
./exp_baseline
```

不要为两种方案分别训练或生成不同 checkpoint。

## 5. 语义标签生成

每个 MLP 对应一个 anchor 点 `xyz_ft[j]`。用已有 LBS 权重场给每个 anchor 贴身体部位标签。

复用：

```python
from utils.smpl_utils import interpolate_skinningfield
```

语义部位：

```text
0 torso
1 head_neck
2 left_arm
3 right_arm
4 left_leg
5 right_leg
```

函数：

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

## 6. 代表 MLP 选择

全局代表 MLP：

```text
在全部 300 个 anchor 中，选择距离所有 anchor 坐标均值最近的 anchor。
```

每个身体部位代表 MLP：

```text
对每个 part:
  找出 anchor_part_id == part 的所有 anchor
  计算这些 anchor 的坐标均值 centroid
  选择距离 centroid 最近的 anchor 作为该 part 的代表 MLP
```

函数建议：

```python
def choose_representative_ids(xyz_ft, anchor_part_id, num_parts=6):
    global_centroid = xyz_ft.mean(dim=0)
    global_rep_id = torch.argmin(torch.norm(xyz_ft - global_centroid, dim=-1)).item()

    part_rep_ids = []
    for pid in range(num_parts):
        ids = torch.nonzero(anchor_part_id == pid, as_tuple=False).reshape(-1)
        if len(ids) == 0:
            part_rep_ids.append(global_rep_id)
            continue
        pts = xyz_ft[ids]
        centroid = pts.mean(dim=0)
        local = torch.argmin(torch.norm(pts - centroid, dim=-1))
        part_rep_ids.append(ids[local].item())
    return global_rep_id, torch.tensor(part_rep_ids, device=xyz_ft.device)
```

## 7. 核心推理替换函数

新增 `representative_inference.py`。

输入：

```text
params: 原版 encoder_feat_params
pose: [63]
anchor_part_id: [300]
global_rep_id: int
part_rep_ids: [6]
share_mode: baseline / medium / aggressive
```

输出：

```text
[300, 30] coefficients
```

需要实现：

```python
def linear(weight, bias, x):
    return torch.einsum("dc,c->d", weight, x) + bias


def batched_linear(weight, bias, x):
    return torch.einsum("kdc,kc->kd", weight, x) + bias


def representative_vmap_mlp(params, pose, anchor_part_id, global_rep_id, part_rep_ids, share_mode):
    n_anchor = params["layers.0.weight"].shape[0]

    if share_mode == "baseline":
        x = pose[None].tile([n_anchor, 1])
        i = 0
        while f"layers.{i}.weight" in params:
            x = batched_linear(params[f"layers.{i}.weight"], params[f"layers.{i}.bias"], x)
            if f"layers.{i+2}.weight" in params:
                x = torch.relu(x)
            i += 2
        return x

    if share_mode == "medium":
        x = linear(params["layers.0.weight"][global_rep_id], params["layers.0.bias"][global_rep_id], pose)
        x = torch.relu(x)
        x = linear(params["layers.2.weight"][global_rep_id], params["layers.2.bias"][global_rep_id], x)
        x = torch.relu(x)

        part_x = []
        for pid in range(len(part_rep_ids)):
            rid = int(part_rep_ids[pid])
            y = linear(params["layers.4.weight"][rid], params["layers.4.bias"][rid], x)
            y = torch.relu(y)
            part_x.append(y)
        x = torch.stack(part_x, dim=0)[anchor_part_id]

        x = batched_linear(params["layers.6.weight"], params["layers.6.bias"], x)
        x = torch.relu(x)
        x = batched_linear(params["layers.8.weight"], params["layers.8.bias"], x)
        return x

    if share_mode == "aggressive":
        x = linear(params["layers.0.weight"][global_rep_id], params["layers.0.bias"][global_rep_id], pose)
        x = torch.relu(x)
        x = linear(params["layers.2.weight"][global_rep_id], params["layers.2.bias"][global_rep_id], x)
        x = torch.relu(x)
        x = linear(params["layers.4.weight"][global_rep_id], params["layers.4.bias"][global_rep_id], x)
        x = torch.relu(x)

        part_x = []
        for pid in range(len(part_rep_ids)):
            rid = int(part_rep_ids[pid])
            y = linear(params["layers.6.weight"][rid], params["layers.6.bias"][rid], x)
            y = torch.relu(y)
            part_x.append(y)
        x = torch.stack(part_x, dim=0)[anchor_part_id]

        x = batched_linear(params["layers.8.weight"], params["layers.8.bias"], x)
        return x

    raise ValueError(f"Unknown share_mode: {share_mode}")
```

## 8. 如何接入测试

在新增 `test_representative.py` 中复制原测试逻辑。模型仍用原版 `load_model(args.model_dir)` 加载。

推荐做法：复制 `scene/gaussian_model.py` 为新增实验模型文件也可以，但不能改原文件。实验模型只改 `get_encoded_feature`：

```python
features = self.get_joint_features
features = representative_vmap_mlp(
    self.encoder_feat_params,
    features,
    self.anchor_part_id,
    self.global_rep_id,
    self.part_rep_ids,
    self.share_mode,
)
```

如果 checkpoint 没有保存 `weights_grid_info`，则在 `test_representative.py` 中从数据目录重新读取：

```text
{data_dir}/gaussian/lbs_weights_grid.npz
```

## 9. 适中方案测试命令

```bash
cd mmlphuman-master
python experiments/representative_mlp/test_representative.py \
  --config experiments/representative_mlp/config_representative_medium.yaml \
  --model_dir ./exp_baseline \
  --out_dir ./render_representative_medium \
  --data_dir ../avatarrex_lbn1 \
  --share_mode medium
```

## 10. 激进方案测试命令

```bash
cd mmlphuman-master
python experiments/representative_mlp/test_representative.py \
  --config experiments/representative_mlp/config_representative_aggressive.yaml \
  --model_dir ./exp_baseline \
  --out_dir ./render_representative_aggressive \
  --data_dir ../avatarrex_lbn1 \
  --share_mode aggressive
```

## 11. 参数量统计

`count_representative_params.py` 输出：

```text
method,param_count,fp32_mb,fp16_mb,int8_mb,param_reduction_percent
```

Baseline：

```text
91,017,000 参数
```

适中方案：

```text
Root 1*(L1+L2): 164,096
Part 6*L3: 394,752
Anchor 300*(L4+L5): 22,050,600
Total: 22,609,448
```

激进方案：

```text
Root 1*(L1+L2+L3): 229,888
Part 6*L4: 394,752
Anchor 300*L5: 2,313,000
Total: 2,937,640
```

## 12. 渲染质量评估

`eval_render_metrics.py` 比较：

```text
render_baseline/result                    vs render_baseline/gt
render_representative_medium/result      vs render_representative_medium/gt
render_representative_aggressive/result  vs render_representative_aggressive/gt
```

输出：

```text
method,psnr,ssim,lpips,fid,fps
```

额外建议输出 coefficient 误差：

```text
method,coeff_mse,coeff_mae
```

## 13. 最终汇总表

| 方法 | MLP 参数量 | FP32 MB | FP16 MB | INT8 MB | 参数减少 | Coeff MSE | Coeff MAE | PSNR | SSIM | LPIPS | FID | FPS |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Baseline | 实测 | 实测 | 实测 | 实测 | 0% | 0 | 0 | 实测 | 实测 | 实测 | 实测 | 实测 |
| 代表 MLP 适中方案 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 |
| 代表 MLP 激进方案 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 |

## 14. 重要注意事项

1. 不要运行训练脚本来生成适中或激进模型。
2. 两种方案必须加载同一个原版 checkpoint。
3. 代表 MLP 的选择要固定保存，避免不同测试运行中代表不同。
4. 代表 MLP 替换会造成 hidden feature 分布不匹配，这是本实验要真实测量的问题。
5. 不要用估计指标替代真实渲染指标。
6. 参数存储统计只统计 MLP encoder 权重时，报告必须明确写“只统计 MLP encoder 权重”。

# 语义分层共享 MLP 实验方案 Codex 执行版

本文件是给 Codex 执行实验时使用的操作说明。目标是在不修改原始源码文件的前提下，通过新增文件实现两种语义分层共享 MLP 方案，并与同一个 baseline 比较参数存储变化和真实渲染质量指标。

## 1. 实验目标

当前原始实现中，300 个 spatially distributed MLP 各自保存一套完整参数：

```text
63 -> 512 -> 256 -> 256 -> 256 -> 30
```

每个 MLP 参数量：

```text
L1: 63  -> 512   = 32,768
L2: 512 -> 256   = 131,328
L3: 256 -> 256   = 65,792
L4: 256 -> 256   = 65,792
L5: 256 -> 30    = 7,710
合计: 303,390
```

300 个 MLP 总参数量：

```text
303,390 * 300 = 91,017,000
FP32 约 364 MB
```

本实验实现两种方案：

```text
适中方案: Root 共享 L1+L2，身体部位共享 L3，每个 MLP 单独 L4+L5
激进方案: Root 共享 L1+L2+L3，身体部位共享 L4，每个 MLP 单独 L5
```

实验只如实汇报测试数据，不设置通过门槛。

## 2. 不能修改的文件

不要直接编辑以下原始源码：

```text
mmlphuman-master/scene/gaussian_model.py
mmlphuman-master/scene/mlp.py
mmlphuman-master/scene/scene.py
mmlphuman-master/train.py
mmlphuman-master/test.py
```

所有新增实验代码放在：

```text
mmlphuman-master/experiments/semantic_shared/
```

## 3. 需要新增的文件

新增以下文件：

```text
mmlphuman-master/experiments/semantic_shared/semantic_mlp.py
mmlphuman-master/experiments/semantic_shared/semantic_gaussian_model.py
mmlphuman-master/experiments/semantic_shared/train_semantic.py
mmlphuman-master/experiments/semantic_shared/test_semantic.py
mmlphuman-master/experiments/semantic_shared/eval_render_metrics.py
mmlphuman-master/experiments/semantic_shared/count_params.py
mmlphuman-master/experiments/semantic_shared/config_medium.yaml
mmlphuman-master/experiments/semantic_shared/config_aggressive.yaml
```

建议 `semantic_gaussian_model.py` 复制原 `scene/gaussian_model.py` 的完整内容，然后只改 Pose encoder 相关逻辑。`train_semantic.py` 复制原 `train.py`，只改 GaussianModel import。`test_semantic.py` 复制原 `test.py`，只改模型加载逻辑。

## 4. 共同 Baseline

Baseline 使用原始源码，不做任何共享改动。

训练：

```bash
cd mmlphuman-master
python train.py --config ./config/avrex_lbn1.yaml --data_dir ../avatarrex_lbn1 --out_dir ./exp_baseline
```

渲染：

```bash
python test.py --config ./config/avrex_lbn1.yaml --model_dir ./exp_baseline --out_dir ./render_baseline --data_dir ../avatarrex_lbn1
```

Baseline 是两个改进方案共同使用的唯一对照组。

## 5. 语义标签生成

每个 MLP 对应一个 anchor 点 `xyz_ft[j]`。语义标签由该 anchor 点的 LBS 主骨骼权重决定。

复用已有函数：

```python
from utils.smpl_utils import interpolate_skinningfield
```

在 `semantic_gaussian_model.py` 新增：

```python
def build_anchor_part_id(self, xyz_ft):
    anchor_lbs = interpolate_skinningfield(self.weights_grid_info, xyz_ft)
    anchor_joint_id = torch.argmax(anchor_lbs, dim=-1)

    joint_to_part = torch.tensor([
        0,  # pelvis -> torso
        4,  # left_hip -> left_leg
        5,  # right_hip -> right_leg
        0,  # spine1 -> torso
        4,  # left_knee -> left_leg
        5,  # right_knee -> right_leg
        0,  # spine2 -> torso
        4,  # left_ankle -> left_leg
        5,  # right_ankle -> right_leg
        0,  # spine3 -> torso
        4,  # left_foot -> left_leg
        5,  # right_foot -> right_leg
        1,  # neck -> head_neck
        2,  # left_collar -> left_arm
        3,  # right_collar -> right_arm
        1,  # head -> head_neck
        2,  # left_shoulder -> left_arm
        3,  # right_shoulder -> right_arm
        2,  # left_elbow -> left_arm
        3,  # right_elbow -> right_arm
        2,  # left_wrist -> left_arm
        3,  # right_wrist -> right_arm
        2,
        3,
    ], device=xyz_ft.device)

    return joint_to_part[anchor_joint_id]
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

在实验版模型中，`xyz_ft` 转为 CUDA 后执行：

```python
self.anchor_part_id = self.build_anchor_part_id(xyz_ft)
```

在 `capture()` 中保存：

```python
'anchor_part_id': self.anchor_part_id,
```

在 `restore()` 中恢复：

```python
self.anchor_part_id = loader('anchor_part_id')
```

## 6. 适中方案实现

### 6.1 网络结构

```text
Root 共享: L1 + L2
身体部位共享: L3
每个 MLP 单独: L4 + L5
```

展开：

```text
pose 63
 -> shared root: 63 -> 512 -> 256
 -> part branch: 6 套 256 -> 256
 -> anchor head: 300 套 256 -> 256 -> 30
```

### 6.2 `semantic_mlp.py` 中新增

```python
import torch
from torch import nn


class MediumSemanticEncoder(nn.Module):
    def __init__(self, num_anchors=300, num_parts=6, out_dim=30):
        super().__init__()
        self.root = nn.Sequential(
            nn.Linear(63, 512),
            nn.ReLU(),
            nn.Linear(512, 256),
            nn.ReLU(),
        )
        self.part = nn.ModuleList([
            nn.Sequential(
                nn.Linear(256, 256),
                nn.ReLU(),
            )
            for _ in range(num_parts)
        ])
        self.anchor_l4 = nn.Parameter(torch.empty(num_anchors, 256, 256))
        self.anchor_b4 = nn.Parameter(torch.empty(num_anchors, 256))
        self.anchor_l5 = nn.Parameter(torch.empty(num_anchors, out_dim, 256))
        self.anchor_b5 = nn.Parameter(torch.empty(num_anchors, out_dim))
        self.reset_parameters()

    def reset_parameters(self):
        nn.init.kaiming_uniform_(self.anchor_l4, a=5 ** 0.5)
        nn.init.kaiming_uniform_(self.anchor_l5, a=5 ** 0.5)
        nn.init.zeros_(self.anchor_b4)
        nn.init.zeros_(self.anchor_b5)

    def forward(self, pose, anchor_part_id):
        z = self.root(pose)
        part_feats = torch.stack([branch(z) for branch in self.part], dim=0)
        x = part_feats[anchor_part_id]
        x = torch.einsum("kdc,kc->kd", self.anchor_l4, x) + self.anchor_b4
        x = torch.relu(x)
        x = torch.einsum("kdc,kc->kd", self.anchor_l5, x) + self.anchor_b5
        return x
```

### 6.3 替换实验版模型中的 Pose encoder

原始代码中使用：

```python
self.encoder_feat_params
self.encoder_feat_model_meta
vmap_mlp(...)
```

实验版改为：

```python
self.semantic_encoder = MediumSemanticEncoder(
    num_anchors=len(xyz_ft),
    num_parts=6,
    out_dim=self.num_basis + self.num_vt_basis,
).cuda()
```

`get_encoded_feature` 改为：

```python
features = self.get_joint_features
features = self.semantic_encoder(features, self.anchor_part_id)
```

训练优化器中新增或替换：

```python
'semantic_encoder': AdamW(self.semantic_encoder.parameters(), args.encoder_lr, betas, eps, decay),
```

### 6.4 参数量

```text
Root L1+L2: 164,096
Part 6*L3: 394,752
Anchor 300*(L4+L5): 22,050,600
总计: 22,609,448
FP32: 约 90.4 MB
FP16: 约 45.2 MB
INT8: 约 22.6 MB
相对 baseline 减少约 75.2%
```

### 6.5 训练与渲染

训练：

```bash
python experiments/semantic_shared/train_semantic.py \
  --config experiments/semantic_shared/config_medium.yaml \
  --data_dir ../avatarrex_lbn1 \
  --out_dir ./exp_medium
```

渲染：

```bash
python experiments/semantic_shared/test_semantic.py \
  --config experiments/semantic_shared/config_medium.yaml \
  --model_dir ./exp_medium \
  --out_dir ./render_medium \
  --data_dir ../avatarrex_lbn1
```

## 7. 激进方案实现

### 7.1 网络结构

```text
Root 共享: L1 + L2 + L3
身体部位共享: L4
每个 MLP 单独: L5
```

展开：

```text
pose 63
 -> shared root: 63 -> 512 -> 256 -> 256
 -> part branch: 6 套 256 -> 256
 -> anchor head: 300 套 256 -> 30
```

### 7.2 `semantic_mlp.py` 中新增

```python
class AggressiveSemanticEncoder(nn.Module):
    def __init__(self, num_anchors=300, num_parts=6, out_dim=30):
        super().__init__()
        self.root = nn.Sequential(
            nn.Linear(63, 512),
            nn.ReLU(),
            nn.Linear(512, 256),
            nn.ReLU(),
            nn.Linear(256, 256),
            nn.ReLU(),
        )
        self.part = nn.ModuleList([
            nn.Sequential(
                nn.Linear(256, 256),
                nn.ReLU(),
            )
            for _ in range(num_parts)
        ])
        self.anchor_l5 = nn.Parameter(torch.empty(num_anchors, out_dim, 256))
        self.anchor_b5 = nn.Parameter(torch.empty(num_anchors, out_dim))
        self.reset_parameters()

    def reset_parameters(self):
        nn.init.kaiming_uniform_(self.anchor_l5, a=5 ** 0.5)
        nn.init.zeros_(self.anchor_b5)

    def forward(self, pose, anchor_part_id):
        z = self.root(pose)
        part_feats = torch.stack([branch(z) for branch in self.part], dim=0)
        x = part_feats[anchor_part_id]
        x = torch.einsum("kdc,kc->kd", self.anchor_l5, x) + self.anchor_b5
        return x
```

### 7.3 替换实验版模型中的 Pose encoder

```python
self.semantic_encoder = AggressiveSemanticEncoder(
    num_anchors=len(xyz_ft),
    num_parts=6,
    out_dim=self.num_basis + self.num_vt_basis,
).cuda()
```

`get_encoded_feature` 和优化器修改与适中方案一致。

### 7.4 参数量

```text
Root L1+L2+L3: 229,888
Part 6*L4: 394,752
Anchor 300*L5: 2,313,000
总计: 2,937,640
FP32: 约 11.8 MB
FP16: 约 5.9 MB
INT8: 约 2.9 MB
相对 baseline 减少约 96.8%
```

### 7.5 训练与渲染

训练：

```bash
python experiments/semantic_shared/train_semantic.py \
  --config experiments/semantic_shared/config_aggressive.yaml \
  --data_dir ../avatarrex_lbn1 \
  --out_dir ./exp_aggressive
```

渲染：

```bash
python experiments/semantic_shared/test_semantic.py \
  --config experiments/semantic_shared/config_aggressive.yaml \
  --model_dir ./exp_aggressive \
  --out_dir ./render_aggressive \
  --data_dir ../avatarrex_lbn1
```

## 8. 参数量统计脚本要求

`count_params.py` 需要对三种模型输出统一 CSV：

```text
method,param_count,fp32_mb,fp16_mb,int8_mb,param_reduction_percent
```

统计范围必须明确：

```text
只统计 MLP encoder 相关参数
```

Baseline 的 MLP 参数来自：

```text
encoder_feat_params
```

改进方案的 MLP 参数来自：

```text
semantic_encoder
```

计算公式：

```python
fp32_mb = param_count * 4 / 1_000_000
fp16_mb = param_count * 2 / 1_000_000
int8_mb = param_count * 1 / 1_000_000
param_reduction_percent = (1 - param_count / baseline_param_count) * 100
```

## 9. 渲染质量统计脚本要求

`eval_render_metrics.py` 需要比较：

```text
render_baseline/result     vs render_baseline/gt
render_medium/result       vs render_medium/gt
render_aggressive/result   vs render_aggressive/gt
```

输出：

```text
method,psnr,ssim,lpips,fid,fps
```

指标说明：

```text
PSNR: 越高越好
SSIM: 越高越好
LPIPS: 越低越好
FID: 越低越好
FPS: 越高越好
```

不要用估计值代替真实结果。SSIM、PSNR、LPIPS、FID 必须由实际渲染图和 GT 图计算。

## 10. 最终汇总表格式

最终实验报告输出如下表：

| 方法 | MLP 参数量 | FP32 MB | FP16 MB | INT8 MB | 参数减少 | PSNR | SSIM | LPIPS | FID | FPS |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Baseline | 实测 | 实测 | 实测 | 实测 | 0% | 实测 | 实测 | 实测 | 实测 | 实测 |
| 适中方案 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 |
| 激进方案 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 |

另输出相对 baseline 的差值：

| 方法 | Δ参数量 | ΔFP32 MB | ΔPSNR | ΔSSIM | ΔLPIPS | ΔFID | ΔFPS |
|---|---:|---:|---:|---:|---:|---:|---:|
| 适中方案 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 |
| 激进方案 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 | 实测 |

## 11. 实验一致性要求

三组实验必须保持一致：

```text
同一个数据集
同一个训练/测试划分
同一个随机种子
同一个训练 iteration
同一个 Gaussian 数量 200K
同一个 anchor 数量 300
同一个 control point 数量 10K
同一个 basis 数 B=15
同一组测试帧和相机
```

先跑 baseline，再跑适中方案，最后跑激进方案。两个改进方案共用同一个 baseline，不要为每个方案各自重训不同 baseline。

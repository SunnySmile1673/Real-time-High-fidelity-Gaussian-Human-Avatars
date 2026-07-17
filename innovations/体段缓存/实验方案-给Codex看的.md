# 体段缓存实验方案（给 Codex 看的）

## 1. 任务目标

在当前仓库中新增一个独立软件实验，验证“体段缓存”：

```text
Part-aware Runtime Pose Coefficient Cache
```

中文简称：

```text
体段缓存
```

本实验不修改训练流程，不重新训练模型，不改 checkpoint。只在推理端模拟硬件行为：

```text
对低频高占比体段维护在线姿态缓存。
姿态相似时复用或插值历史 anchor MLP 输出系数。
缓存 miss 时回退原始 MLP 精确计算，并写入缓存。
```

必须输出 baseline 和三种配置的收益与代价：

1. `baseline`
2. `cache_safe`
3. `cache_medium`
4. `cache_aggressive`

## 2. 实验边界

### 2.1 不能做的事

1. 不修改 `mmlphuman-master` 主源码。
2. 不重新训练。
3. 不改 checkpoint 权重。
4. 不缓存最终 RGB 图像。
5. 不把 Python FPS 直接解释为硬件 FPS。

### 2.2 可以做的事

1. 新增 standalone 实验脚本。
2. 通过 monkey patch 或 wrapper 拦截 `get_encoded_feature` / `vmap_mlp` 输出。
3. 缓存 anchor MLP 输出系数 `[F, 30]` 的局部切片。
4. 记录硬件带宽模型中的 L4/L5 权重读取量。
5. 渲染图片并计算质量指标。

## 3. 新增文件位置

所有新增实验文件放在：

```text
D:\aWORK\aYDXS\3dgs-2\avatar\创新点实验\123
```

建议结构：

```text
代码/
  runtime_part_pose_cache.py
  run_runtime_part_pose_cache_experiment.py
results/
  summary.csv
  summary.json
  per_frame.csv
  cache_trace.csv
  bandwidth_trace.csv
  config_used.json
renders/
  baseline/
  cache_safe/
  cache_medium/
  cache_aggressive/
figures/
  bandwidth_curve.png
  hit_rate_curve.png
  comparison_*.png
logs/
实验报告-体段缓存.md
```

## 4. 关键参考文件

原始模型路径：

```text
mmlphuman-master/scene/mlp.py
mmlphuman-master/scene/gaussian_model.py
mmlphuman-master/test.py
```

已有实验代码可参考：

```text
创新点实验/部位级共享+插值补全/代码/part_async_inference.py
创新点实验/部位级共享+插值补全/代码/run_part_async_experiment.py
mmlphuman-master/experiments/representative_mlp/representative_inference.py
mmlphuman-master/experiments/representative_mlp/eval_render_metrics.py
```

已有统计文件：

```text
body_part_gaussian_counts.csv
param_counts.csv
render_metrics.csv
```

## 5. 固定资源统计

从 `body_part_gaussian_counts.csv` 读取或直接使用以下常量：

```python
PART_STATS = {
    "torso": {
        "gaussian_count": 6164,
        "gaussian_percent": 30.8200,
        "anchor_count": 94,
        "l4_l5_weight_mb": 27.636752,
    },
    "head_neck": {
        "gaussian_count": 1788,
        "gaussian_percent": 8.9400,
        "anchor_count": 27,
        "l4_l5_weight_mb": 7.938216,
    },
    "left_arm": {
        "gaussian_count": 2092,
        "gaussian_percent": 10.4600,
        "anchor_count": 29,
        "l4_l5_weight_mb": 8.526232,
    },
    "right_arm": {
        "gaussian_count": 2143,
        "gaussian_percent": 10.7150,
        "anchor_count": 31,
        "l4_l5_weight_mb": 9.114248,
    },
    "left_leg": {
        "gaussian_count": 3927,
        "gaussian_percent": 19.6350,
        "anchor_count": 60,
        "l4_l5_weight_mb": 17.640480,
    },
    "right_leg": {
        "gaussian_count": 3886,
        "gaussian_percent": 19.4300,
        "anchor_count": 59,
        "l4_l5_weight_mb": 17.346472,
    },
}

BASELINE_L4_L5_WEIGHT_MB = 88.202400
BASELINE_BANDWIDTH_MBPS_60FPS = BASELINE_L4_L5_WEIGHT_MB * 60.0
```

torso + 双腿合计：

```text
anchor_count = 213 / 300 = 71.0%
gaussian_percent = 69.885%
l4_l5_weight_mb = 62.623704 MB/frame
```

## 6. baseline 定义

### 6.1 baseline 软件运行

`baseline` 必须每帧运行原始 MLP 输出：

```text
pose -> vmap_mlp -> encoded_feature [300,30] -> 后续 Gaussian 参数 -> gsplat
```

不得复用历史系数。

### 6.2 baseline 硬件带宽模型

按当前硬件 baseline：

```text
L1/L2 全局共享
L3 部位共享
L4/L5 anchor 个性层片外读取
```

每帧 L4/L5 权重读取：

```text
88.202400 MB/frame
```

所有新配置的带宽收益都相对这个值计算。

## 7. 三种参数配置

### 7.1 cache_safe

```python
CACHE_SAFE = {
    "name": "cache_safe",
    "cached_parts": ["torso"],
    "exact_parts": ["head_neck", "left_arm", "right_arm", "left_leg", "right_leg"],
    "entries_per_part": {"torso": 8},
    "knn_k": 1,
    "use_interpolation": False,
    "pose_distance_threshold": "strict",
    "force_refresh_interval": 4,
    "max_force_refresh_interval": 6,
    "motion_gate": True,
    "motion_gate_level": "strict",
}
```

预期：

```text
avg_weight_mb_per_frame: 60-70
reduction_vs_baseline: 1.25x-1.47x
PSNR drop: < 0.02 dB
```

### 7.2 cache_medium

```python
CACHE_MEDIUM = {
    "name": "cache_medium",
    "cached_parts": ["torso", "left_leg", "right_leg"],
    "exact_parts": ["head_neck", "left_arm", "right_arm"],
    "entries_per_part": {
        "torso": 16,
        "left_leg": 12,
        "right_leg": 12,
    },
    "knn_k": 3,
    "use_interpolation": True,
    "interpolation": "inverse_pose_distance",
    "pose_distance_threshold": "medium",
    "force_refresh_interval": 8,
    "max_force_refresh_interval": 12,
    "motion_gate": True,
    "motion_gate_level": "medium",
}
```

预期：

```text
avg_weight_mb_per_frame: 35-45
reduction_vs_baseline: 1.96x-2.52x
PSNR drop: 0.02-0.10 dB
```

该配置是主推荐配置。

### 7.3 cache_aggressive

```python
CACHE_AGGRESSIVE = {
    "name": "cache_aggressive",
    "cached_parts": ["torso", "left_leg", "right_leg", "head_neck", "left_arm", "right_arm"],
    "always_exact_if_fast_motion": ["left_arm", "right_arm"],
    "entries_per_part": {
        "torso": 32,
        "left_leg": 24,
        "right_leg": 24,
        "head_neck": 12,
        "left_arm": 8,
        "right_arm": 8,
    },
    "knn_k": 4,
    "use_interpolation": True,
    "interpolation": "inverse_pose_distance",
    "pose_distance_threshold": "loose",
    "force_refresh_interval": 16,
    "max_force_refresh_interval": 20,
    "motion_gate": True,
    "motion_gate_level": "loose",
}
```

预期：

```text
avg_weight_mb_per_frame: 22-35
reduction_vs_baseline: 2.52x-4.01x
PSNR drop: 0.10-0.30 dB
```

## 8. 姿态 key 设计

不要直接用整个人 63 维 pose 给所有部位共享一个距离。每个部位使用局部关节子集。

建议第一版：

```python
PART_POSE_JOINTS = {
    "torso": ["pelvis", "spine1", "spine2", "spine3", "neck"],
    "head_neck": ["neck", "head"],
    "left_arm": ["left_shoulder", "left_elbow", "left_wrist"],
    "right_arm": ["right_shoulder", "right_elbow", "right_wrist"],
    "left_leg": ["left_hip", "left_knee", "left_ankle"],
    "right_leg": ["right_hip", "right_knee", "right_ankle"],
}
```

如果当前代码没有关节名字映射，可以使用 SMPL pose 的 index 切片，并在代码注释中写明映射假设。

姿态距离：

```python
distance = weighted_l2(current_part_pose, cached_part_pose)
```

motion gate：

```python
pose_velocity = weighted_l2(current_part_pose, previous_part_pose)
if pose_velocity > velocity_threshold:
    force_miss_for_this_part = True
```

## 9. Runtime cache entry

每个部位维护独立 cache。

```python
class CacheEntry:
    part_name: str
    pose_key: torch.Tensor
    coeff: torch.Tensor  # shape [part_anchor_count, 30]
    age: int
    hit_count: int
    frame_id: int
```

命中逻辑：

```text
1. 计算当前 part pose_key。
2. 和该 part cache 里所有 pose_key 做距离。
3. 取 top-K 最近项。
4. 如果最近距离小于阈值，并且未触发 motion gate，则 hit。
5. K=1 时直接复用 coeff。
6. K>1 时按距离反比插值 coeff。
7. 如果 miss，使用原始 MLP 输出中的该 part anchor coeff，并写入/替换 cache。
```

替换策略：

```text
第一版使用 LRU。
不要对 coeff 做滑动平均。
pose_key 可以不更新，保持真实历史姿态。
```

## 10. 如何获取 anchor part id

优先复用已有 representative / 部位级实验中的部位划分逻辑。

若已有 `representative_ids_*.json` 或 part id 生成函数可用，优先使用。

第一版允许使用固定 part anchor 数模拟带宽，但渲染实验必须有真实 anchor id 到 part 的映射。

需要输出：

```text
anchor_part_id: shape [300]
part_anchor_indices: dict[str, LongTensor]
```

检查项：

```text
sum(len(indices) for part in parts) == 300
每个 part 的 anchor 数应接近：
torso 94
head_neck 27
left_arm 29
right_arm 31
left_leg 60
right_leg 59
```

## 11. 推荐实现方式

第一版不要改 `scene/mlp.py`。

建议在实验 runner 中包装 MLP 输出：

```text
1. 正常调用原始 get_encoded_feature 得到 exact_feature [300,30]。
2. 对 baseline：直接使用 exact_feature。
3. 对 cache variants：根据 cache hit/miss 生成 cached_feature。
4. 临时替换 GaussianModel.cache_dict["get_encoded_feature"] = cached_feature。
5. 继续调用 get_encoded_feature_gsparam_weight / get_dxyz_vt / render。
```

注意：如果某帧 cache hit，本来硬件不需要运行该部位 MLP；但软件中为了得到 exact_feature 可能仍计算了全量 MLP。需要在带宽模型里按 cache hit/miss 统计，而不是按 Python 实际是否调用 MLP 统计。

更进一步的第二版可以只计算 miss 部位的 MLP，但第一版以验证质量和带宽模型为主。

## 12. 每帧带宽模型

对每一帧、每个 part：

```python
if part is exact_part:
    read_mb += PART_STATS[part]["l4_l5_weight_mb"]
elif part_cache_miss:
    read_mb += PART_STATS[part]["l4_l5_weight_mb"]
else:
    read_mb += 0.0
```

baseline 每帧：

```python
read_mb = BASELINE_L4_L5_WEIGHT_MB
```

输出：

```text
avg_weight_mb_per_frame
peak_weight_mb_per_frame
p95_weight_mb_per_frame
peak_bandwidth_MBps@60 = peak_weight_mb_per_frame * 60
avg_bandwidth_MBps@60 = avg_weight_mb_per_frame * 60
reduction_avg = BASELINE_L4_L5_WEIGHT_MB / avg_weight_mb_per_frame
reduction_peak = BASELINE_L4_L5_WEIGHT_MB / peak_weight_mb_per_frame
```

## 13. 质量评估

每个 variant 渲染同一组连续帧。

必须输出：

```text
PSNR vs GT
SSIM vs GT
LPIPS vs GT optional
PSNR drop vs baseline
SSIM drop vs baseline
```

如果 GT 获取困难，至少输出：

```text
PSNR/SSIM vs baseline render
```

但最终主报告优先使用 GT。

## 14. Summary 表格式

`results/summary.csv` 至少包含：

```text
method
cached_parts
frames
psnr
ssim
lpips
fps
cache_hit_rate
torso_hit_rate
left_leg_hit_rate
right_leg_hit_rate
avg_weight_mb_per_frame
peak_weight_mb_per_frame
p95_weight_mb_per_frame
avg_bandwidth_MBps_60fps
peak_bandwidth_MBps_60fps
avg_reduction_vs_baseline
peak_reduction_vs_baseline
estimated_sram_kb
```

## 15. 预期结果

| method | cached parts | avg MB/frame | avg reduction | quality risk |
|---|---|---:|---:|---|
| baseline | none | 88.20 | 1.00x | none |
| cache_safe | torso | 60-70 | 1.25x-1.47x | very low |
| cache_medium | torso + legs | 35-45 | 1.96x-2.52x | low |
| cache_aggressive | torso + legs + head/arms | 22-35 | 2.52x-4.01x | medium |

## 16. 最终报告必须说明

报告中必须明确写：

```text
体段缓存不是训练时 PoseVocab。
它不学习新的 pose embedding，也不改变 MLP 权重。
它是在硬件/推理端维护的运行时姿态-系数缓存。
```

同时必须强调适用边界：

```text
该策略优先作用于躯干和腿等低频高资源体段。
对手臂、头颈等高频敏感部位保留精确 MLP 计算。
```

主推荐结论若实验结果符合预期，应写为：

```text
cache_medium 在小 SRAM 开销下覆盖约 70% 后层权重资源，
预计或实测显著降低 L4/L5 平均权重读取，
同时把质量损失控制在较小范围内。
```

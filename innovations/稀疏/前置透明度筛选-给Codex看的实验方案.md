# 前置透明度筛选实验方案（给 Codex 看的）

## 目标

实现并评估一种前置透明度稀疏化策略：

```text
pose feature / Anchor MLP
-> Anchor -> Gaussian feature
-> 只计算 opacity
-> opacity early mask
-> 只对非透明 Gaussian 继续 dxyz / LBS / SH / covariance / raster
```

统一假设 Gaussian 数量为 20000。

该方案需要和常规后置筛选方案对比，重点评估：

1. 是否可以在不完整计算 SH/color/covariance 的前提下提前删除透明 Gaussian。
2. 是否能节省 LBS 和后续渲染计算。
3. PSNR/SSIM/FPS/active count 的变化。

## 代码依据

关键源码：

- `mmlphuman-master/scene/gaussian_model.py`
- `get_encoded_feature`
- `get_encoded_feature_gsparam_weight`
- `get_opacity`
- `get_dxyz`
- `get_xyz`
- `render`

当前 opacity 计算逻辑：

```python
@property
def get_opacity(self):
    if not self.is_gsparam_bs:
        opacity = self.opacity_activation(self._opacity)
    else:
        features = self.get_encoded_feature_gsparam_weight
        dopacity = torch.einsum('nc,nc->n', features, self.opacity_bs)
        opacity = self._opacity + dopacity
        opacity = self.opacity_activation(opacity)
    return opacity
```

结论：

```text
opacity 不依赖 SH color
opacity 不依赖 camera view
opacity 不依赖 LBS posed xyz
若 is_gsparam_bs=True，则 opacity 依赖 pose feature
```

## 实验路线

### Route A: offline permanent transparent mask

对 checkpoint 和 pose set 做校准：

```text
for each pose:
    compute opacity[n]
alpha_max[n] = max opacity[n] over calibration poses
```

生成 mask：

```text
keep[n] = alpha_max[n] >= tau_alpha_max
```

阈值：

| name | tau_alpha_max |
---|---:|
| offline_ultra_safe | 1e-4 |
| offline_safe | 1e-3 |
| offline_aggressive | 1e-2 |

输出：

```text
alpha_max histogram
num_pruned
prune ratio
```

### Route B: online current-frame opacity early mask

每帧计算：

```text
features_anchor = get_encoded_feature()
features_gs = interpolate features to Gaussian by nbr_gsft / nbr_gsft_wght
dopacity = dot(features_gs, opacity_bs)
opacity = sigmoid(_opacity + dopacity)
mask_opacity = opacity >= tau
```

若 `is_gsparam_bs=False`：

```text
opacity = sigmoid(_opacity)
```

阈值：

| name | tau |
---|---:|
| online_safe | 0.001 |
| online_medium | 0.005 |
| online_aggressive | 0.01 |

## 推荐组合实验

| 实验名 | offline mask | online mask | LBS | 后置筛选 |
---|---|---|---|---|
| baseline | none | none | full or K baseline | none |
| opacity_offline_safe | 1e-3 | none | active only | none |
| opacity_online_safe | none | 0.001 | active only | view culling |
| opacity_online_medium | none | 0.005 | active only | view + contribution |
| opacity_combined_medium | 1e-4 | 0.005 | active only | view + contribution |
| opacity_aggressive | 1e-3 | 0.01 | active only | view + contribution |

注意：若当前代码不方便对 active 子集执行 LBS，可以先做两个阶段：

1. 只测 active ratio 和图像质量。
2. 再实现 active-only LBS / active-only render profiling。

## 计算收益估算

opacity 早筛成本：

```text
Anchor -> Gaussian feature interpolation: 20000 * 3 * 15 ~= 0.9M MAC
opacity dot product: 20000 * 15 ~= 0.3M MAC
total ~= 1.2M MAC
```

后续可节省：

| 稀疏率 | LBS dense saving | LBS K=4 saving | other attribute saving | raster input |
---:|---:|---:|---:|---:|
| 5% | 1.77M MAC | 0.14M MAC | 0.33M MAC | -5% |
| 10% | 3.54M MAC | 0.28M MAC | 0.66M MAC | -10% |
| 20% | 7.09M MAC | 0.56M MAC | 1.32M MAC | -20% |
| 30% | 10.63M MAC | 0.84M MAC | 1.98M MAC | -30% |

其中：

```text
LBS dense ~= 35.44M MAC for 20000 Gaussian
LBS K=4 ~= 2.8M MAC for 20000 Gaussian
other attribute basis ~= 6.6M MAC excluding opacity
```

## 画质风险预期

| 配置 | 预期稀疏率 | PSNR 预期 | SSIM 预期 | 风险点 |
---|---:|---:|---:|---|
| offline 1e-4 | 1-5% | ~0 dB | ~0 | 极低 |
| online 0.001 | 5-15% | <0.05 dB | <0.0005 | 很低 |
| online 0.005 | 10-20% | 0.05-0.15 dB | 0.0005-0.002 | 边缘/薄结构 |
| online 0.01 | 15-30% | 0.15-0.4 dB | >0.002 | 轮廓、衣褶、手部 |

## 需要记录的指标

每帧：

```text
num_total
num_after_offline
num_after_online_opacity
num_after_view
num_after_final
opacity_threshold
alpha histogram stats
render_time_ms
PSNR
SSIM
LPIPS if available
```

全局：

```text
mean active ratio
std active ratio
min/max active ratio
PSNR mean
SSIM mean
FPS mean
```

## 实现注意事项

1. 不要把 opacity 和 SH 混在一起。opacity 可以单独计算。
2. 如果 `get_encoded_feature_gsparam_weight` 会同时给 SH/scaling/rotation 使用，实验中要明确统计 opacity-only 分支的理论成本，而不要把完整属性分支算进去。
3. 如果先用 PyTorch mask 子集渲染，注意所有 tensor 需要同步 mask：

```text
means
covars
opacities
colors
```

4. 若 active-only LBS 难以快速实现，可先在全量 LBS 后应用 opacity mask 做画质评估，再用理论计算报告“若前置到 LBS 前可省的 MAC”。
5. 推荐先从 `tau=0.001` 开始，确认无明显画质损伤后再测试 `0.005` 和 `0.01`。

## 交付物

建议输出：

```text
创新点实验/稀疏/results/opacity_early_metrics.csv
创新点实验/稀疏/results/opacity_early_per_frame.csv
创新点实验/稀疏/results/opacity_histogram.csv
创新点实验/稀疏/results/opacity_early_summary.md
创新点实验/稀疏/figures/opacity_early_comparison_*.png
```

## 建议结论判据

如果满足：

```text
稀疏率 >= 10%
PSNR drop <= 0.15 dB
SSIM drop <= 0.002
```

则 online `alpha < 0.005` 可以作为主方案。

如果 `alpha < 0.001` 已能达到 5-10% 稀疏且 PSNR 基本不变，则可作为保守硬件模式。


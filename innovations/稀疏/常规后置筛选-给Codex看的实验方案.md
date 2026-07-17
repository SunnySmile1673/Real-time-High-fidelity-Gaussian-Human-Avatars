# 常规后置筛选实验方案（给 Codex 看的）

## 目标

在当前 MMLPHuman / 3D Gaussian avatar pipeline 中实现并评估一种常规渲染前稀疏化策略：

```text
全量 dxyz + 全量 LBS
-> LBS 后基于 posed xyz 做视角可见性筛选
-> 对 active Gaussian 计算 SH / opacity / scaling / rotation / covariance / color
-> raster 前基于 opacity 和 screen contribution 做二级筛选
```

统一假设 Gaussian 数量为 20000。

## 代码依据

重点阅读：

- `mmlphuman-master/scene/gaussian_model.py`
- `GaussianModel.get_xyz`
- `GaussianModel.get_opacity`
- `GaussianModel.get_sh`
- `GaussianModel.get_color`
- `GaussianModel.get_covariance`
- `GaussianModel.render`

当前 `render()` 中大致顺序是：

```python
sh = self.get_sh
covars = self.get_covariance(scaling_modifier)
override_color = self.get_color(cam_pos)
rasterization(
    means=self.get_xyz,
    opacities=self.get_opacity,
    colors=override_color,
    covars=covars,
)
```

实验需要重排或单独写 profiling/evaluation 路径：

1. 先取 `xyz = self.get_xyz`。
2. 基于 `xyz` 和 camera 参数生成 `mask_view`.
3. 对 mask 后的 Gaussian 子集计算或收集属性。
4. 再做 opacity/contribution mask。
5. 将最终子集传入 `gsplat.rasterization`。

## 实验变量

### 一级视角筛选

输入：

```text
posed xyz: [N, 3]
cam['w2c']: [4, 4]
cam['K']: [3, 3]
width, height
```

计算：

```text
x_cam = W2C @ [xyz, 1]
z = x_cam.z
u = fx * x_cam.x / z + cx
v = fy * x_cam.y / z + cy
```

Mask:

```text
z > near
u >= -margin
u < width + margin
v >= -margin
v < height + margin
```

实验档位：

| name | margin |
---|---:|
| view_conservative | 32 px |
| view_medium | 16 px |
| view_aggressive | 8 px |

可选半径版：

```text
r_approx = focal * max_scale / z
screen bbox overlap with image
```

### 二级透明度/贡献筛选

先计算当前帧 opacity：

```python
opacity = gaussians.get_opacity
```

如果使用半径：

```text
score = opacity * r_approx^2
```

实验档位：

| name | opacity threshold | score threshold |
---|---:|---:|
| post_conservative | 0.001 | very low |
| post_medium | 0.005 | medium |
| post_aggressive | 0.01 | high |

score threshold 先用分位数法校准：

```text
post_conservative: 删除 score 最低的 5%
post_medium: 删除 score 最低的 10-15%
post_aggressive: 删除 score 最低的 20-30%
```

## 需要记录的指标

每个实验配置记录：

```text
num_total
num_after_view
num_after_opacity
num_final
sparsity_view
sparsity_total
render_time_ms
fps
PSNR
SSIM
LPIPS 如果可用
```

额外建议记录：

```text
avg_radius
opacity threshold
score threshold
per-frame active count mean/std/min/max
```

## 建议实验表

| 实验名 | 一级筛选 | 二级筛选 | 目标稀疏率 |
---|---|---|---:|
| baseline | none | none | 0% |
| conventional_safe | margin=32 | alpha<0.001 | 5-15% |
| conventional_medium | margin=16 + radius bbox | alpha<0.005 + score | 15-30% |
| conventional_aggressive | margin=8 + radius bbox | alpha<0.01 + score | 30-45% |

## 预期结果

以 20000 Gaussian 为基线：

| 配置 | 预期 active | 预期收益 | 预期代价 |
---|---:|---|---|
| safe | 17000-19000 | 后端输入减少 5-15% | PSNR 约 0-0.05 dB |
| medium | 14000-17000 | 后端输入减少 15-30% | PSNR 约 0.05-0.15 dB |
| aggressive | 11000-14000 | 后端输入减少 30-45% | PSNR 约 0.15-0.4 dB |

注意：该方案不能节省 LBS 计算，因为 LBS 已经全量执行。若 LBS 使用 top-K 稀疏，需在报告中分开统计：

```text
LBS top-K savings
post-LBS visibility/contribution savings
```

## 实现注意事项

1. 不要直接只用中心点判断屏幕内。至少要用 margin；更好是用 `r_approx` 做 bbox overlap。
2. 二级筛选不要一开始使用固定 `score` 绝对阈值，先用分位数产生目标稀疏率，再回推阈值。
3. 对所有图片使用相同阈值，避免 per-frame 动态阈值导致评价口径不稳。
4. 需要输出对比图，尤其检查手、脸、衣服边缘和人体轮廓。
5. 若出现闪烁，增加 hysteresis 或 margin。

## 交付物

建议输出：

```text
创新点实验/稀疏/results/conventional_metrics.csv
创新点实验/稀疏/results/conventional_per_frame.csv
创新点实验/稀疏/results/conventional_summary.md
创新点实验/稀疏/figures/conventional_comparison_*.png
```


# Render-only 帧率实验表

本表来自 2026-07-24 通过 `ssh avat2r` 在服务器上运行的临时 benchmark。测试只围绕 `gaussians.render()` 计时，不保存 PNG，不计算 GT/mask，也不计算 PSNR/SSIM。

测试设置：`160` 帧，总 warmup `20` 帧，统计后 `140` 帧。GPU 为服务器上的 `NVIDIA GeForce RTX 4090`。

| 实验组 | 条件 | coeff 探针 FPS | render-only FPS | full segment FPS | render-only 相对提升 | full segment 相对提升 | 备注 |
|---|---|---:|---:|---:|---:|---:|---|
| Basis 码本化 | baseline | 674.88 | 171.43 | 94.95 | 0.00% | 0.00% | `codebook_experiment/model_dirs/baseline` |
| Basis 码本化 | `sh_opacity_scaling` | 744.37 | 180.51 | 100.73 | +5.30% | +6.10% | 这是重建 dense checkpoint 的计时，不是硬件码本查表计时 |
| 大小 MLP | baseline | 496.32 | 122.52 | 76.58 | 0.00% | 0.00% | white-jacket baseline |
| 大小 MLP | `smallmlp_safe` | 309.62 | 192.41 | 94.46 | +57.04% | +23.35% | 前端 coeff 探针变慢，但完整 `gaussians.render()` 变快 |
| 体段缓存 | baseline | 568.03 | 150.59 | 84.15 | 0.00% | 0.00% | runtime cache baseline preset |
| 体段缓存 | `cache_safe` | 437.38 | 199.85 | 97.39 | +32.71% | +15.72% | timed cache hit rate 为 83.57%，最适合作为 FPS 卖点 |
| pose 跳过 tile | `pose_joint_capsule tile16 dilation3 radius20` | - | - | - | - | - | 当前只验证 active tile mask，尚未接入真实 renderer gating |

## 计时字段解释

- `coeff 探针 FPS`：显式触发 `gaussians.get_encoded_feature` 的速度，用来观察 pose 到 anchor 系数这一段的前端开销。
- `render-only FPS`：在 coeff 探针之后计时 `gaussians.render(cam, background=...)`。注意 `gaussians.render()` 仍包含 Gaussian 参数构造、Basis/LBS 相关访问和最终 rasterization，不等于单独 rasterizer kernel。
- `full segment FPS`：本次临时脚本中 `input setup + coeff probe + gaussians.render()` 的合并片段，不包含 PNG 保存、GT/mask 处理和指标计算。

## 主要结论

体段缓存 `cache_safe` 的纯 `gaussians.render()` 计时从 `150.59 FPS` 提升到 `199.85 FPS`，提升约 `32.71%`；合并片段从 `84.15 FPS` 提升到 `97.39 FPS`，提升约 `15.72%`。这比旧实验报告中包含图片导出的 `+7.30%` 更能说明纯推理阶段收益。

大小 MLP `smallmlp_safe` 的 coeff 探针变慢，但 `gaussians.render()` 从 `122.52 FPS` 提升到 `192.41 FPS`，说明其主要卖点仍应表述为权重带宽下降和完整 render 调用加速，而不是单独前端系数计算加速。

pose 跳过 tile 当前不能报告真实 FPS，因为已有实验脚本明确只生成/验证 tile mask，没有把 mask 接入外部 Gaussian renderer。

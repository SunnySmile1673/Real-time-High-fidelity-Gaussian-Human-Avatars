# 实验报告-大小MLP泛化验证-v2

## 1. 实验目的
验证“少量部位级大 MLP + 每个 anchor 小 adapter”是否能在不读取原始 300 个大 MLP 权重的情况下，降低姿势到高斯参数阶段的理论权重带宽，并检查这种压缩在未见连续动作上的系数误差、渲染质量和时间稳定性。

## 2. 数据划分
- `train_distill`: `frames 00000000-00001999 sampled every 2 frames; extrapolation is evaluated after frame 00002000`，1000 帧，用途：小 MLP 片外蒸馏训练
- `train_fit_probe`: `00000000`-`00000079`，80 帧，用途：评估
- `near_heldout`: `00002000`-`00002079`，80 帧，用途：评估
- `main_heldout_motion`: `00002320`-`00002399`，80 帧，用途：评估
- `stress_heldout_motion`: `00002800`-`00002879`，80 帧，用途：评估

注意：本轮只用前 2000 帧中的偶数帧做片外蒸馏；`near_heldout`、`main_heldout_motion`、`stress_heldout_motion` 均位于 2000 帧之后，用于观察时间外推质量。

## 3. 结构设置
- baseline：300 个原始大 MLP，每个 anchor 一个独立 5 层 MLP，理论 FP16 权重流为 182.034 MB/frame。
- safe：6 个部位 trunk `63-256-256-128`，300 个 adapter `128-64-30`。
- medium：6 个部位 trunk `63-192-128`，300 个 adapter `128-32-30`。
- aggressive：6 个部位 trunk `63-128`，300 个 adapter `128-16-30`。

## 4. 资源与理论带宽
| method | params | FP16 MB/frame | FP16 MB/s @60FPS | reduction vs baseline |
|---|---:|---:|---:|---:|
| baseline | 91017000 | 182.034 | 10922.0 | 1.00x |
| smallmlp_safe | 3775452 | 7.551 | 453.1 | 24.11x |
| smallmlp_medium | 1780572 | 3.561 | 213.7 | 51.12x |
| smallmlp_aggressive | 844572 | 1.689 | 101.3 | 107.77x |

这里的带宽只表示 MLP 权重若按帧流式读取时的理论权重流量，不等同于完整渲染系统的端到端显存/片外带宽。

## 5. 主评估段结果（main_heldout_motion）
| method | PSNR | SSIM | PSNR drop | PSNR drop p95 | worst frame |
|---|---:|---:|---:|---:|---:|
| baseline | 24.0367 | 0.959907 | 0.0000 | 0.0000 | 2320 |
| smallmlp_safe | 23.2389 | 0.956460 | 0.7977 | 1.6124 | 2344 |
| smallmlp_medium | 21.9152 | 0.948031 | 2.1215 | 4.6546 | 2371 |
| smallmlp_aggressive | 20.5465 | 0.940183 | 3.4902 | 10.7795 | 2372 |

| method | coeff MSE mean | coeff MSE p95 | temporal p95 |
|---|---:|---:|---:|
| baseline | 0 | 0 | nan |
| smallmlp_safe | 1.85522 | 2.95277 | 0.209554 |
| smallmlp_medium | 2.30515 | 3.39837 | 0.21558 |
| smallmlp_aggressive | 2.43595 | 3.60495 | 0.232224 |

## 6. 结论
- safe main-heldout PSNR drop = 0.7977 dB; target <= 0.8 dB.
- medium main-heldout PSNR drop = 2.1215 dB; target <= 1.3 dB.
- medium theoretical FP16 weight reduction = 51.12x.
- Student distillation used frames 00000000-00001999 with stride=2; heldout splits after 00002000 evaluate temporal extrapolation beyond the sampled training range.
- Bandwidth numbers are theoretical MLP-weight streaming bandwidth, not full renderer end-to-end bandwidth.

## 7. 产物位置
- CSV：`results_generalization_v2/` 与 `整理结果/csv/`
- 渲染图：`renders_generalization_v2/`
- 论文风格图表：`整理结果/figures_paper_style/`
- 实验代码备份：`代码/`

# 实验报告-大小MLP泛化验证-v2

## 1. 实验目的
验证“少量部位级大 MLP + 每个 anchor 小 adapter”是否能在不读取原始 300 个大 MLP 权重的情况下，降低姿势到高斯参数阶段的理论权重带宽，并检查这种压缩在未见连续动作上的系数误差、渲染质量和时间稳定性。

## 2. 数据划分
- `train_distill`: `00000000`-`00000899`，900 帧，用途：小 MLP 蒸馏训练
- `train_fit_probe`: `00000000`-`00000079`，80 帧，用途：评估
- `near_heldout`: `00000900`-`00000979`，80 帧，用途：评估
- `main_heldout_motion`: `00001680`-`00001759`，80 帧，用途：评估
- `stress_heldout_motion`: `00002320`-`00002399`，80 帧，用途：评估

注意：`near_heldout`、`main_heldout_motion`、`stress_heldout_motion` 没有用于训练或调参；报告结论以 `main_heldout_motion` 为核心。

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
| baseline | 20.7287 | 0.956991 | 0.0000 | 0.0000 | 1680 |
| smallmlp_safe | 20.7898 | 0.957099 | -0.0612 | 0.0111 | 1748 |
| smallmlp_medium | 20.7703 | 0.957190 | -0.0416 | 0.0407 | 1700 |
| smallmlp_aggressive | 20.7600 | 0.957093 | -0.0313 | 0.0363 | 1689 |

| method | coeff MSE mean | coeff MSE p95 | temporal p95 |
|---|---:|---:|---:|
| baseline | 0 | 0 | nan |
| smallmlp_safe | 0.112599 | 0.223779 | 0.038492 |
| smallmlp_medium | 0.104536 | 0.220436 | 0.0409981 |
| smallmlp_aggressive | 0.125345 | 0.259168 | 0.0434737 |

## 6. 结论
- safe main-heldout PSNR drop = -0.0612 dB; target <= 0.8 dB.
- medium main-heldout PSNR drop = -0.0416 dB; target <= 1.3 dB.
- medium theoretical FP16 weight reduction = 51.12x.
- All student training used only frames 00000000-00000899; heldout splits were used only for evaluation.
- Bandwidth numbers are theoretical MLP-weight streaming bandwidth, not full renderer end-to-end bandwidth.

## 7. 产物位置
- CSV：`results_generalization_v2/` 与 `整理结果/csv/`
- 渲染图：`renders_generalization_v2/`
- 论文风格图表：`整理结果/figures_paper_style/`
- 实验代码备份：`代码/`

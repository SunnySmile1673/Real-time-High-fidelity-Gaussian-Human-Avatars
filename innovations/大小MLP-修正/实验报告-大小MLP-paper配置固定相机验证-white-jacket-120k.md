# 实验报告-大小MLP-paper配置固定相机验证

## 1. 实验目的
本实验验证“6 个部位级大 MLP + 300 个 anchor 小 adapter”是否能在固定相机应用场景下替代原始 300 个大 MLP 的逐帧权重读取。主模型使用服务器上已有的 white_jacket_man 12w checkpoint；蒸馏训练帧与该主模型训练帧保持一致，测试帧按该主模型配置中的固定相机测试集执行。

## 2. 数据划分
- `train_distill`: frames 00000000-00001900, identical to the current white_jacket_man cam00 teacher training frame range，1901 帧，用途：小 MLP 片外蒸馏训练。
- `paper_test_cam00`: `00000000`-`00000499`，500 帧，cam00，用途：固定相机测试。

注意：本轮不是严格 novel-pose 外推实验，而是对齐当前固定相机 teacher 的训练/测试配置，重点考察大小 MLP 对 teacher 行为的压缩保真度。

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

## 5. 主评估段结果（paper_test_cam00）
| method | PSNR | SSIM | PSNR drop | PSNR drop p95 | worst frame |
|---|---:|---:|---:|---:|---:|
| baseline | 34.0397 | 0.991267 | 0.0000 | 0.0000 | 0 |
| smallmlp_safe | 33.5556 | 0.990246 | 0.4842 | 0.8503 | 312 |
| smallmlp_medium | 33.2041 | 0.989412 | 0.8356 | 1.4751 | 331 |
| smallmlp_aggressive | 31.4119 | 0.985123 | 2.6278 | 4.0694 | 311 |

| method | coeff MSE mean | coeff MSE p95 | temporal p95 |
|---|---:|---:|---:|
| baseline | 0 | 0 | nan |
| smallmlp_safe | 0.014124 | 0.0225581 | 0.0198929 |
| smallmlp_medium | 0.0290425 | 0.0503077 | 0.0337044 |
| smallmlp_aggressive | 0.141994 | 0.269392 | 0.082136 |

## 6. 结论
- safe paper-test-cam00 PSNR drop = 0.4842 dB; target <= 0.8 dB.
- medium paper-test-cam00 PSNR drop = 0.8356 dB; target <= 1.3 dB.
- medium theoretical FP16 weight reduction = 51.12x.
- Student distillation used frames 00000000-00001900, matching the current white_jacket_man cam00 teacher training frame range.
- Bandwidth numbers are theoretical MLP-weight streaming bandwidth, not full renderer end-to-end bandwidth.

## 7. 产物位置
- CSV：`results_generalization_v2/` 与 `整理结果/csv/`
- 渲染图：`renders_generalization_v2/`
- 论文风格图表：`整理结果/figures_paper_style/`
- 实验代码备份：`代码/`

# 大小 MLP 实验报告（120k checkpoint）

## 实验配置
- repo_dir: `/root/autodl-tmp/mmlphuman`
- source_model_dir: `/root/autodl-tmp/models/avrex_lbn1_full`
- checkpoint: `/root/autodl-tmp/models/avrex_lbn1_full/chkpnt120000.pth`
- data_dir: `/root/autodl-tmp/avatarrex_lbn1`
- num_train_poses: `900`
- num_eval_frames: `80`
- epochs: `300`
- batch_size: `64`
- device: `cuda`
- training_mode: `Stage A coefficient distillation + render evaluation`

## 资源与带宽
| method | params | FP32 MB | FP16 MB | INT8 MB | peak MB/s@60(FP16) | reduction |
|---|---:|---:|---:|---:|---:|---:|
| baseline | 91017000 | 364.068 | 182.034 | 91.017 | 10922.0 | 0.00% |
| smallmlp_safe | 3775452 | 15.102 | 7.551 | 3.775 | 453.1 | 95.85% |
| smallmlp_medium | 1780572 | 7.122 | 3.561 | 1.781 | 213.7 | 98.04% |
| smallmlp_aggressive | 844572 | 3.378 | 1.689 | 0.845 | 101.3 | 99.07% |

## 渲染质量与速度
| method | PSNR | SSIM | FPS | coeff MSE | coeff MAE | coeff ms | render ms | total ms |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| baseline | 29.5542 | 0.980039 | 0.64 | 0.000000 | 0.000000 | 0.779 | 16.604 | 1551.598 |
| smallmlp_safe | 29.4134 | 0.979787 | 0.64 | 0.013352 | 0.062151 | 1.364 | 2.209 | 1545.127 |
| smallmlp_medium | 29.2591 | 0.979551 | 0.64 | 0.021470 | 0.073317 | 1.206 | 2.301 | 1553.102 |
| smallmlp_aggressive | 28.6899 | 0.978720 | 0.64 | 0.063628 | 0.125790 | 1.022 | 2.223 | 1549.180 |

## 结论
- smallmlp_safe: PSNR drop 0.1408 dB, SSIM drop 0.000252.
- smallmlp_medium: PSNR drop 0.2952 dB, SSIM drop 0.000488.
- smallmlp_aggressive: PSNR drop 0.8643 dB, SSIM drop 0.001319.

本轮没有修改原始 `mmlphuman` 源码；所有实验代码和产物均保存在独立实验目录。

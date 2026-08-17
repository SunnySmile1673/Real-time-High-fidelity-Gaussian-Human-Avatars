# 实验报告-大小MLP泛化验证-v2

## 核心说明
本实验使用 12w checkpoint 作为 teacher，只用 `00000000-00000899` 的 900 帧 pose 蒸馏小 MLP；`near_heldout`、`main_heldout_motion`、`stress_heldout_motion` 只用于评估。

远端 subject02 图像文件实际只有 `cam00/00000000-00000079`，因此未见动作段没有 GT 图像。报告中 GT 渲染质量只覆盖 `train_fit_probe`；heldout 段使用 baseline-render 作为参考，衡量 student 渲染与 teacher 渲染的一致性。

## 理论权重带宽
| method | params | FP16 MB/frame | FP16 MB/s @60FPS | reduction |
|---|---:|---:|---:|---:|
| baseline | 91017000 | 182.034 | 10922.0 | 1.00x |
| smallmlp_safe | 3775452 | 7.551 | 453.1 | 24.11x |
| smallmlp_medium | 1780572 | 3.561 | 213.7 | 51.12x |
| smallmlp_aggressive | 844572 | 1.689 | 101.3 | 107.77x |

这些数值是 MLP 权重按帧流式读取时的理论权重流量，不是完整渲染器端到端片外带宽。

## main_heldout_motion 系数泛化
| method | coeff MSE mean | coeff MSE p95 | temporal p95 |
|---|---:|---:|---:|
| smallmlp_safe | 0.112599 | 0.223779 | 0.038492 |
| smallmlp_medium | 0.104536 | 0.220436 | 0.0409981 |
| smallmlp_aggressive | 0.125345 | 0.259168 | 0.0434737 |

## train_fit_probe 真实 GT 渲染质量
| method | frames | PSNR vs GT | SSIM vs GT |
|---|---:|---:|---:|
| baseline | 80 | 21.4015 | 0.964507 |
| smallmlp_safe | 80 | 21.4132 | 0.964512 |
| smallmlp_medium | 80 | 21.4009 | 0.964497 |
| smallmlp_aggressive | 80 | 21.4052 | 0.964485 |

## heldout baseline-render 一致性
| split | method | PSNR vs baseline render | SSIM vs baseline render | worst frame |
|---|---|---:|---:|---:|
| near_heldout | smallmlp_safe | 35.9573 | 0.994705 | 963 |
| near_heldout | smallmlp_medium | 35.9803 | 0.994959 | 962 |
| near_heldout | smallmlp_aggressive | 34.9317 | 0.994008 | 921 |
| main_heldout_motion | smallmlp_safe | 34.1384 | 0.993644 | 1713 |
| main_heldout_motion | smallmlp_medium | 34.1287 | 0.993724 | 1713 |
| main_heldout_motion | smallmlp_aggressive | 33.3308 | 0.993052 | 1712 |
| stress_heldout_motion | smallmlp_safe | 33.3496 | 0.992569 | 2397 |
| stress_heldout_motion | smallmlp_medium | 32.9326 | 0.992329 | 2370 |
| stress_heldout_motion | smallmlp_aggressive | 32.0988 | 0.991282 | 2361 |

## 结论
- medium 配置达到约 51.12x 的理论 FP16 权重流量降低，符合“约 50x”目标。
- main heldout 上，safe/medium/aggressive 的系数 MSE mean 分别约为 0.1126、0.1045、0.1253。
- baseline-render 一致性显示 safe 和 medium 在 main heldout 上都约 34.1 dB、SSIM 约 0.9937，aggressive 下降到约 33.3 dB。
- stress 段的系数误差明显增大，主要是 head_neck 分量出现尖峰，说明超出训练动作分布时需要更多训练覆盖或更强 adapter。

# 补充报告-大小MLP heldout 无GT渲染一致性

远端 subject02 的图像文件只有 `cam00/00000000.jpg` 到 `cam00/00000079.jpg`，因此 `near_heldout`、`main_heldout_motion` 和 `stress_heldout_motion` 没有 GT 图像，不能计算真实 GT PSNR/SSIM。

本补充实验使用第 0 帧 cam00 相机作为固定相机模板，对 heldout pose 做 baseline 渲染，并把 baseline 渲染作为参考图，计算 student 渲染与 baseline 渲染之间的一致性 PSNR/SSIM。它反映的是“小 MLP 替换后渲染输出是否接近原始 teacher 渲染”，不是对真实图像的重建质量。

## 理论权重带宽
| method | FP16 MB/frame | FP16 MB/s @60FPS | reduction |
|---|---:|---:|---:|
| baseline | 182.034 | 10922.0 | 1.00x |
| smallmlp_safe | 7.551 | 453.1 | 24.11x |
| smallmlp_medium | 3.561 | 213.7 | 51.12x |
| smallmlp_aggressive | 1.689 | 101.3 | 107.77x |

## Baseline-render 参考一致性
| split | method | frames | PSNR vs baseline render | SSIM vs baseline render | worst frame |
|---|---|---:|---:|---:|---:|
| near_heldout | baseline | 80 | 99.0000 | 1.000000 | 900 |
| near_heldout | smallmlp_safe | 80 | 35.9573 | 0.994705 | 963 |
| near_heldout | smallmlp_medium | 80 | 35.9803 | 0.994959 | 962 |
| near_heldout | smallmlp_aggressive | 80 | 34.9317 | 0.994008 | 921 |
| main_heldout_motion | baseline | 80 | 99.0000 | 1.000000 | 1680 |
| main_heldout_motion | smallmlp_safe | 80 | 34.1384 | 0.993644 | 1713 |
| main_heldout_motion | smallmlp_medium | 80 | 34.1287 | 0.993724 | 1713 |
| main_heldout_motion | smallmlp_aggressive | 80 | 33.3308 | 0.993052 | 1712 |
| stress_heldout_motion | baseline | 80 | 99.0000 | 1.000000 | 2320 |
| stress_heldout_motion | smallmlp_safe | 80 | 33.3496 | 0.992569 | 2397 |
| stress_heldout_motion | smallmlp_medium | 80 | 32.9326 | 0.992329 | 2370 |
| stress_heldout_motion | smallmlp_aggressive | 80 | 32.0988 | 0.991282 | 2361 |

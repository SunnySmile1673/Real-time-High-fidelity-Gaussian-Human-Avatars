# 代表 MLP 选取策略实验报告 - 120k checkpoint

## 实验设置

- checkpoint: `/root/autodl-tmp/models/avrex_lbn1_full/chkpnt120000.pth`
- 数据集: `/root/autodl-tmp/avatarrex_lbn1`
- 代码增量目录: `/root/autodl-tmp/mmlphuman/experiments/representative_selection`
- 服务器结果目录: `/root/autodl-tmp/mmlphuman/representative_selection_experiment`
- 原始训练/模型文件未修改。

## 总结果表

| 方法 | 参数量 | FP32 MB | FP16 MB | INT8 MB | FP32 MB/s@60 | FP16 MB/s@60 | INT8 MB/s@60 | 参数减少 | PSNR | SSIM | LPIPS | FID | FPS | Coeff MSE | Coeff MAE |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| baseline | 91017000 | 364.068 | 182.034 | 91.017 | 21844.080 | 10922.040 | 5461.020 | 0.00% | 28.7367 | 0.9791 | nan | 52.6918 | 2.3404 | 0.000000 | 0.000000 |
| spatial_medium | 22609448 | 90.438 | 45.219 | 22.609 | 5426.268 | 2713.134 | 1356.567 | 75.16% | 25.9701 | 0.9746 | nan | 62.1753 | 2.3240 | 0.567544 | 0.437510 |
| spatial_aggressive | 2937640 | 11.751 | 5.875 | 2.938 | 705.034 | 352.517 | 176.258 | 96.77% | 26.0262 | 0.9727 | nan | 67.0461 | 2.4748 | 0.777466 | 0.562394 |
| mean_medium | 22609448 | 90.438 | 45.219 | 22.609 | 5426.268 | 2713.134 | 1356.567 | 75.16% | 25.9113 | 0.9743 | nan | 57.4112 | 2.4824 | 0.609784 | 0.465039 |
| mean_aggressive | 2937640 | 11.751 | 5.875 | 2.938 | 705.034 | 352.517 | 176.258 | 96.77% | 26.0878 | 0.9726 | nan | 66.1337 | 2.4046 | 0.795709 | 0.561841 |
| medoid_medium | 22609448 | 90.438 | 45.219 | 22.609 | 5426.268 | 2713.134 | 1356.567 | 75.16% | 25.9998 | 0.9747 | nan | 59.1436 | 2.4417 | 0.564849 | 0.436596 |
| medoid_aggressive | 2937640 | 11.751 | 5.875 | 2.938 | 705.034 | 352.517 | 176.258 | 96.77% | 26.0024 | 0.9729 | nan | 65.5584 | 2.3264 | 0.744336 | 0.553454 |

## 观察

- 资源统计按实际 MLP 层参数量计算，空间中心、权重平均、medoid 在同一共享强度下参数量相同。
- Coeff MSE/MAE 使用同一 checkpoint 的 baseline MLP 输出作为参考，覆盖最多 64 个训练姿态。
- PSNR/SSIM/FPS 来自渲染图与 GT 的实测统计。

## 指标备注

- baseline: lpips unavailable: No module named 'lpips'
- spatial_medium: lpips unavailable: No module named 'lpips'
- spatial_aggressive: lpips unavailable: No module named 'lpips'
- mean_medium: lpips unavailable: No module named 'lpips'
- mean_aggressive: lpips unavailable: No module named 'lpips'
- medoid_medium: lpips unavailable: No module named 'lpips'
- medoid_aggressive: lpips unavailable: No module named 'lpips'

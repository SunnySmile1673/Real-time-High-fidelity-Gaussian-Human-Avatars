# 组合创新点 Pipeline 实验报告

- 实验目录：`/root/autodl-tmp/mmlphuman/innovation_ablation_experiment`
- 组合结果目录：`/root/autodl-tmp/mmlphuman/innovation_ablation_experiment/results/combined_pipeline`
- checkpoint：`/root/autodl-tmp/models/white_jacket_man_full/chkpnt120000.pth`
- 数据集：`/root/autodl-tmp/dataset/subject02/subject02`
- 帧数 / 相机：80 frames, cam00
- 代码策略：不修改原始源码，仅新增组合实验脚本。

## 真实渲染 PSNR/SSIM

| method | frames | PSNR | SSIM | PSNR drop vs baseline | SSIM drop vs baseline | FPS |
|---|---:|---:|---:|---:|---:|---:|
| baseline | 80 | 34.666709 | 0.993002 | 0.000000 | 0.000000 | 1.0792 |
| balanced_all_innovations | 80 | 32.073052 | 0.988351 | 2.593658 | 0.004651 | 1.0966 |

## 组合配置与硬件指标

- mixed precision: medium, storage 186.27357482910156 MiB, compression 3.5127021021697504x
- codebook: sh_opacity, storage 8.58941650390625 MiB, compression 17.320523843699593x
- small MLP: smallmlp_medium, coeff MSE 0.02920457161962986, coeff MAE 0.10254880785942078
- part cache: cache_medium, hit rate 0.9125, miss rate 0.08750000000000002
- variable-K scheduler: cycle_simulation, lane utilization 0.8921001926782274
- pose tile skip: pose_joint_capsule, skip tile ratio 0.8341745205026456, FN frame rate 0.0

## 数据真实性说明

- baseline 与 balanced_all_innovations 的 PSNR/SSIM 均由本脚本重新渲染并逐帧计算。
- variable-K scheduler 仍是 cycle-level simulation，不是硬件综合结果。
- pose tile skip 指标引用已有部署安全配置结果；当前软件渲染未把 tile mask 接入 rasterizer 裁剪，因此它不参与 PSNR 改变。
- LPIPS/FID 未计算，保持 N/A。

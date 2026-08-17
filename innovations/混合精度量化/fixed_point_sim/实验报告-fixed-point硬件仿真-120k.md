# 混合精度量化 fixed-point 仿真实验报告（120k checkpoint）

- 实验目录：`/root/autodl-tmp/mmlphuman/mixed_precision_fixed_point_experiment`
- 参数 checkpoint：复用上一轮固定精度量化生成的 baseline / conservative / medium / aggressive 模型目录。
- 仿真边界：Pose MLP、feature 插值、basis 展开、LBS / Gaussian 参数生成、renderer 输入量化。
- 外部 renderer：标准 gsplat rasterizer，接收 fixed-point 仿真后的 float 接口张量。

## 存储统计

| 方案 | 固定精度估算 MiB | 压缩比 |
|---|---:|---:|
| conservative | 189.756 | 2.004x |
| medium | 97.782 | 3.890x |
| aggressive | 51.244 | 7.422x |

## 渲染指标

| 方法 | return_code | 图像数 | PSNR | SSIM | PSNR drop |
|---|---:|---:|---:|---:|---:|
| baseline | 0 | 80 | 28.7367 | 0.977485 | 0.0000 dB |
| conservative | 0 | 80 | 28.7368 | 0.977474 | 0.0001 dB |
| medium | 0 | 80 | 28.7047 | 0.977372 | -0.0320 dB |
| aggressive | 0 | 80 | 12.8370 | 0.910825 | -15.8997 dB |

## 与上一轮参数量化实验的区别

上一轮实验只评估 checkpoint 参数存储的量化-反量化误差；本轮在推理时进一步对硬件模块内的 MLP、插值、basis 展开、LBS 和 renderer 输入进行定点量化、截断和饱和模拟。因此本轮结果更接近 proposed Gaussian-parameter generation accelerator 的数值行为，但仍不是 RTL 周期级仿真。

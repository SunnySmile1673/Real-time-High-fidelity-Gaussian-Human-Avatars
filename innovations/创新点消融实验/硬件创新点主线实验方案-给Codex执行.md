# 硬件创新点主线实验方案-给 Codex 执行

## 0. 核心原则

本实验方案用于评估面向固定视角数字人视频渲染的低带宽 pose-to-Gaussian 系数生成硬件 pipeline。所有实验数据必须真实、可追溯、可复验。

严禁伪造数据。任何表格中的数值必须满足以下条件之一：

1. 来自本次实际运行产生的 CSV / JSON / log / checkpoint 统计。
2. 来自仓库内已有实验产物，并在表格中明确标注来源文件路径。
3. 来自公式估算，并明确标注为 `estimate`，同时给出公式、输入参数和来源。

如果某项尚未运行或无法确认，必须填写 `待测`、`N/A` 或 `未验证`，不能用看似合理的数字补齐。

## 1. 研究边界

硬件研究范围为：

```text
pose input -> pose encoder / MLP coefficients -> feature interpolation
-> basis expansion -> LBS / Gaussian parameter transform
-> Gaussian coefficients / active-region metadata output
```

不把完整 renderer 内部的 projection、tile binning、sorting、alpha blending、framebuffer 写回作为主硬件模块。但 `pose跳过tile` 可以作为后端协同模块，报告 pose-guided active tile mask 对后端无效区域处理压力的潜在降低。

## 2. 创新点主线

本实验围绕以下 pipeline 组织：

1. **混合精度量化**：降低全链路参数与中间张量的存储位宽。
2. **大小 MLP**：降低 pose encoder / spatially distributed MLP 权重规模与权重读取带宽。
3. **basis 码本化**：降低按 Gaussian 存储的 basis 参数，尤其 SH / opacity / scaling 等属性 basis。
4. **体段缓存**：面向固定镜头和连续人体运动，提高片上缓存命中率；不以 15MB 带宽约束版本作为主叙事。
5. **可变 K 值乘加器阵列与调度器**：统一映射 K=3 插值、K=15 basis 展开、K=4 LBS 混合，提高 MAC 阵列利用率。
6. **pose 跳过 tile**：利用 pose 先验生成 active tile mask，降低后端无效区域输出或处理压力。

## 3. 必须对齐原论文的指标

原论文 `Real-time High-fidelity Gaussian Human Avatars with Position-based Interpolation of Spatially Distributed MLPs.pdf` 报告的核心指标包括：

| 类别 | 指标 | 说明 |
|---|---|---|
| 图像质量 | PSNR | 全图计算 |
| 图像质量 | SSIM | 全图计算 |
| 图像质量 | LPIPS | 人体 bounding box 内计算 |
| 图像质量 | FID | 全图计算 |
| 性能 | Training Time | 原论文按 800K iterations 报告 |
| 性能 | FPS / latency | 原论文在单张 NVIDIA 3090 上报告 |
| 阶段耗时 | coefficient / basis+LBS / rasterization | 原论文文本中给出约 1.5ms / 3.3ms / 1.1ms 的阶段拆分 |
| 消融 | MLP number / basis number | 原论文 Table 5 / Table 6 |

如果当前环境无法安装 LPIPS 或 FID 依赖，必须在报告中写明：

```text
LPIPS/FID 未计算，原因：<依赖缺失或运行失败原因>
```

不能用 PSNR/SSIM 替代 LPIPS/FID 并冒充完整复刻。

## 4. 额外硬件指标

除原论文指标外，本方案必须报告以下硬件指标：

| 模块 | 指标 |
|---|---|
| 全链路 | 参数总量、在线存储 MiB、每帧访存 MiB/frame、60FPS 等效带宽 MB/s |
| 混合精度量化 | 各张量 bit-width、量化覆盖 MiB、量化后存储 MiB、压缩比、质量下降 |
| 大小 MLP | MLP 参数量、FP32/FP16/INT8 存储、MLP 权重读取 MiB/frame、coeff MSE/MAE、per-part coeff MSE |
| basis 码本化 | 原始 basis 大小、codebook 大小、index 大小、压缩比、basis 重建 MSE、质量下降 |
| 体段缓存 | 总 cache hit rate、per-part hit rate、miss rate、平均连续命中帧数、miss burst、复用质量下降 |
| 可变 K 阵列 | K=3/K=15/K=4 任务数、cycle 数、lane utilization、idle cycles、调度切换次数 |
| pose 跳过 tile | recall mean/min、FN frame rate、active tile ratio、skip tile ratio、bitpacked mask bytes |

## 5. Baseline 设置

### 5.1 Baseline-A：原始论文/原始数据流 baseline

用途：对齐原论文 Ours 的指标定义和数据流。

设置：

| 项 | 设置 |
|---|---|
| MLP | 300 个 spatially distributed MLP |
| MLP 输入 | 63 维 SMPL pose |
| MLP 输出 | 30 维 coefficient |
| basis 数 | C=15 |
| Gaussian 数 | 从 checkpoint / model 实际读取 |
| 精度 | 原代码默认精度，另统计 FP32 / FP16 / INT8 理论存储 |
| 码本化 | 关闭 |
| 大小 MLP | 关闭 |
| 体段缓存 | 关闭 |
| 混合精度量化 | 关闭 |
| 可变 K 调度 | 不启用，按原始阶段分别统计 |
| pose tile skip | 关闭 |

必须输出：

```text
baseline/render_metrics.csv
baseline/per_image_metrics.csv
baseline/resource_summary.csv
baseline/stage_latency.csv
baseline/provenance.json
```

### 5.2 Baseline-B：当前 120k checkpoint 可复现实验 baseline

用途：和现有创新点实验结果直接对齐。

设置：

| 项 | 设置 |
|---|---|
| checkpoint | `chkpnt120000.pth`，以实际实验脚本读取路径为准 |
| test frames | 优先使用已有创新点实验的 80 帧设置 |
| camera | 使用当前实验可用 camera；若只有 cam00，必须记录 |
| 数据集 | 使用当前创新点实验的 source_model_files / config.yaml |
| 指标 | PSNR / SSIM / LPIPS / FID / FPS / 资源统计 |

必须记录具体路径，不能只写“120k checkpoint”。

## 6. 创新点 Pipeline 设置

### 6.1 推荐主配置：Balanced Pipeline

| 模块 | 推荐设置 | 说明 |
|---|---|---|
| 混合精度量化 | medium | 若使用已有结果，来源应为 `Avatargit/innovations/混合精度量化/results/*` |
| 大小 MLP | smallmlp_medium | 主降 MLP 权重带宽 |
| basis 码本化 | `sh0_bs + shN_bs + opacity_bs` 优先，`scaling_bs` 可选 | 主降属性 basis 存储 |
| 体段缓存 | cache_medium 或重新定义 hit-rate-oriented medium | 主报告 cache hit，不主报告 15MB 带宽 |
| 可变 K 阵列 | K=3/K=15/K=4 统一调度 | 报告 cycle 与 utilization |
| pose 跳过 tile | pose_joint_capsule，使用部署安全配置 | 报告 active/skip tile ratio 与漏检风险 |

### 6.2 安全配置：Quality-Preserved Pipeline

用于证明画质损失极小。

| 模块 | 设置 |
|---|---|
| 混合精度量化 | conservative |
| 大小 MLP | smallmlp_safe |
| basis 码本化 | sh_only |
| 体段缓存 | cache_safe 或 hit-rate-safe |
| pose 跳过 tile | deployment_safe config |

### 6.3 激进配置：Compression-Oriented Pipeline

用于展示极限压缩，但不能作为主结论，除非画质指标通过。

| 模块 | 设置 |
|---|---|
| 混合精度量化 | aggressive |
| 大小 MLP | smallmlp_aggressive |
| basis 码本化 | sh_opacity_scaling 或更激进配置 |
| 体段缓存 | cache_aggressive，但只报告 hit-rate 与质量风险 |
| pose 跳过 tile | 必须保证 FN frame rate 为 0，否则不能标为 safe |

## 7. 实验矩阵

按逐步叠加方式运行，避免只给最终 pipeline，无法定位收益来源。

| ID | 设置 | 目的 | 数据要求 |
|---|---|---|---|
| E0 | Original baseline | 原始数据流质量与资源基线 | 必须真实运行或读取已有 baseline 结果 |
| E1 | E0 + mixed precision | 测全局位宽压缩收益 | 必须报告 bit-width 与量化后质量 |
| E2 | E0 + codebook | 测 basis 存储压缩收益 | 必须报告 codebook/index 大小 |
| E3 | E0 + small MLP | 测 MLP 权重压缩收益 | 必须报告 coeff error 与质量 |
| E4 | E0 + mixed precision + codebook + small MLP | 核心低带宽 pipeline | 需要真实组合实验；若未跑，填待测 |
| E5 | E4 + part cache | 测固定镜头连续运动缓存命中率 | 必须报告 per-part hit rate |
| E6 | E5 + variable-K scheduler | 测硬件阵列利用率 | 可先 cycle simulator，但须标 estimate/simulation |
| E7 | E6 + pose tile skip | 测后端 active-region 降低 | 必须报告 FN 风险与 skip ratio |

注意：E4/E5/E6/E7 如果没有真实组合运行，不能用单点实验收益相乘后当作真实结果。可以另建 `estimated_combined.csv`，但必须标注为 estimate。

## 8. 数据产物目录规范

建议所有新实验产物写入：

```text
Avatargit/innovations/创新点消融实验/
```

目录结构：

```text
创新点消融实验/
  README.md
  configs/
    experiment_matrix.json
    baseline_config.yaml
    pipeline_balanced.json
  results/
    master_summary.csv
    render_metrics.csv
    resource_metrics.csv
    quantization_metrics.csv
    small_mlp_metrics.csv
    codebook_metrics.csv
    part_cache_metrics.csv
    variable_k_scheduler_metrics.csv
    pose_tile_skip_metrics.csv
    provenance.json
  per_frame/
    per_frame_quality.csv
    per_frame_bandwidth.csv
    per_frame_cache_trace.csv
    per_frame_tile_mask.csv
  logs/
    run_commands.log
    environment.json
    failures.log
  reports/
    实验报告-硬件创新点主线.md
```

## 9. 主表字段

`results/master_summary.csv` 至少包含以下列：

```csv
experiment_id,method,checkpoint,dataset,camera,frames,
psnr,ssim,lpips,fid,
fps,total_latency_ms,coeff_ms,basis_lbs_ms,raster_ms,
param_count,total_storage_mib,total_bandwidth_mib_per_frame,
mlp_storage_mib,mlp_bandwidth_mib_per_frame,
basis_storage_mib,basis_bandwidth_mib_per_frame,
quant_scheme,quant_storage_mib,quant_compression_ratio,
codebook_scheme,codebook_storage_mib,codebook_compression_ratio,
part_cache_scheme,cache_hit_rate,cache_miss_rate,avg_reuse_length,miss_burst_p95,
variable_k_scheme,k3_cycles,k15_cycles,k4_cycles,lane_utilization,idle_cycle_ratio,
tile_skip_scheme,active_tile_ratio,skip_tile_ratio,fn_frame_rate,mask_bytes_bitpacked,
data_source,source_files,verified
```

字段说明：

- `data_source` 只能取：`new_run`、`existing_result`、`estimate`、`simulation`。
- `source_files` 必须写明对应 CSV/JSON/log 路径。
- `verified` 只能取 `yes` 或 `no`。
- 如果 `data_source=estimate`，必须在报告中列公式。

## 10. 各模块实验方案

### 10.1 混合精度量化实验

目标：测量位宽分配对存储和画质的影响。

运行配置：

| 配置 | 说明 |
|---|---|
| baseline | 不量化 |
| conservative | 保守位宽 |
| medium | 推荐位宽 |
| aggressive | 极限位宽 |

必须输出：

```text
quantization_tensor_stats.csv
quantization_storage_summary.csv
render_metrics_mixed_precision.csv
per_image_metrics_*.csv
quantization_stats.json
```

必须检查：

1. PyTorch 是否只是反量化后浮点执行。
2. 若没有定点 MAC 仿真，报告必须写明 `MAC accumulator precision not physically simulated`。
3. quality drop 必须相对同一 checkpoint、同一 test frames baseline 计算。

### 10.2 大小 MLP 实验

目标：测量 MLP 权重规模下降和 coefficient 误差。

运行配置：

| 配置 | 说明 |
|---|---|
| baseline | 300 个原始 MLP |
| smallmlp_safe | 保守压缩 |
| smallmlp_medium | 推荐压缩 |
| smallmlp_aggressive | 极限压缩 |

必须输出：

```text
small_mlp_resource_summary.csv
small_mlp_render_metrics.csv
small_mlp_coeff_metrics.csv
per_image_metrics_*.csv
train_history_*.json
```

必须测：

1. 参数量。
2. FP32 / FP16 / INT8 存储。
3. 60FPS 等效权重带宽。
4. coefficient MSE / MAE。
5. per-part coefficient MSE，尤其 head_neck。
6. PSNR / SSIM / LPIPS / FID。

### 10.3 basis 码本化实验

目标：测量 basis 参数压缩收益。

运行配置：

| 配置 | 说明 |
|---|---|
| baseline | 原始 basis |
| sh_only | 码本化 `sh0_bs + shN_bs` |
| sh_opacity | 码本化 `sh0_bs + shN_bs + opacity_bs` |
| sh_opacity_scaling | 再加入 `scaling_bs` |

必须输出：

```text
codebook_stats.csv
codebook_stats.json
render_metrics_codebook.csv
per_image_metrics_*.csv
basis_size_baseline.json
```

必须测：

1. 每类 basis 原始大小。
2. codebook 大小。
3. index 大小。
4. 压缩比。
5. 重建 MSE。
6. PSNR / SSIM / LPIPS / FID。

### 10.4 体段缓存实验

目标：测量固定镜头连续运动下的缓存命中率，而不是主讲 15MB 带宽。

运行配置：

| 配置 | 说明 |
|---|---|
| no_cache | 不缓存 |
| cache_safe | 保守复用 |
| cache_medium | 推荐复用 |
| cache_aggressive | 极限复用 |

必须输出：

```text
summary.csv
cache_trace_*.csv
per_frame_bandwidth_*.csv
per_image_metrics_*.csv
```

必须新增或整理：

1. per-part hit rate：torso、head_neck、arms、legs。
2. 平均连续命中帧数。
3. miss burst p95 / max。
4. pose delta 与 hit/miss 的关系。
5. 复用导致的 PSNR / SSIM / LPIPS / FID drop。

报告中不要把 `体段缓存-15mb带宽-aggressive` 作为主线依据；可以放附录或不使用。

### 10.5 可变 K 阵列与调度器实验

目标：测量统一 weighted-sum 阵列的利用率。

输入任务：

| 阶段 | K | 任务 |
|---|---:|---|
| feature interpolation | 3 | anchor -> Gaussian / control point coefficient interpolation |
| basis expansion | 15 | Gaussian 属性 basis 与 control point dxyz basis |
| LBS mix | 4 | 骨骼矩阵混合 |

必须输出：

```text
variable_k_scheduler_metrics.csv
variable_k_task_trace.csv
variable_k_config.json
```

必须测：

1. K=3 / K=15 / K=4 任务数。
2. 每类任务 cycles。
3. lane utilization。
4. idle cycles。
5. stage switch count。
6. dedicated-array baseline vs shared variable-K array 的面积/资源估算。

如果只是 Python cycle simulator，`data_source` 必须填 `simulation`，不能写成真实硬件结果。

### 10.6 pose 跳过 tile 实验

目标：测量 pose-guided active tile mask 的安全性和跳过比例。

运行配置：

| 配置 | 说明 |
|---|---|
| all_tiles | 不跳过 |
| gt_bbox_oracle | oracle 上界 |
| pose_joint_capsule | 推荐方案 |
| smpl_mesh_bbox | 可选对照 |

必须输出：

```text
summary_metrics.csv
per_frame_metrics.csv
leakage_check.json
final_config.json
overlay figures
```

必须测：

1. recall mean / min。
2. FN frame rate。
3. FN tiles p95 / max。
4. active tile ratio。
5. skip tile ratio。
6. bitpacked mask bytes。

只有当 `FN frame rate = 0` 且 `recall_min = 1.0` 时，才能称为 deployment-safe。否则只能称为 scheduling hint。

## 11. 真实性检查清单

每次生成报告前，Codex 必须执行以下检查：

1. 每个非空数值都有来源文件。
2. 所有来源文件存在。
3. 同一张表内的 baseline 和 innovation 使用同一 checkpoint、同一 frames、同一 camera，除非明确标注。
4. `estimate` 和 `new_run` 不混写。
5. LPIPS/FID 缺失时明确写 `未计算`，不能删除列。
6. 历史实验结果不能冒充本次新跑结果。
7. 组合 pipeline 没有实际运行时，不能把单点收益相乘写成真实结果。
8. 所有报告中必须保留 `provenance.json`。

`provenance.json` 建议格式：

```json
{
  "created_at": "YYYY-MM-DD HH:mm:ss",
  "workspace": "D:/aWORK/aYDXS/3dgs-2/avatar",
  "experiment_id": "E0",
  "data_source": "new_run | existing_result | estimate | simulation",
  "commands": [],
  "input_files": [],
  "output_files": [],
  "checkpoint": "",
  "dataset": "",
  "frames": "",
  "camera": "",
  "notes": ""
}
```

## 12. 最终报告结构

最终报告 `reports/实验报告-硬件创新点主线.md` 建议包含：

1. 实验目标与硬件边界。
2. 对齐原论文的指标协议。
3. Baseline 设置。
4. 创新点 pipeline 设置。
5. 单点消融结果。
6. 组合 pipeline 结果。
7. 硬件资源与访存分析。
8. 缓存命中率分析。
9. 可变 K 阵列利用率分析。
10. pose tile skip 安全性分析。
11. 真实性与可复验性声明。
12. 局限性与下一步。

真实性声明必须包含：

```text
本报告所有实验数值均来自列出的 CSV/JSON/log/checkpoint 统计文件；
未运行或无法验证的项目标为“待测”或“未验证”；
估算值均单独标注为 estimate，并给出公式和输入来源。
```

## 13. 推荐优先级

优先级从高到低：

1. 整理 E0/E1/E2/E3 的已有真实结果，统一成 `master_summary.csv`。
2. 跑 E4：mixed precision + codebook + small MLP 的真实组合质量实验。
3. 在 E4 基础上跑体段缓存，报告 hit-rate-oriented cache metrics。
4. 写 variable-K scheduler simulator，输出 `simulation` 数据。
5. 整理 pose tile skip 的 deployment-safe 配置，作为后端协同模块。
6. 补 LPIPS/FID。如果依赖无法安装，保留缺失说明。


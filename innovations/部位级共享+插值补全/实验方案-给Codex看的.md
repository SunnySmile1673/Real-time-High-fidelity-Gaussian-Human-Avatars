# 部位级共享 + 插值补全实验方案（给 Codex 看的）

## 1. 任务目标

在当前仓库中新增一套独立实验，不直接改 `mmlphuman-master` 主源码，验证“部位级异步更新 + 参数插值补全 + 提前分步带宽平滑”。

实验必须以项目原始实现为 baseline，输出以下对比：

1. `PSNR / SSIM / LPIPS(optional)`
2. `FPS`
3. `peak_weight_mb_per_frame`
4. `avg_weight_mb_per_frame`
5. `p95_weight_mb_per_frame`
6. `peak_bandwidth_MBps@60`
7. `bandwidth_reduction_vs_baseline`
8. `per-frame updated parts / interpolated parts`

注意：该创新点的核心收益是硬件片外权重峰值带宽下降。软件 FPS 需要实测，但不要把 Python 原型的 FPS 当作硬件最终速度。

## 2. 数据集硬约束

本实验必须使用连续动作序列。当前服务器上历史实验使用的一组间断动作序列不符合本实验测试条件，不能作为主测试集。间断序列会破坏线性插值假设，导致关键帧间误差、PSNR/SSIM drop 和 schedule 收益都不可解释。

主测试数据集固定为：

```text
D:\aWORK\aYDXS\3dgs-2\avatar\dataset\subject02\subject02
```

关键文件：

```text
images/
masks/
calibration.json
smpl_params.npz
missing_img_files.txt
missing_msk_files.txt
```

执行要求：

1. `data_dir` 默认使用 `D:\aWORK\aYDXS\3dgs-2\avatar\dataset\subject02\subject02`。
2. `pose_path` 默认使用 `D:\aWORK\aYDXS\3dgs-2\avatar\dataset\subject02\subject02\smpl_params.npz`。
3. camera 输入优先从 `calibration.json` 转换得到；如果 runner 复用现有 `cameras.json` 读取函数，需要新增转换步骤。
4. 如果实验迁移到服务器，先同步这份 `subject02` 连续数据集，再执行实验。
5. 历史服务器间断序列只能作为补充鲁棒性测试，不能进入主结论表。

报告必须在“实验配置”中写明：

```text
sequence_type = continuous
dataset = dataset/subject02/subject02
excluded_main_baseline = server discontinuous sequence
```

## 3. 必须复用和参考的代码

### 原始模型和渲染路径

- [mmlphuman-master/scene/mlp.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/mlp.py:27)
- [mmlphuman-master/scene/gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:321)
- [mmlphuman-master/scene/gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:332)
- [mmlphuman-master/scene/gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:560)
- [mmlphuman-master/test.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/test.py:1)

### 可复用实验工具

- [创新点实验/帧率/benchmark_mmlphuman_fps.py](/D:/aWORK/aYDXS/3dgs-2/avatar/创新点实验/帧率/benchmark_mmlphuman_fps.py:1)
- [创新点实验/稀疏/代码/run_sparse_experiment.py](/D:/aWORK/aYDXS/3dgs-2/avatar/创新点实验/稀疏/代码/run_sparse_experiment.py:1)
- [mmlphuman-master/experiments/representative_mlp/representative_inference.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/experiments/representative_mlp/representative_inference.py:1)
- [mmlphuman-master/experiments/representative_mlp/eval_render_metrics.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/experiments/representative_mlp/eval_render_metrics.py:1)

### 已有统计文件

- [body_part_gaussian_counts.csv](/D:/aWORK/aYDXS/3dgs-2/avatar/body_part_gaussian_counts.csv:1)
- [param_counts.csv](/D:/aWORK/aYDXS/3dgs-2/avatar/param_counts.csv:1)
- [render_metrics.csv](/D:/aWORK/aYDXS/3dgs-2/avatar/render_metrics.csv:1)

## 4. 新增文件位置

所有新增实验文件放在：

```text
D:\aWORK\aYDXS\3dgs-2\avatar\创新点实验\部位级共享+插值补全
```

建议结构：

```text
代码/
  part_async_inference.py
  run_part_async_experiment.py
results/
  part_async_summary.csv
  part_async_summary.json
  part_async_per_frame.csv
  bandwidth_trace.csv
  keyframe_schedule.json
renders/
  baseline/
  async_interp_safe/
  async_interp_medium/
  async_interp_aggressive/
  async_prefetch_safe/
  async_prefetch_medium/
  async_prefetch_aggressive/
figures/
  bandwidth_curve.png
  comparison_*.png
logs/
实验报告-部位级共享插值补全.md
```

## 5. 实验方法概述

实现一个 standalone runner：

```text
load checkpoint
load cameras and poses from subject02 continuous sequence
render baseline frames
for each async variant:
    build part masks
    build keyframe schedule
    run frame loop
    at keyframe: compute exact Gaussian params for updated parts
    at non-keyframe: interpolate cached params
    call gsplat.rasterization with complete params
    compute metrics
    record bandwidth trace
write csv/json/report
```

第一版不要修改 `GaussianModel` 源码。用实验脚本直接访问 `gaussians.get_xyz / get_covariance / get_opacity / get_color` 生成完整参数，然后按部位切片缓存。

## 6. 部位划分

优先复用 representative 实验里的部位划分逻辑：

- `build_anchor_part_id(weights_grid_info, xyz_ft)`
- `base_joint_to_part`
- `interpolate_skinningfield`

但是这次需要的是 Gaussian 级 part id，而不仅是 anchor 级 part id。

推荐实现：

```python
def build_gaussian_part_id(gaussians, data_dir):
    weights_grid_info = gaussians.weights_grid_info or load from data_dir/gaussian/lbs_weights_grid.npz
    lbs = interpolate_skinningfield(weights_grid_info, gaussians._xyz)
    joint_id = torch.argmax(lbs, dim=-1)
    part_id = joint_to_part[joint_id]
    return part_id  # shape [num_gaussians]
```

部位顺序固定：

```python
PART_NAMES = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]
```

并用 [body_part_gaussian_counts.csv](/D:/aWORK/aYDXS/3dgs-2/avatar/body_part_gaussian_counts.csv:1) 校验数量是否接近：

```text
torso: 6164
head_neck: 1788
left_arm: 2092
right_arm: 2143
left_leg: 3927
right_leg: 3886
total: 20000
```

如果由当前 checkpoint 重新计算得到的数量略有差异，以脚本实测值为准，并在报告里说明。

## 7. 参数生成函数

新增函数：

```python
@torch.no_grad()
def compute_full_gaussian_params(gaussians, cam, background):
    gaussians.cache_dict = {}
    sh = gaussians.get_sh
    covars = gaussians.get_covariance(1.0)
    cam_pos = torch.linalg.inv_ex(cam["w2c"])[0][:3, 3]
    colors = gaussians.get_color(cam_pos)
    params = {
        "means": gaussians.get_xyz.detach(),
        "covars": covars.detach(),
        "opacities": gaussians.get_opacity.detach(),
        "colors": colors.detach(),
    }
    return params
```

注意：

- 每次换 pose 后必须清空 `gaussians.cache_dict`，否则会复用上一帧缓存。
- `get_color` 依赖相机位置。第一版固定 `subject02` 的单个相机时可以缓存 color。多相机版本应缓存 SH 或每相机重新生成 color。

渲染函数：

```python
def render_from_params(project, params, cam, background):
    image, alpha, info = project["rasterization"](
        means=params["means"],
        quats=None,
        scales=None,
        opacities=params["opacities"],
        colors=params["colors"],
        viewmats=cam["w2c"][None],
        Ks=cam["K"][None],
        width=cam["width"],
        height=cam["height"],
        packed=False,
        near_plane=0.1,
        backgrounds=background[None],
        covars=params["covars"],
    )
    return image[0], alpha[0], info
```

可参考 [run_sparse_experiment.py](/D:/aWORK/aYDXS/3dgs-2/avatar/创新点实验/稀疏/代码/run_sparse_experiment.py:184) 中对 `gsplat.rasterization` 的 project import 和调用方式。

## 8. 关键帧 schedule

定义 variant：

```python
VARIANTS = [
    {
        "name": "baseline",
        "intervals": {"torso": 1, "head_neck": 1, "left_arm": 1, "right_arm": 1, "left_leg": 1, "right_leg": 1},
        "prefetch_window": 1,
    },
    {
        "name": "async_interp_safe",
        "intervals": {"torso": 4, "head_neck": 2, "left_arm": 2, "right_arm": 2, "left_leg": 3, "right_leg": 3},
        "prefetch_window": 1,
    },
    {
        "name": "async_interp_medium",
        "intervals": {"torso": 8, "head_neck": 3, "left_arm": 3, "right_arm": 3, "left_leg": 5, "right_leg": 5},
        "prefetch_window": 1,
    },
    {
        "name": "async_interp_aggressive",
        "intervals": {"torso": 12, "head_neck": 4, "left_arm": 4, "right_arm": 4, "left_leg": 8, "right_leg": 8},
        "prefetch_window": 1,
    },
    {
        "name": "async_prefetch_safe",
        "intervals": {"torso": 4, "head_neck": 2, "left_arm": 2, "right_arm": 2, "left_leg": 3, "right_leg": 3},
        "prefetch_window": 2,
    },
    {
        "name": "async_prefetch_medium",
        "intervals": {"torso": 8, "head_neck": 3, "left_arm": 3, "right_arm": 3, "left_leg": 5, "right_leg": 5},
        "prefetch_window": 4,
    },
    {
        "name": "async_prefetch_aggressive",
        "intervals": {"torso": 12, "head_neck": 4, "left_arm": 4, "right_arm": 4, "left_leg": 8, "right_leg": 8},
        "prefetch_window": 6,
    },
]
```

为了避免所有部位同一帧同时更新，给每个部位加固定 phase：

```python
PHASE = {
    "torso": 0,
    "head_neck": 1,
    "left_arm": 0,
    "right_arm": 1,
    "left_leg": 2,
    "right_leg": 3,
}
```

判断某部位是否为关键帧：

```python
def is_keyframe(frame_index, part_name, interval):
    if frame_index == 0:
        return True
    return (frame_index - PHASE[part_name]) % interval == 0
```

## 9. 插值缓存

第一版采用在线近似：

1. 关键帧时计算当前帧 exact params，更新该 part 的 `prev_key`。
2. 为了得到“后关键点”，可以在当前 frame 提前计算 `next_key_frame` 的 exact params 并缓存。
3. 非关键帧按 `prev_key` 和 `next_key` 插值。

实现上最简单稳妥的方式是两遍处理：

### Pass A：预计算 exact params

对所有评估帧先跑一遍 baseline exact 参数生成，保存在内存或临时 `.pt` 文件：

```python
exact_params_by_frame[frame_id] = {
    "means": ...,
    "covars": ...,
    "opacities": ...,
    "colors": ...,
}
```

这样质量实验稳定、容易实现。它不代表硬件实际每帧都计算，只是为了获得关键点 ground truth。

### Pass B：按 schedule 构造 async params

对每个 variant、每个 frame、每个 part：

```python
prev_k = max keyframe <= frame
next_k = min keyframe >= frame
alpha = (frame - prev_k) / max(next_k - prev_k, 1)
params_part = lerp(exact[prev_k][part], exact[next_k][part], alpha)
```

最后把 6 个部位拼回完整 `params`，调用 `render_from_params`。

这种两遍法适合第一版算法级实验，结论是“如果硬件在连续动作序列的关键点计算并缓存这些参数，插值质量如何”。后续再做真正在线 prefetch simulator。

## 10. Covariance 插值注意事项

`covars` shape 通常为 `[N, 3, 3]`。线性插值后建议：

```python
covars = 0.5 * (covars + covars.transpose(-1, -2))
```

如果 `gsplat` 报 covariance 非法或画面异常，新增 variant：

```text
interp_attr_then_covar
```

改为缓存并插值：

- `means`
- `scaling`
- `rotation`
- `opacity`
- `sh`

然后每帧重新用项目函数生成 covariance 和 color。第一版可先不做，除非矩阵插值失败。

## 11. 带宽模型

写死或从 CSV 读取各部位 L4-L5 权重：

```python
PART_WEIGHT_MB = {
    "torso": 27.636752,
    "head_neck": 7.938216,
    "left_arm": 8.526232,
    "right_arm": 9.114248,
    "left_leg": 17.640480,
    "right_leg": 17.346472,
}
BASELINE_WEIGHT_MB = 88.202400
INTERP_IO_MB_FULL = 3.840000
```

### 无 prefetch 的每帧权重流量

```python
weight_mb = sum(PART_WEIGHT_MB[p] for p in updated_parts)
```

### 有 prefetch 的每帧权重流量

模拟 DMA 平滑：

```python
for each part p:
    for each keyframe k:
        prefetch frames = [k - W + 1, ..., k]
        each frame adds PART_WEIGHT_MB[p] / W
```

忽略小于 0 的帧，第一帧初始化可单独记为 cold_start，不计入 steady-state peak，或同时报告含 cold-start / 不含 cold-start 两个峰值。

输出 `bandwidth_trace.csv` 字段：

```text
variant,frame_index,frame_id,updated_parts,interpolated_parts,weight_read_mb,prefetch_weight_read_mb,interp_io_mb,total_model_mb
```

summary 字段：

```text
method,frames,psnr,ssim,lpips,fps,peak_weight_mb_per_frame,avg_weight_mb_per_frame,p95_weight_mb_per_frame,peak_MBps_60,avg_MBps_60,reduction_peak_vs_baseline,reduction_avg_vs_baseline
```

baseline：

```python
peak_weight_mb_per_frame = 88.2024
avg_weight_mb_per_frame = 88.2024
peak_MBps_60 = 5292.144
```

## 12. 质量指标

可复用 `run_sparse_experiment.py` 中的：

- `psnr_torch`
- `ssim_torch`
- `image_to_uint8`

每帧记录：

```text
variant
frame_id
psnr_gt
ssim_gt
psnr_vs_baseline
ssim_vs_baseline
render_ms
```

其中：

- `psnr_gt`：创新渲染图 vs GT
- `psnr_vs_baseline`：创新渲染图 vs baseline 渲染图

baseline 自身：

```text
psnr_vs_baseline = inf
ssim_vs_baseline = 1.0
```

注意：质量统计必须基于 `subject02` 连续序列。不要混用旧服务器间断序列的渲染图或 GT 图。

## 13. FPS 测量

在 runner 里用 CUDA event 或 `time.perf_counter()` + `torch.cuda.synchronize()`。

建议测两种时间：

```text
param_build_ms: 拼接/插值参数耗时
render_ms: gsplat 渲染耗时
total_ms: param_build + render
fps = 1000 / mean(total_ms)
```

如果环境没有 CUDA，仍然写出 CPU timing，但报告里标注不可与 4090 baseline 横比。

## 14. 推荐命令参数

`run_part_async_experiment.py` 至少支持：

```text
--repo_dir
--model_dir
--ckpt_path
--data_dir
--cameras_json
--pose_path
--frames
--cam_ids
--variants
--out_dir
--use_test_pca
--save_renders
```

默认可指向本地现有文件：

```text
repo_dir=D:\aWORK\aYDXS\3dgs-2\avatar\mmlphuman-master
model_dir=D:\aWORK\aYDXS\3dgs-2\avatar\mmlphuman-master\_full_avrex_lbn1
ckpt_path=D:\aWORK\aYDXS\3dgs-2\avatar\mmlphuman-master\_full_avrex_lbn1\chkpnt24000.pth
data_dir=D:\aWORK\aYDXS\3dgs-2\avatar\dataset\subject02\subject02
calibration_json=D:\aWORK\aYDXS\3dgs-2\avatar\dataset\subject02\subject02\calibration.json
pose_path=D:\aWORK\aYDXS\3dgs-2\avatar\dataset\subject02\subject02\smpl_params.npz
```

如果实际执行在服务器上，不要沿用旧的间断动作序列。需要先把 `dataset/subject02/subject02` 同步到服务器，并在服务器上从 `calibration.json` 生成 camera 输入。

### calibration 转 camera 的要求

如果现有 loader 只支持 `cameras.json`：

1. 新增 `convert_subject02_calibration.py` 或在 runner 内实现转换。
2. 从 `calibration.json` 读取相机外参、内参、图像尺寸。
3. 输出统一格式 camera list：

```python
{
    "cam_id": int,
    "w2c": [[...], [...], [...], [...]],
    "K": [[...], [...], [...]],
    "width": int,
    "height": int,
}
```

4. 只选择一个固定相机作为第一版主评估相机。

## 15. 报告模板

生成：

```text
实验报告-部位级共享插值补全.md
```

必须包含：

```markdown
# 部位级共享 + 插值补全实验报告

## 实验配置
- checkpoint
- dataset: dataset/subject02/subject02
- sequence type: continuous
- camera
- frames
- device

## 方法对比表
| method | PSNR | SSIM | LPIPS | FPS | peak MB/frame | avg MB/frame | p95 MB/frame | peak MB/s@60 | peak reduction |

## 带宽曲线结论
- baseline 峰值
- async_interp 峰值
- async_prefetch 峰值

## 质量结论
- PSNR drop
- SSIM drop
- 最差帧

## 观察和风险
- covariance 插值风险
- 颜色视角依赖
- Python 原型 FPS 和硬件收益的区别

## 推荐后续
- 最推荐策略
- 是否需要误差贪心关键帧
- 是否需要 attr-level 插值替代 covariance 插值
```

## 16. 验收标准

实验完成至少需要：

1. 确认使用 `dataset/subject02/subject02` 连续序列，而不是服务器旧间断序列。
2. 生成 `part_async_summary.csv/json`。
3. 生成 `part_async_per_frame.csv`。
4. 生成 `bandwidth_trace.csv`。
5. baseline 和至少 3 个 async 策略都有 PSNR/SSIM/FPS。
6. 报告中明确列出峰值带宽下降倍数。
7. 若 LPIPS 不可用，报告写明原因，不要静默漏掉。

推荐主结论判据：

```text
async_prefetch_medium:
  PSNR drop <= 0.20 dB
  SSIM drop <= 0.002
  peak_weight_mb_per_frame <= baseline / 4
```

若达不到，优先调小头颈和手臂间隔，而不是先放弃整体策略。

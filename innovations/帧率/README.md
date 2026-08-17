# 帧率实验索引与复刻说明

## 创新点设计思想

帧率实验不是一个单独改变模型结构的压缩方案，而是给整个项目提供运行速度基线。它回答的是：在当前模型、当前 checkpoint、当前相机视角和当前硬件/软件环境下，MMLP Human 的实际渲染帧率大概是多少。通俗地说，它像一把尺子，后面的缓存、稀疏、码本、大小 MLP 等优化都需要和这把尺子对齐，才能说明到底省了多少或快了多少。

## 实验条件对照

| 实验条件 | 主要问题 | 实验方案 | 实验报告 | 实验产物 |
|---|---|---|---|---|
| cam0 / checkpoint 12000 FPS baseline | 复刻当前模型在 `cam0`、`chkpnt12000` 下的基础帧率 | 当前没有单独方案文档，实验方案主要体现在 [benchmark_mmlphuman_fps.py](benchmark_mmlphuman_fps.py) 的参数和流程中 | [12w_checkpoint_帧率基线复刻报告.md](12w_checkpoint_帧率基线复刻报告.md) | [results/fps_cam0_chkpnt12000.json](results/fps_cam0_chkpnt12000.json) |
| render-only 创新点帧率 | 只计时 `gaussians.render()`，不保存 PNG，不计算 GT/mask，用来判断创新点是否真的提升渲染调用速度 | 见下方“给 Codex 的复刻步骤” | [render_only_benchmark_table.md](render_only_benchmark_table.md) | [render_only_benchmark_table.csv](render_only_benchmark_table.csv) |

## 文件夹内容说明

- [benchmark_mmlphuman_fps.py](benchmark_mmlphuman_fps.py)：帧率测试脚本，也是当前目录下事实上的实验方案入口。
- [12w_checkpoint_帧率基线复刻报告.md](12w_checkpoint_帧率基线复刻报告.md)：记录测试过程、环境和基线结果。
- [results/fps_cam0_chkpnt12000.json](results/fps_cam0_chkpnt12000.json)：帧率测试的机器可读结果。
- [render_only_benchmark_table.md](render_only_benchmark_table.md)：本轮 render-only 帧率实验的人类可读表格。
- [render_only_benchmark_table.csv](render_only_benchmark_table.csv)：本轮 render-only 帧率实验的机器可读表格。

## 本轮 render-only 结论

本轮在服务器 `avat2r` 上测试，使用 `160` 帧，其中前 `20` 帧 warmup，后 `140` 帧统计。计时口径是不保存 PNG、不计算 GT/mask、不计算指标，只测推理片段。

| 创新点 | 条件 | render-only FPS | 相对各自 baseline | full segment FPS | 备注 |
|---|---|---:|---:|---:|---|
| 体段缓存 | `cache_safe` | 199.85 | +32.71% | 97.39 | 当前最适合作为 FPS 卖点 |
| 大小 MLP | `smallmlp_safe` | 192.41 | +57.04% | 94.46 | 前端 coeff 探针变慢，但完整 render 调用变快 |
| Basis 码本化 | `sh_opacity_scaling` | 180.51 | +5.30% | 100.73 | 当前是 dense reconstructed checkpoint，不代表真实硬件查表计时 |
| pose 跳过 tile | `pose_joint_capsule tile16 dilation3 radius20` | 未测 | 未测 | 未测 | 现有实验未接入 renderer gating，只能报告理论 tile 工作量降低 |

## 给 Codex 的复刻步骤

1. 连接服务器：

```powershell
C:\Windows\System32\OpenSSH\ssh.exe avat2r
```

2. 在服务器确认环境：

```bash
cd /root/autodl-tmp/mmlphuman
/root/miniconda3/bin/python - <<'PY'
import torch
print(torch.__version__, torch.cuda.is_available())
print(torch.cuda.get_device_name(0))
PY
```

3. 复刻时不要在项目目录写报告或图片。建议在服务器临时目录生成脚本，例如：

```bash
cat > /tmp/render_only_benchmark.py <<'PY'
# Codex should generate a temporary script here.
# The script must import the existing experiment hooks listed below,
# run 160 frames with 20 warmup frames, and print JSON to stdout.
PY
```

4. 临时脚本必须复用这些已有路径：

| 条件 | 服务器路径 |
|---|---|
| 体段缓存 baseline/cache_safe | `/root/autodl-tmp/mmlphuman/runtime_part_pose_cache_experiment` |
| Basis 码本 baseline/sh_opacity_scaling | `/root/autodl-tmp/mmlphuman/codebook_experiment/model_dirs` |
| 大小 MLP baseline/smallmlp_safe | `/root/autodl-tmp/mmlphuman/small_mlp_paper_config_cam00_white_jacket_120k` 和 `/root/autodl-tmp/models/white_jacket_man_full` |
| pose 跳过 tile | `/root/autodl-tmp/mmlphuman/pose_tile_skip_experiment` |

5. 临时脚本的计时口径必须固定：

- 总帧数：`160`
- warmup：`20`
- 统计帧：`140`
- 不保存 PNG
- 不计算 PSNR/SSIM/LPIPS
- 不处理 GT/mask
- 每帧设置 `gaussians.smpl_poses`、`gaussians.Th`、`gaussians.Rh`
- 用 `torch.cuda.synchronize()` 包住计时段

6. 建议输出以下字段：

| 字段 | 含义 |
|---|---|
| `input_setup_mean_ms` | DataLoader 输出转 cam，并写入姿态输入的耗时 |
| `coeff_probe_mean_ms` | 显式访问 `gaussians.get_encoded_feature` 的耗时 |
| `render_only_mean_ms` | 调用 `gaussians.render(cam, background=...)` 的耗时 |
| `full_segment_mean_ms` | input setup + coeff probe + render 的合并片段 |
| `runtime_cache_hit_rate_timed` | 体段缓存统计帧中的 cache hit rate |

7. 注意解释边界：

- `gaussians.render()` 不是单独 rasterizer kernel，它还包含 Gaussian 参数准备、Basis/LBS 相关访问和 rasterization。
- `coeff_probe` 是前端探针，不应和 `render_only` 简单相加解释为原始代码内部拆分，因为 `gaussians.render()` 内部会清空并重建部分 cache。
- `pose跳过tile` 当前没有真实 renderer gating 实现，不能报告真实 render FPS，只能报告理论 active tile mask 收益。

8. 本轮实际运行命令是：

```bash
BENCH_FRAMES=160 BENCH_WARMUP=20 /root/miniconda3/bin/python /tmp/render_only_benchmark.py
```

复刻完成后，把 stdout 中 JSON 结果整理成 [render_only_benchmark_table.csv](render_only_benchmark_table.csv) 同样的字段即可。

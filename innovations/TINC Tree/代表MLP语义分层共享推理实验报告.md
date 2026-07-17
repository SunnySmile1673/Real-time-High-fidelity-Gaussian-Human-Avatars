# 代表 MLP 语义分层共享推理实验报告

生成时间：2026-06-28  
远端服务器：`avat2r`  
远端项目目录：`/root/autodl-tmp/mmlphuman`  
数据目录：`/root/autodl-tmp/avatarrex_lbn1`  
统一 checkpoint：`/root/autodl-tmp/models/avrex_lbn1_full/chkpnt80000.pth`

## 1. 结论

本次实验未重新训练模型，也没有修改原始训练/测试源码。Baseline、代表 MLP 适中方案、代表 MLP 激进方案均加载同一个 80000 step checkpoint，仅在推理阶段替换 MLP 层参数。

只统计 MLP encoder 权重时，适中方案将参数量从 91,017,000 降至 22,609,448，减少 75.16%；激进方案降至 2,937,640，减少 96.77%。渲染质量方面，适中方案 PSNR 为 24.85、SSIM 为 0.9702；激进方案 PSNR 为 24.71、SSIM 为 0.9667。两种方案相对 Baseline 都有明显质量下降，说明直接用代表 MLP 分层共享会造成 hidden feature 分布不匹配。

## 2. 实验代码隔离

按要求，实验代码单独放在：

```text
/root/autodl-tmp/mmlphuman/experiments/representative_mlp/
```

本地同步副本位于：

```text
D:\aWORK\aYDXS\3dgs-2\avatar\mmlphuman-master\experiments\representative_mlp\
```

新增文件：

```text
representative_inference.py
test_representative.py
count_representative_params.py
eval_render_metrics.py
config_representative_medium.yaml
config_representative_aggressive.yaml
config_smoke.yaml
run_representative_remote.sh
```

未修改原始源码文件：

```text
scene/gaussian_model.py
scene/mlp.py
scene/scene.py
train.py
test.py
```

## 3. 代表 MLP 选择

由于实际 `avatarrex_lbn1` 使用 SMPL-X 扩展关节，LBS 权重通道数超过执行方案中的 24 关节映射。实验代码在不改原源码的前提下扩展了语义映射：jaw/eyes 归入 head_neck，左手扩展关节归入 left_arm，右手扩展关节归入 right_arm。

固定代表点如下：

| 类型 | MLP id |
|---|---:|
| global | 184 |
| torso | 235 |
| head_neck | 231 |
| left_arm | 127 |
| right_arm | 205 |
| left_leg | 179 |
| right_leg | 156 |

语义 anchor 数量：

| 部位 | anchor 数 |
|---|---:|
| torso | 94 |
| head_neck | 27 |
| left_arm | 29 |
| right_arm | 31 |
| left_leg | 60 |
| right_leg | 59 |

## 4. 汇总结果

| 方法 | MLP 参数量 | FP32 MB | FP16 MB | INT8 MB | 参数减少 | Coeff MSE | Coeff MAE | PSNR | SSIM | LPIPS | FID | FPS |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Baseline | 91,017,000 | 364.068 | 182.034 | 91.017 | 0.00% | 0.000000 | 0.000000 | 28.9190 | 0.9776 | N/A | N/A | 2.4016 |
| 代表 MLP 适中方案 | 22,609,448 | 90.438 | 45.219 | 22.609 | 75.16% | 0.658664 | 0.455640 | 24.8453 | 0.9702 | N/A | N/A | 2.5044 |
| 代表 MLP 激进方案 | 2,937,640 | 11.751 | 5.875 | 2.938 | 96.77% | 1.036431 | 0.650330 | 24.7095 | 0.9667 | N/A | N/A | 2.3956 |

说明：LPIPS/FID 本次未输出真实值，原因是远端环境未配置对应评估模型和 FID 图像统计依赖；报告中未用估计值替代。

## 5. 实验命令

远端使用的统一 checkpoint 通过软链接放在：

```text
/root/autodl-tmp/mmlphuman/exp_baseline/chkpnt80000.pth
```

完整实验脚本：

```bash
cd /root/autodl-tmp/mmlphuman
PATH=/root/miniconda3/bin:$PATH experiments/representative_mlp/run_representative_remote.sh
```

单独运行命令：

```bash
PATH=/root/miniconda3/bin:$PATH /root/miniconda3/bin/python experiments/representative_mlp/test_representative.py \
  --config config/avrex_lbn1.yaml \
  --model_dir ./exp_baseline \
  --out_dir ./render_baseline \
  --data_dir ../avatarrex_lbn1 \
  --share_mode baseline

PATH=/root/miniconda3/bin:$PATH /root/miniconda3/bin/python experiments/representative_mlp/test_representative.py \
  --config experiments/representative_mlp/config_representative_medium.yaml \
  --model_dir ./exp_baseline \
  --out_dir ./render_representative_medium \
  --data_dir ../avatarrex_lbn1 \
  --share_mode medium

PATH=/root/miniconda3/bin:$PATH /root/miniconda3/bin/python experiments/representative_mlp/test_representative.py \
  --config experiments/representative_mlp/config_representative_aggressive.yaml \
  --model_dir ./exp_baseline \
  --out_dir ./render_representative_aggressive \
  --data_dir ../avatarrex_lbn1 \
  --share_mode aggressive
```

## 6. 输出文件

远端输出：

```text
/root/autodl-tmp/mmlphuman/render_baseline/
/root/autodl-tmp/mmlphuman/render_representative_medium/
/root/autodl-tmp/mmlphuman/render_representative_aggressive/
/root/autodl-tmp/mmlphuman/experiments/representative_mlp/param_counts.csv
/root/autodl-tmp/mmlphuman/experiments/representative_mlp/render_metrics.csv
```

本地根目录已拉回：

```text
param_counts.csv
render_metrics.csv
representative_ids_baseline.json
representative_ids_medium.json
representative_ids_aggressive.json
```

## 7. 备注

Baseline 使用实验 harness 中的 `share_mode=baseline`，其 MLP 计算路径与原始 `scene/mlp.py::vmap_mlp` 的逐层 batched einsum 等价；这样做是为了在不修改原 `test.py` 的前提下记录 FPS 和统一输出结构。三组均渲染 `cam_ids: [1]`、`num_frame: 500`。

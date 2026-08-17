# Pose 级 Tile 稀疏实验方案（给 Codex 看的）

## 1. 研究目标与不主张的结论

目标：实现并评估一个局部模块：

```text
input:
  pose, Rh, Th, camera K, camera w2c, image width/height, tile_size

output:
  active_tile_mask
```

该模块用于在硬件完成 Gaussian 参数生成的同时，额外输出一个屏幕空间 tile 可见性提示。外部 Gaussian renderer 可以据此跳过部分背景 tile。

本实验只证明：

- pose/camera conditioned 粗 tile mask 是否能以高 recall 覆盖人体 foreground tile；
- 在保守 dilation 下能跳过多少 tile；
- mask 数据量、时序稳定性和 worst-case 行为；
- 该模块作为硬件输出 metadata 的可行性。

本实验不证明：

- 不证明真实硬件 FPS；
- 不证明 renderer kernel 已经集成 mask；
- 不证明端到端系统加速；
- 不证明跨 subject 泛化；
- 不证明训练集或 validation 集表现就是最终表现。

最终报告必须明确区分：

```text
train-fit sanity
validation/model-selection
main test
stress test
theoretical estimate
software prototype measurement
real hardware measurement, if absent then write "not measured"
```

## 2. 数据集与样本范围

默认数据集：

```text
dataset_name: avatarrex_lbn1
repo: D:/aWORK/aYDXS/3dgs-2/avatar
project_code: mmlphuman-master
data_source_expected_remote: /root/autodl-tmp/avatarrex_lbn1
model_source_expected_remote: /root/autodl-tmp/models/avrex_lbn1_eval120k or /root/autodl-tmp/models/avrex_lbn1_full
```

本地如果缺少完整 RGB/mask，可只生成方案和脚本；真实实验建议在服务器端完整数据上执行。

样本单位：

```text
sample_id = "{subject}:{frame_id}:{cam_id}"
input = pose, Rh, Th, K, w2c, width, height, tile_size
gt_label = tile mask converted from foreground mask
```

GT tile label 生成规则：

1. 读取 foreground mask；
2. 转为 boolean foreground；
3. 按 tile grid 聚合；
4. 一个 tile 内 foreground pixel 数量 >= `gt_min_fg_pixels` 则为 GT active；
5. 默认 `gt_min_fg_pixels = 1`；
6. 可额外保存 `gt_active_ratio`。

默认配置：

```yaml
tile_size: 16
gt_min_fg_pixels: 1
mask_dilation_candidates: [0, 1, 2, 3]
tile_size_candidates: [8, 16, 32]
seed: 20260718
```

## 3. 数据划分方案

不要随机划分连续帧。按 frame range 和 camera 划分。

推荐 split：

```yaml
subject: avatarrex_lbn1
splits:
  train_fit:
    frames: [0, 599]
    cameras: [0, 1, 2, 3, 4, 5, 6, 7]
    purpose: sanity and geometry radius fitting only
  validation:
    frames: [800, 1099]
    cameras: [0, 1, 2, 3, 4, 5, 6, 7]
    purpose: choose tile_size, dilation, radius_scale, method variant
  main_test:
    frames: [1300, 1599]
    cameras: [0, 1, 2, 3, 4, 5, 6, 7]
    purpose: final core conclusion
  stress_motion:
    frames: [1700, 1900]
    cameras: [0, 1, 2, 3, 4, 5, 6, 7]
    purpose: held-out later temporal/motion segment
  stress_camera:
    frames: [1300, 1599]
    cameras: [9, 10, 11, 12, 14, 15]
    purpose: held-out camera viewpoints
```

Seen / held-out dimensions:

- subject: seen only. Do not claim cross-subject generalization.
- camera: main_test seen; stress_camera held-out.
- motion/time: validation and tests are held-out temporal ranges.
- environment/device: seen unless explicitly changed.

Leakage rule:

- No `(frame_id, cam_id)` overlap between any split.
- No final config selection using main_test or stress results.
- If a bug is fixed after final test, rerun all splits and regenerate report.

## 4. Baseline、Proposed Method 和 Ablation 设置

### Baselines

Implement all:

1. `all_tiles`
   - all tiles active.
   - recall should be exactly 1.0 when GT exists.
   - skip_ratio = 0.

2. `gt_oracle_tile`
   - use GT tile mask plus candidate dilation.
   - this is upper-bound only.
   - mark clearly as oracle, not deployable.

3. `gt_bbox`
   - compute a single 2D bbox from GT foreground mask.
   - active all tiles intersecting bbox.
   - oracle-ish because it uses GT; use as upper/simple reference.

4. `smpl_or_joint_bbox`
   - project coarse body or joints to a single whole-body bbox.
   - deployable if it uses only pose/camera.

### Proposed

`pose_capsule_parts`

Algorithm:

1. Load pose/Rh/Th for frame.
2. Get SMPL joints or available skeleton joints.
3. Define coarse body parts:
   - head_neck
   - torso
   - left_upper_arm
   - left_lower_arm
   - right_upper_arm
   - right_lower_arm
   - left_upper_leg
   - left_lower_leg
   - right_upper_leg
   - right_lower_leg
   - hands/feet optional
4. For each part, create a 3D capsule or axis-aligned local bbox using joint endpoints and a radius.
5. Sample endpoints plus conservative perpendicular radius points, or use projected analytic bbox approximation.
6. Project points using `K @ w2c`.
7. Convert 2D part bounds to tile bounds.
8. OR all part tile masks.
9. Apply tile dilation.
10. Save active_tile_mask.

If SMPL mesh vertices are easily available, implement an additional `smpl_mesh_coarse` variant:

- pose SMPL mesh;
- optionally subsample vertices;
- project vertices;
- compute per-part or whole-body tile coverage;
- still do dilation.

### Required ablations

Run on validation, then selected finalists on tests:

- `tile_size`: 8, 16, 32
- `dilation`: 0, 1, 2, 3
- `radius_scale`: 0.75, 1.0, 1.25, 1.5
- `geometry`: whole_body_bbox, part_bbox, capsule_parts, smpl_mesh_coarse if available
- `temporal`: none, prev_or_current, prev_current_next only if future frames are allowed; otherwise do not use future in online setting
- `camera_input`: with_camera vs no_camera_failure_control

`no_camera_failure_control` should intentionally show that pose-only cannot determine screen-space tiles. Do not use it as a serious candidate.

## 5. 训练、调参、模型选择规则

First version should be deterministic geometry, not a neural network.

Allowed train-fit use:

- estimate rough body-part radii from train-fit labels;
- debug coordinate transforms;
- sanity visualization.

Allowed validation use:

- select method variant;
- select tile size;
- select dilation;
- select radius scale.

Selection rule:

```text
candidate_set = all validation configs
valid_candidates = configs with:
  foreground_tile_recall_mean >= 0.999
  false_negative_frame_rate <= 0.01
  fn_tile_count_p95 <= 1

if valid_candidates not empty:
  choose config with smallest active_tile_ratio_mean
else:
  choose config with highest recall_mean, then lowest fn_frame_rate, then lowest active_tile_ratio_mean
  mark as "not deployment-safe"
```

Forbidden:

- Do not inspect main_test to tune parameters.
- Do not tune after seeing stress failures unless rerunning from scratch and reporting it as a new experiment.
- Do not include test samples in radius fitting.
- Do not report train-fit as main result.

## 6. 最终测试协议

Procedure:

1. Create output root:

```text
Avatargit/innovations/pose级tile稀疏/
```

2. Create subdirs:

```text
code/
configs/
splits/
results/
figures/
reports/
logs/
```

3. Generate `splits/split_manifest.json`.
4. Run leakage check and write `results/leakage_check.json`.
5. Run train_fit sanity for all candidate methods.
6. Run validation grid.
7. Select final config and save `configs/final_config.json`.
8. Freeze final config.
9. Run main_test once.
10. Run stress_motion once.
11. Run stress_camera once.
12. Generate final report.

Main test single-use rule:

- The first run after `final_config.json` is frozen is the official main test.
- If code crashes before producing complete metrics, record crash and rerun after fixing from train_fit onward.
- If metrics are bad, do not tune on main_test. Report the bad result or start a clearly marked new experiment with a new validation-only selection process.

## 7. 评价指标

Per frame metrics:

```text
gt_active_tiles
pred_active_tiles
true_positive_tiles
false_positive_tiles
false_negative_tiles
true_negative_tiles
recall
precision
fn_tile_count
fp_tile_count
active_tile_ratio
skip_tile_ratio
mask_bytes
```

Aggregate metrics:

- mean
- std
- 95% confidence interval via bootstrap over frames or frame-camera samples
- p50, p90, p95, p99
- max / worst
- worst-5 samples

Temporal metrics:

```text
mask_iou_t_t1
gt_mask_iou_t_t1
active_count_delta
active_count_delta_abs
fn_burst_length
```

If renderer integration is added:

```text
PSNR
SSIM
LPIPS
PSNR_drop_vs_no_mask
SSIM_drop_vs_no_mask
render_ms_software
```

Hardware-related reporting categories:

```text
theoretical_estimate:
  skip_tile_ratio, estimated tile work reduction

simulation:
  estimated Gaussian-tile pair reduction if computed

software_prototype:
  Python or CUDA runtime measured on named GPU/CPU

real_hardware:
  only if actual hardware implementation exists
```

Never label theoretical or software prototype numbers as real hardware speedup.

Visualization requirements:

- Overlay GT active tile in green.
- Overlay predicted active tile boundary in blue.
- Mark false negative tiles in red.
- Mark false positive tiles in yellow.
- Save worst-5 per split.
- Save one representative temporal strip per split.

## 8. 防泄漏检查清单

Implement `check_splits.py` or equivalent.

Automatic checks:

```text
[ ] sample_id uniqueness within manifest
[ ] no overlap train_fit vs validation
[ ] no overlap train_fit vs main_test
[ ] no overlap train_fit vs stress_motion
[ ] no overlap train_fit vs stress_camera
[ ] no overlap validation vs main_test
[ ] no overlap validation vs stress_motion
[ ] no overlap validation vs stress_camera
[ ] held-out stress_camera cameras absent from train_fit and validation
[ ] final_config generated only after validation
[ ] main_test result generated after final_config
[ ] dataset missing samples logged
```

Manual checks:

```text
[ ] frame ranges are contiguous blocks, not random shuffle
[ ] test frames are not adjacent to train frames where avoidable
[ ] validation was not reused as final test
[ ] train-fit appears only in sanity section
[ ] GT oracle is marked as non-deployable upper bound
```

## 9. 结果表格模板

Save CSV and Markdown tables.

Main tile table:

| method | split | tile_size | dilation | radius_scale | recall_mean | recall_ci95 | fn_frame_rate | fn_p95 | fn_max | active_ratio_mean | skip_ratio_mean | temporal_iou_mean |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|

Tail table:

| method | split | active_ratio_p95 | active_ratio_max | jitter_p95 | jitter_max | longest_fn_burst | worst_frame_id | worst_cam_id |
|---|---|---:|---:|---:|---:|---:|---:|---:|

Potential work reduction table:

| method | split | tiles_total | skipped_tiles_mean | skip_ratio_mean | mask_bytes | estimate_type | prototype_ms |
|---|---|---:|---:|---:|---:|---|---:|

Renderer quality table, optional:

| method | split | PSNR | SSIM | LPIPS | PSNR_drop | SSIM_drop | worst_frame |
|---|---|---:|---:|---:|---:|---:|---|

Worst case table:

| rank | split | method | frame_id | cam_id | fn_tiles | active_ratio | cause | figure |
|---:|---|---|---:|---:|---:|---:|---|---|

## 10. 可信结论的判定标准

Deployment-safe local module:

```text
main_test:
  recall_mean >= 0.999
  fn_frame_rate <= 0.01
  fn_tile_count_p95 <= 1
  skip_ratio_mean >= 0.20

stress tests:
  recall_mean >= 0.995
  fn_frame_rate <= 0.03
  skip_ratio_mean >= 0.10

metadata:
  mask_bytes <= 1024 bytes/frame for 720p/16x16 or equivalent

temporal:
  no visually obvious flicker in worst temporal strip
```

If criteria fail:

- high recall, low skip: safe but weak acceleration potential;
- high skip, high FN: unsafe for renderer skip, maybe usable only as scheduling hint;
- good main, bad stress: narrow-distribution result only;
- strong oracle, weak proposed: pose/camera geometry is insufficient; consider SMPL mesh or learned predictor.

## 11. 失败案例和风险分析

Expected failure cases:

- loose clothing extends outside SMPL body;
- hands/feet/fingers occupy small distant tiles;
- side-view camera makes limb capsules overlap poorly;
- self-occlusion changes foreground shape;
- masks contain noise or holes;
- projected joints inaccurate due to coordinate convention;
- dilation hides errors but reduces skip benefit;
- large tiles reduce skip ratio;
- small tiles increase FN risk and control overhead.

Mitigations:

- conservative dilation;
- per-part radius scale;
- report held-out camera stress;
- visualize false negatives;
- keep GT oracle separate;
- require near-zero FN before claiming renderer-skippable mask;
- optionally output three-level mask:

```text
0 = definitely empty
1 = uncertain, render conservatively
2 = definitely active
```

For first experiment, binary mask is enough.

## 12. 可复现记录要求

Every run must write:

```text
configs/final_config.json
splits/split_manifest.json
results/leakage_check.json
results/validation_grid.csv
results/main_test_metrics.csv
results/stress_motion_metrics.csv
results/stress_camera_metrics.csv
results/summary.json
reports/final_report.md
logs/run_environment.txt
```

`run_environment.txt` should include:

- date/time;
- machine name;
- OS;
- Python version;
- torch version if used;
- CUDA/GPU if used;
- repository path;
- source file hashes;
- dataset path;
- checkpoint path if used;
- seed;
- command lines.

Repro rule:

- Re-running with same `split_manifest.json`, `final_config.json`, seed, and code hash should reproduce aggregate metrics within small tolerance.
- For deterministic geometry, exact equality is expected except for ordering/log formatting.

## 13. 给实验执行 AI 的逐步执行清单

1. Do not edit `mmlphuman-master` source for the first prototype.
2. Work under:

```text
D:/aWORK/aYDXS/3dgs-2/avatar/Avatargit/innovations/pose级tile稀疏
```

3. Create missing dirs: `code`, `configs`, `splits`, `results`, `figures`, `reports`, `logs`.
4. Write `configs/default_config.yaml`.
5. Write split manifest generator.
6. Write leakage checker.
7. Write GT tile label generator from foreground masks.
8. Write baseline methods:
   - all_tiles
   - gt_oracle_tile
   - gt_bbox
   - joint/SMPL whole-body bbox
9. Write proposed method:
   - pose_capsule_parts
10. Save per-frame masks as compact npz or png previews.
11. Run train_fit sanity and save 10 visual overlays.
12. Run validation candidate grid.
13. Apply model selection rule exactly.
14. Save final config.
15. Run main_test once with final config.
16. Run stress_motion once.
17. Run stress_camera once.
18. Compute aggregate metrics with CI/p95/max/worst-5.
19. Generate visual overlays for representative and worst cases.
20. Write final report with sections:
   - train-fit sanity
   - validation
   - main test
   - stress tests
   - proven conclusions
   - unproven conclusions
   - risks and failure cases
21. Do not claim real hardware speedup unless real hardware measurement exists.


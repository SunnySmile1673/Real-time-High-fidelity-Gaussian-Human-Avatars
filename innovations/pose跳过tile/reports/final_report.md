# Pose 跳过 Tile 实验报告（White Jacket Man, 120k）

## 1. 研究边界

本实验验证的是 pose/camera 条件下生成 coarse active tile mask 的局部模块可行性。它不证明真实硬件端到端加速，也不证明外部 Gaussian renderer 已经使用该 mask。

## 2. 数据与模型

- data_dir: `/root/autodl-tmp/dataset/subject02/subject02`
- checkpoint: `/root/autodl-tmp/models/white_jacket_man_full/chkpnt120000.pth`
- tile candidates: `[16, 32]`
- dilation candidates: `[0, 1, 2, 3]`
- radius candidates: `[12, 20, 32, 48]`
- available camera: cam00 only; held-out camera stress is not available for this checkpoint.

## 3. 防泄漏检查

- pass: `True`
- split counts: `{'train_fit_sanity': 80, 'validation': 80, 'main_test': 80, 'stress_motion': 80}`

## 4. Final Config

```json
{
  "split": "validation",
  "method": "pose_joint_capsule",
  "tile_size": 16,
  "dilation": 3,
  "radius_px": 20,
  "frames": 80,
  "recall_mean": 1.0,
  "recall_min": 1.0,
  "precision_mean": 0.5254346260420004,
  "fn_frame_rate": 0.0,
  "fn_tiles_mean": 0.0,
  "fn_tiles_p95": 0.0,
  "fn_tiles_max": 0.0,
  "active_tile_ratio_mean": 0.16582547949735452,
  "active_tile_ratio_p95": 0.17709986772486774,
  "skip_tile_ratio_mean": 0.8341745205026456,
  "mask_bytes_bitpacked": 756.0,
  "selection_pool": "deployment_safe"
}
```

## 5. Summary Metrics

| split | method | tile | dilation | radius | frames | recall mean | recall min | FN frame rate | FN p95 | FN max | active ratio | skip ratio |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| train_fit_sanity | all_tiles | 16 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| train_fit_sanity | all_tiles | 16 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| train_fit_sanity | all_tiles | 16 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| train_fit_sanity | all_tiles | 16 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| train_fit_sanity | all_tiles | 32 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| train_fit_sanity | all_tiles | 32 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| train_fit_sanity | all_tiles | 32 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| train_fit_sanity | all_tiles | 32 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| train_fit_sanity | gt_bbox_oracle | 16 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.0977 | 0.9023 |
| train_fit_sanity | gt_bbox_oracle | 16 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1170 | 0.8830 |
| train_fit_sanity | gt_bbox_oracle | 16 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1376 | 0.8624 |
| train_fit_sanity | gt_bbox_oracle | 16 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1595 | 0.8405 |
| train_fit_sanity | gt_bbox_oracle | 32 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1059 | 0.8941 |
| train_fit_sanity | gt_bbox_oracle | 32 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1468 | 0.8532 |
| train_fit_sanity | gt_bbox_oracle | 32 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1929 | 0.8071 |
| train_fit_sanity | gt_bbox_oracle | 32 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.2443 | 0.7557 |
| train_fit_sanity | pose_joint_capsule | 16 | 3 | 20 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1285 | 0.8715 |
| validation | all_tiles | 16 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| validation | all_tiles | 16 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| validation | all_tiles | 16 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| validation | all_tiles | 16 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| validation | all_tiles | 32 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| validation | all_tiles | 32 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| validation | all_tiles | 32 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| validation | all_tiles | 32 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| validation | gt_bbox_oracle | 16 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1560 | 0.8440 |
| validation | gt_bbox_oracle | 16 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1807 | 0.8193 |
| validation | gt_bbox_oracle | 16 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.2064 | 0.7936 |
| validation | gt_bbox_oracle | 16 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.2330 | 0.7670 |
| validation | gt_bbox_oracle | 32 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1706 | 0.8294 |
| validation | gt_bbox_oracle | 32 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.2223 | 0.7777 |
| validation | gt_bbox_oracle | 32 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.2779 | 0.7221 |
| validation | gt_bbox_oracle | 32 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.3355 | 0.6645 |
| validation | pose_joint_capsule | 16 | 3 | 20 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1658 | 0.8342 |
| main_test | all_tiles | 16 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| main_test | all_tiles | 16 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| main_test | all_tiles | 16 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| main_test | all_tiles | 16 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| main_test | all_tiles | 32 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| main_test | all_tiles | 32 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| main_test | all_tiles | 32 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| main_test | all_tiles | 32 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| main_test | gt_bbox_oracle | 16 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1012 | 0.8988 |
| main_test | gt_bbox_oracle | 16 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1223 | 0.8777 |
| main_test | gt_bbox_oracle | 16 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1447 | 0.8553 |
| main_test | gt_bbox_oracle | 16 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1684 | 0.8316 |
| main_test | gt_bbox_oracle | 32 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1131 | 0.8869 |
| main_test | gt_bbox_oracle | 32 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1581 | 0.8419 |
| main_test | gt_bbox_oracle | 32 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.2084 | 0.7916 |
| main_test | gt_bbox_oracle | 32 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.2640 | 0.7360 |
| main_test | pose_joint_capsule | 16 | 3 | 20 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1391 | 0.8609 |
| stress_motion | all_tiles | 16 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| stress_motion | all_tiles | 16 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| stress_motion | all_tiles | 16 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| stress_motion | all_tiles | 16 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| stress_motion | all_tiles | 32 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| stress_motion | all_tiles | 32 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| stress_motion | all_tiles | 32 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| stress_motion | all_tiles | 32 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 1.0000 | 0.0000 |
| stress_motion | gt_bbox_oracle | 16 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1410 | 0.8590 |
| stress_motion | gt_bbox_oracle | 16 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1627 | 0.8373 |
| stress_motion | gt_bbox_oracle | 16 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1858 | 0.8142 |
| stress_motion | gt_bbox_oracle | 16 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.2101 | 0.7899 |
| stress_motion | gt_bbox_oracle | 32 | 0 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1507 | 0.8493 |
| stress_motion | gt_bbox_oracle | 32 | 1 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1966 | 0.8034 |
| stress_motion | gt_bbox_oracle | 32 | 2 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.2479 | 0.7521 |
| stress_motion | gt_bbox_oracle | 32 | 3 | 12 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.3044 | 0.6956 |
| stress_motion | pose_joint_capsule | 16 | 3 | 20 | 80 | 1.000000 | 1.000000 | 0.0000 | 0.00 | 0 | 0.1538 | 0.8462 |

## 6. 可信结论

- 本实验可以报告 tile mask 的理论 skip 潜力、mask 数据量和漏检风险。
- 本实验不能报告真实硬件 FPS 提升；真实 renderer/kernel 未在本实验中改造。
- 如果 main/stress 中出现 non-zero FN，需要将该设置标记为不可直接作为安全 skip mask，只能作为调度提示或继续增大保守边界。

## 7. 主要风险

- white jacket checkpoint 只有 cam00，无法验证 held-out camera。
- SMPL-X mesh/capsule 是人体近似，宽松衣服和边缘 mask 可能漏检。
- dilation 会提高 recall，但降低 skip ratio。
- GT mask 标签自身存在边缘噪声。

## 8. 产物

- `results/per_frame_metrics.csv`
- `results/summary_metrics.csv`
- `configs/final_config.json`
- `figures/*overlay*.png`：绿色为 TP tile，黄色为 FP tile，红色为 FN tile。


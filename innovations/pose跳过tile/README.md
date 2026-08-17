# pose 跳过 tile 实验索引

## 创新点设计思想

这个创新点利用人体姿态来判断哪些渲染 tile 大概率不会被当前人体占据。原始渲染会更保守地处理屏幕区域，而 pose 跳过 tile 希望在进入重计算之前，先用骨架或关节胶囊给出一个粗略占用范围，把明显空白或影响极小的 tile 跳过。通俗地说，就是让硬件先看一眼“人现在大概在哪里”，只把算力集中到可能真的有贡献的屏幕块上。

## 实验条件对照

| 实验条件 | 主要问题 | 实验方案 | 实验报告 | 实验产物 |
|---|---|---|---|---|
| train_fit_sanity | 在训练分布内检查跳过规则是否能正确覆盖人体区域 | [实验方案-给我看的.md](实验方案-给我看的.md)、[实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-pose跳过tile-white-jacket-120k.md](实验报告-pose跳过tile-white-jacket-120k.md)、[reports/final_report.md](reports/final_report.md) | [results/per_frame_metrics.csv](results/per_frame_metrics.csv)、[figures/train_fit_sanity_pose_joint_capsule_00000000_cam00_overlay.png](figures/train_fit_sanity_pose_joint_capsule_00000000_cam00_overlay.png) |
| validation | 在验证帧上检查 tile 跳过是否稳定 | [实验方案-给我看的.md](实验方案-给我看的.md) | [实验报告-pose跳过tile-white-jacket-120k.md](实验报告-pose跳过tile-white-jacket-120k.md) | [figures](figures) 中 `validation_*_overlay.png` |
| main_test | 在主测试帧上评估最终效果 | [实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [reports/final_report.md](reports/final_report.md) | [results/summary_metrics.csv](results/summary_metrics.csv)、[results/summary_metrics.json](results/summary_metrics.json)、[figures/main_test_pose_joint_capsule_00001680_cam00_overlay.png](figures/main_test_pose_joint_capsule_00001680_cam00_overlay.png) |
| stress_motion | 用大幅动作帧检查边界情况下是否漏掉人体区域 | [实验方案-给Codex看的.md](实验方案-给Codex看的.md) | [实验报告-pose跳过tile-white-jacket-120k.md](实验报告-pose跳过tile-white-jacket-120k.md) | [results/leakage_check.json](results/leakage_check.json)、[figures/stress_motion_pose_joint_capsule_00002320_cam00_overlay.png](figures/stress_motion_pose_joint_capsule_00002320_cam00_overlay.png) |

## 文件夹内容说明

- [代码/run_pose_tile_skip_experiment.py](代码/run_pose_tile_skip_experiment.py)：主实验脚本，用于生成 tile 跳过结果、逐帧指标和 overlay 图。
- [source_model_files/config.yaml](source_model_files/config.yaml)：实验对应的模型配置备份。
- [results](results)：保存逐帧指标、汇总指标和漏检检查结果。
- [figures](figures)：保存人体 pose 胶囊与 tile 覆盖关系的可视化图，是判断是否跳过过头的主要材料。

后续修改实验条件时，优先调整脚本中的测试 split、tile 尺寸、pose 胶囊半径和安全边界。

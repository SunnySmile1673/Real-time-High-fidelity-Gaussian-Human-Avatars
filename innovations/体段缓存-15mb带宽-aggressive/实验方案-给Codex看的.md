# 体段缓存 15MB 带宽整形 aggressive 实验方案（给 Codex 看的）

## 1. 任务目标

在上一轮 `cache_aggressive` 的基础上新增一套调度模拟实验：

`cache_aggressive_15mb_scheduled`

目标：

1. 头颈 `head_neck` 每帧全量更新。
2. 手臂/手部相关通道使用更小命中阈值、更高刷新频率。
3. 引入硬件式解码缓冲器和带宽调度器。
4. 将每帧最大 L4/L5 权重读取限制在 `15 MB/frame` 以内。

本阶段优先做 trace-level 硬件调度模拟，不要求立刻重新渲染。第二阶段再把调度器接入 runtime cache 渲染路径，测真实 PSNR/SSIM。

## 2. 关键输入路径

上一轮 aggressive trace：

`D:\aWORK\aYDXS\3dgs-2\avatar\创新点实验\体段缓存\results\cache_trace_cache_aggressive.csv`

上一轮 summary：

`D:\aWORK\aYDXS\3dgs-2\avatar\创新点实验\体段缓存\results\summary.csv`

资源统计：

`D:\aWORK\aYDXS\3dgs-2\avatar\body_part_gaussian_counts.csv`

上一轮代码：

`D:\aWORK\aYDXS\3dgs-2\avatar\创新点实验\体段缓存\代码\runtime_part_pose_cache.py`

`D:\aWORK\aYDXS\3dgs-2\avatar\创新点实验\体段缓存\代码\run_runtime_part_pose_cache_experiment.py`

本轮新增文件放在：

`D:\aWORK\aYDXS\3dgs-2\avatar\创新点实验\体段缓存-15mb带宽-aggressive`

建议结构：

| 路径 | 内容 |
|---|---|
| `代码/simulate_15mb_scheduler.py` | trace-level 调度模拟器 |
| `代码/runtime_part_pose_cache_15mb.py` | 第二阶段真实渲染用 runtime cache + scheduler |
| `代码/run_15mb_scheduled_experiment.py` | 第二阶段渲染 runner |
| `results/scheduler_summary.csv` | 调度汇总 |
| `results/scheduler_trace.csv` | 每帧调度结果 |
| `results/task_trace.csv` | 每个 chunk 任务的创建、执行、完成记录 |
| `figures/bandwidth_curve.png` | 每帧带宽曲线 |
| `figures/queue_curve.png` | 队列长度曲线 |
| `实验报告-体段缓存-15mb带宽-aggressive.md` | 最终报告 |

## 3. 固定资源参数

使用十进制 MB，保持和上一轮一致。

```python
PART_WEIGHT_MB = {
    "torso": 27.636752,
    "head_neck": 7.938216,
    "left_arm": 8.526232,
    "right_arm": 9.114248,
    "left_leg": 17.640480,
    "right_leg": 17.346472,
}

BASELINE_MB_PER_FRAME = 88.202400
MAX_BUDGET_MB_PER_FRAME = 15.0
HEAD_EXACT_MB_PER_FRAME = PART_WEIGHT_MB["head_neck"]
DYNAMIC_BUDGET_MB_PER_FRAME = MAX_BUDGET_MB_PER_FRAME - HEAD_EXACT_MB_PER_FRAME
```

计算结果：

```text
head_neck 固定每帧全量更新 = 7.938216 MB
其它部位剩余预算 = 7.061784 MB/frame
```

## 4. chunk 拆分参数

因为 `torso`、`left_leg`、`right_leg`、`left_arm`、`right_arm` 的整部位权重都不能和 head_neck 同帧放进 15MB 预算，所以必须拆块。

固定 chunk 表：

```python
CHUNK_CONFIG = {
    "head_neck": {"chunks": 1, "chunk_mb": 7.938216, "always_exact": True},
    "torso": {"chunks": 4, "chunk_mb": 6.909188},
    "left_leg": {"chunks": 3, "chunk_mb": 5.880160},
    "right_leg": {"chunks": 3, "chunk_mb": 5.782157},
    "left_arm": {"chunks": 2, "chunk_mb": 4.263116},
    "right_arm": {"chunks": 2, "chunk_mb": 4.557124},
}
```

约束检查：

```text
head_neck + max(non_head_chunk)
= 7.938216 + 6.909188
= 14.847404 MB < 15 MB
```

因此每帧执行 `head_neck + 1 个非头颈 chunk` 时，最大带宽一定低于 15 MB/frame。

## 5. 新 aggressive 参数

```python
CACHE_AGGRESSIVE_15MB = {
    "name": "cache_aggressive_15mb_scheduled",
    "max_budget_mb_per_frame": 15.0,
    "head_neck_policy": "exact_every_frame",
    "dynamic_budget_mb_per_frame": 7.061784,
    "cache_parts": ["torso", "left_arm", "right_arm", "left_leg", "right_leg"],
    "exact_parts": ["head_neck"],
    "knn_k": 4,
    "use_interpolation": True,
    "interpolation": "inverse_pose_distance",
    "queue_capacity_chunks": 32,
    "scheduler": "deadline_priority",
    "max_non_head_chunks_per_frame": 1,
}
```

部位阈值和刷新间隔：

```python
PART_POLICY = {
    "head_neck": {
        "cache": False,
        "exact_every_frame": True,
        "pose_threshold": None,
        "force_refresh_interval": 1,
        "deadline_frames": 0,
        "priority": 0,
    },
    "left_arm": {
        "cache": True,
        "pose_threshold": 0.18,
        "force_refresh_interval": 8,
        "deadline_frames": 2,
        "priority": 1,
    },
    "right_arm": {
        "cache": True,
        "pose_threshold": 0.18,
        "force_refresh_interval": 8,
        "deadline_frames": 2,
        "priority": 1,
    },
    "left_leg": {
        "cache": True,
        "pose_threshold": 0.30,
        "force_refresh_interval": 18,
        "deadline_frames": 4,
        "priority": 2,
    },
    "right_leg": {
        "cache": True,
        "pose_threshold": 0.30,
        "force_refresh_interval": 18,
        "deadline_frames": 4,
        "priority": 2,
    },
    "torso": {
        "cache": True,
        "pose_threshold": 0.35,
        "force_refresh_interval": 20,
        "deadline_frames": 5,
        "priority": 3,
    },
}
```

说明：

1. `head_neck` 不再使用缓存近似，每帧精确更新。
2. `left_arm/right_arm` 代表当前部位划分中的手臂/手部通道，阈值从上一轮 aggressive 的宽松阈值收紧到 0.18，强刷间隔缩短到 8 帧。
3. `torso/legs` 保留 aggressive 风格缓存，但通过 chunk 化和调度器限制峰值。

## 6. trace-level 调度模拟器逻辑

输入：

`cache_trace_cache_aggressive.csv`

每帧处理：

1. 读入当前帧各部位 reason。
2. 固定计入 `head_neck` 全量更新，带宽加 7.938216 MB。
3. 对非头颈部位，如果 reason 是 `cache_miss` 或 `forced_miss`，创建一个 part decode job。
4. 将 part decode job 按 `CHUNK_CONFIG` 拆成多个 chunk task。
5. 任务字段包括：
   - `task_id`
   - `part`
   - `source_frame`
   - `chunk_id`
   - `chunk_count`
   - `chunk_mb`
   - `deadline_frame`
   - `priority`
   - `status`
6. 将 task 加入 decode queue。
7. 本帧剩余预算为 7.061784 MB。
8. 调度器选择队列中最高优先级且能放入预算的 1 个非头颈 chunk 执行。
9. 输出本帧实际带宽：
   - `actual_mb = head_neck_mb + scheduled_non_head_chunk_mb`
10. 如果没有可执行 chunk，则本帧实际带宽为 7.938216 MB。

## 7. 调度优先级

调度器使用 deadline priority：

排序 key：

```python
(
    deadline_frame,
    priority,
    source_frame,
    part_order,
    chunk_id,
)
```

其中 priority 数字越小越优先：

```text
head_neck: 0，但它不进队列，固定每帧执行
left_arm/right_arm: 1
left_leg/right_leg: 2
torso: 3
```

如果某个任务超过 deadline 仍未完成，需要记录：

```text
deadline_miss_count
max_deadline_overdue
```

## 8. 输出指标

`scheduler_summary.csv` 至少包含：

```text
method
frames
budget_mb_per_frame
max_actual_mb_per_frame
avg_actual_mb_per_frame
p95_actual_mb_per_frame
max_reduction_vs_88mb
avg_reduction_vs_88mb
queue_max_len
queue_avg_len
tasks_created
tasks_completed
tasks_pending_end
avg_task_latency
max_task_latency
deadline_miss_count
max_deadline_overdue
fallback_part_count
stale_age_avg
stale_age_max
```

`scheduler_trace.csv` 每帧至少包含：

```text
frame_id
head_mb
scheduled_part
scheduled_chunk_id
scheduled_chunk_mb
actual_mb
queue_len_start
queue_len_end
created_tasks
completed_tasks
deadline_misses
```

`task_trace.csv` 每个 chunk 至少包含：

```text
task_id
part
source_frame
chunk_id
chunk_count
chunk_mb
deadline_frame
scheduled_frame
latency_frames
deadline_overdue
```

## 9. 预期结果

硬约束：

```text
max_actual_mb_per_frame <= 15.0
```

预期：

```text
max_actual_mb_per_frame ≈ 14.85 MB
avg_actual_mb_per_frame ≈ 12-14 MB
p95_actual_mb_per_frame < 15 MB
max_reduction_vs_88mb ≈ 88.20 / 14.85 = 5.94x
```

注意这里的 `max_reduction_vs_88mb` 才是硬件峰值带宽口径，不是上一轮只看平均带宽。

## 10. 第二阶段真实渲染要求

如果 trace-level 调度稳定，再实现真实渲染版：

1. 复用上一轮 runtime cache 代码。
2. 每个部位 miss 后不立即更新完整系数，而是创建解码 job。
3. 只有该部位所有 chunk 都完成后，才用新 exact coeff 更新该部位缓存。
4. 在 job 完成前，当前帧继续使用旧 coeff 或 KNN 插值 coeff。
5. 渲染并计算 PSNR/SSIM。

第二阶段必须输出：

```text
PSNR
SSIM
PSNR drop vs baseline
SSIM drop vs baseline
max_actual_mb_per_frame
avg_actual_mb_per_frame
p95_actual_mb_per_frame
stale_age_avg
stale_age_max
```

## 11. 实验报告必须强调

上一轮 aggressive 的主要问题：

```text
平均带宽很低，但峰值仍是 88.20 MB/frame。
```

本轮新增调度器后要验证：

```text
通过 head_neck 固定精确更新、其它部位分块进入解码队列，
将任意实时帧最大 L4/L5 权重读取限制在 15 MB/frame 内。
```

报告要明确区分：

1. 平均带宽降低。
2. p95 带宽降低。
3. 最大带宽降低。

本轮真正主打的是第 3 点。

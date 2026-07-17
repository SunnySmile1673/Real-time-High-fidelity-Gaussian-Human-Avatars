from __future__ import annotations

import argparse
import csv
import json
from dataclasses import dataclass, asdict
from pathlib import Path
from statistics import mean
from typing import Dict, List, Optional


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

PART_NAMES = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]
NON_HEAD_PARTS = ["torso", "left_arm", "right_arm", "left_leg", "right_leg"]

CHUNK_CONFIG = {
    "head_neck": {"chunks": 1, "chunk_mb": 7.938216, "always_exact": True},
    "torso": {"chunks": 4, "chunk_mb": 6.909188},
    "left_leg": {"chunks": 3, "chunk_mb": 5.880160},
    "right_leg": {"chunks": 3, "chunk_mb": 5.782157},
    "left_arm": {"chunks": 2, "chunk_mb": 4.263116},
    "right_arm": {"chunks": 2, "chunk_mb": 4.557124},
}

PART_POLICY = {
    "head_neck": {"deadline_frames": 0, "priority": 0},
    "left_arm": {"deadline_frames": 2, "priority": 1},
    "right_arm": {"deadline_frames": 2, "priority": 1},
    "left_leg": {"deadline_frames": 4, "priority": 2},
    "right_leg": {"deadline_frames": 4, "priority": 2},
    "torso": {"deadline_frames": 5, "priority": 3},
}

PART_ORDER = {name: i for i, name in enumerate(PART_NAMES)}
MISS_REASONS = {"cache_miss", "forced_miss", "exact_part"}


@dataclass
class ChunkTask:
    task_id: int
    part: str
    source_frame: int
    chunk_id: int
    chunk_count: int
    chunk_mb: float
    deadline_frame: int
    priority: int
    scheduled_frame: Optional[int] = None

    @property
    def sort_key(self):
        return (
            self.deadline_frame,
            self.priority,
            self.source_frame,
            PART_ORDER[self.part],
            self.chunk_id,
        )


def read_csv(path: Path) -> List[Dict[str, str]]:
    with path.open("r", encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def write_csv(path: Path, rows: List[Dict]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    keys = []
    for row in rows:
        for key in row.keys():
            if key not in keys:
                keys.append(key)
    with path.open("w", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=keys)
        writer.writeheader()
        writer.writerows(rows)


def percentile(values: List[float], pct: float) -> float:
    if not values:
        return float("nan")
    xs = sorted(values)
    idx = (len(xs) - 1) * pct / 100.0
    lo = int(idx)
    hi = min(lo + 1, len(xs) - 1)
    frac = idx - lo
    return xs[lo] * (1.0 - frac) + xs[hi] * frac


def create_tasks(part: str, frame_id: int, next_task_id: int) -> List[ChunkTask]:
    cfg = CHUNK_CONFIG[part]
    policy = PART_POLICY[part]
    tasks = []
    for chunk_id in range(int(cfg["chunks"])):
        tasks.append(
            ChunkTask(
                task_id=next_task_id + chunk_id,
                part=part,
                source_frame=frame_id,
                chunk_id=chunk_id,
                chunk_count=int(cfg["chunks"]),
                chunk_mb=float(cfg["chunk_mb"]),
                deadline_frame=frame_id + int(policy["deadline_frames"]),
                priority=int(policy["priority"]),
            )
        )
    return tasks


def simulate(trace_rows: List[Dict[str, str]]) -> Dict[str, List[Dict]]:
    queue: List[ChunkTask] = []
    scheduler_rows: List[Dict] = []
    task_rows: List[Dict] = []
    all_tasks: List[ChunkTask] = []
    next_task_id = 0
    stale_age = {part: 0 for part in NON_HEAD_PARTS}

    for row in trace_rows:
        frame_id = int(row["frame_id"])
        queue_len_start = len(queue)
        created = 0

        for part in NON_HEAD_PARTS:
            reason = row.get(f"{part}_reason", "")
            if reason in MISS_REASONS:
                new_tasks = create_tasks(part, frame_id, next_task_id)
                next_task_id += len(new_tasks)
                queue.extend(new_tasks)
                all_tasks.extend(new_tasks)
                created += len(new_tasks)
                stale_age[part] += 1

        remaining = DYNAMIC_BUDGET_MB_PER_FRAME
        scheduled: Optional[ChunkTask] = None
        executable = [t for t in queue if t.chunk_mb <= remaining + 1e-9]
        if executable:
            executable.sort(key=lambda t: t.sort_key)
            scheduled = executable[0]
            queue.remove(scheduled)
            scheduled.scheduled_frame = frame_id
            remaining -= scheduled.chunk_mb
            if not any(t.part == scheduled.part and t.source_frame == scheduled.source_frame for t in queue):
                stale_age[scheduled.part] = 0

        actual_mb = HEAD_EXACT_MB_PER_FRAME + (scheduled.chunk_mb if scheduled else 0.0)
        overdue_now = [t for t in queue if frame_id > t.deadline_frame]
        scheduler_rows.append(
            {
                "frame_id": frame_id,
                "head_mb": HEAD_EXACT_MB_PER_FRAME,
                "scheduled_part": scheduled.part if scheduled else "",
                "scheduled_chunk_id": scheduled.chunk_id if scheduled else "",
                "scheduled_chunk_mb": scheduled.chunk_mb if scheduled else 0.0,
                "actual_mb": actual_mb,
                "queue_len_start": queue_len_start,
                "queue_len_end": len(queue),
                "created_tasks": created,
                "completed_tasks": 1 if scheduled else 0,
                "deadline_misses": len(overdue_now),
                "max_stale_age": max(stale_age.values()) if stale_age else 0,
            }
        )

    final_frame = int(trace_rows[-1]["frame_id"]) if trace_rows else 0
    for task in all_tasks:
        latency = None if task.scheduled_frame is None else task.scheduled_frame - task.source_frame
        overdue = None
        if task.scheduled_frame is not None:
            overdue = max(0, task.scheduled_frame - task.deadline_frame)
        task_row = asdict(task)
        task_row.update(
            {
                "latency_frames": "" if latency is None else latency,
                "deadline_overdue": "" if overdue is None else overdue,
                "pending_end": int(task.scheduled_frame is None),
                "end_overdue": max(0, final_frame - task.deadline_frame) if task.scheduled_frame is None else 0,
            }
        )
        task_rows.append(task_row)

    weights = [float(r["actual_mb"]) for r in scheduler_rows]
    latencies = [int(r["latency_frames"]) for r in task_rows if r["latency_frames"] != ""]
    overdue_values = [
        int(r["deadline_overdue"]) for r in task_rows if r["deadline_overdue"] != ""
    ] + [int(r["end_overdue"]) for r in task_rows if int(r["pending_end"])]
    summary = {
        "method": "cache_aggressive_15mb_scheduled_trace",
        "frames": len(scheduler_rows),
        "budget_mb_per_frame": MAX_BUDGET_MB_PER_FRAME,
        "head_exact_mb_per_frame": HEAD_EXACT_MB_PER_FRAME,
        "dynamic_budget_mb_per_frame": DYNAMIC_BUDGET_MB_PER_FRAME,
        "max_actual_mb_per_frame": max(weights) if weights else 0.0,
        "avg_actual_mb_per_frame": mean(weights) if weights else 0.0,
        "p95_actual_mb_per_frame": percentile(weights, 95),
        "max_reduction_vs_88mb": BASELINE_MB_PER_FRAME / max(weights) if weights else 0.0,
        "avg_reduction_vs_88mb": BASELINE_MB_PER_FRAME / mean(weights) if weights else 0.0,
        "queue_max_len": max([int(r["queue_len_end"]) for r in scheduler_rows], default=0),
        "queue_avg_len": mean([int(r["queue_len_end"]) for r in scheduler_rows]) if scheduler_rows else 0.0,
        "tasks_created": len(all_tasks),
        "tasks_completed": sum(1 for t in all_tasks if t.scheduled_frame is not None),
        "tasks_pending_end": sum(1 for t in all_tasks if t.scheduled_frame is None),
        "avg_task_latency": mean(latencies) if latencies else 0.0,
        "max_task_latency": max(latencies) if latencies else 0,
        "deadline_miss_count": sum(1 for v in overdue_values if v > 0),
        "max_deadline_overdue": max(overdue_values) if overdue_values else 0,
        "fallback_part_count": sum(int(r["created_tasks"]) for r in scheduler_rows),
        "stale_age_avg": mean([int(r["max_stale_age"]) for r in scheduler_rows]) if scheduler_rows else 0.0,
        "stale_age_max": max([int(r["max_stale_age"]) for r in scheduler_rows], default=0),
    }
    return {"scheduler_rows": scheduler_rows, "task_rows": task_rows, "summary": [summary]}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--input_trace", required=True)
    parser.add_argument("--out_dir", required=True)
    args = parser.parse_args()

    out_dir = Path(args.out_dir)
    rows = read_csv(Path(args.input_trace))
    result = simulate(rows)
    write_csv(out_dir / "results" / "scheduler_trace.csv", result["scheduler_rows"])
    write_csv(out_dir / "results" / "task_trace.csv", result["task_rows"])
    write_csv(out_dir / "results" / "scheduler_summary.csv", result["summary"])
    (out_dir / "results").mkdir(parents=True, exist_ok=True)
    with (out_dir / "results" / "scheduler_summary.json").open("w", encoding="utf-8") as f:
        json.dump(result["summary"][0], f, ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main()

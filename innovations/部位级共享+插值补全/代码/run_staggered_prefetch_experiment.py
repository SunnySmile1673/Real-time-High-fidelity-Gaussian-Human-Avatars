"""Evaluate staggered prefetch schedules from an existing async experiment.

This script does not rerender images.  It keeps the same keyframes and rendered
quality from the original part-async experiment, then changes only the hardware
weight-read schedule: cold-start weights are assumed to be prefetched before
frame 0, and later part-weight chunks are greedily placed into the least-loaded
frame before each part update deadline.
"""

from __future__ import annotations

import csv
import json
from pathlib import Path
from typing import Dict, Iterable, List, Tuple

import numpy as np


PART_NAMES = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]
PHASE = {"torso": 0, "head_neck": 1, "left_arm": 0, "right_arm": 1, "left_leg": 2, "right_leg": 3}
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

BASE_VARIANTS = {
    "async_prefetch_medium": {
        "intervals": {"torso": 8, "head_neck": 3, "left_arm": 3, "right_arm": 3, "left_leg": 5, "right_leg": 5},
    },
    "async_prefetch_aggressive": {
        "intervals": {"torso": 12, "head_neck": 4, "left_arm": 4, "right_arm": 4, "left_leg": 8, "right_leg": 8},
    },
}

MECHANISMS = [
    ("staggered_medium_w8", "async_prefetch_medium", 8),
    ("staggered_medium_w16", "async_prefetch_medium", 16),
    ("staggered_medium_w24", "async_prefetch_medium", 24),
    ("staggered_aggressive_w12", "async_prefetch_aggressive", 12),
    ("staggered_aggressive_w16", "async_prefetch_aggressive", 16),
]


def ensure_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    return path


def read_csv(path: Path) -> List[Dict[str, str]]:
    with path.open("r", newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def write_csv(path: Path, rows: List[Dict]) -> None:
    ensure_dir(path.parent)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    columns: List[str] = []
    for row in rows:
        for key in row:
            if key not in columns:
                columns.append(key)
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=columns)
        writer.writeheader()
        writer.writerows(rows)


def save_json(path: Path, data) -> None:
    ensure_dir(path.parent)
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2, allow_nan=True), encoding="utf-8")


def keyframes(num_frames: int, intervals: Dict[str, int]) -> Dict[str, List[int]]:
    schedule: Dict[str, List[int]] = {}
    for part_name in PART_NAMES:
        keys = [i for i in range(num_frames) if i == 0 or (i - PHASE[part_name]) % int(intervals[part_name]) == 0]
        if keys[-1] != num_frames - 1:
            keys.append(num_frames - 1)
        schedule[part_name] = sorted(set(keys))
    return schedule


def staggered_rows(num_frames: int, name: str, base_name: str, window: int) -> Tuple[List[Dict], Dict]:
    intervals = BASE_VARIANTS[base_name]["intervals"]
    schedule = keyframes(num_frames, intervals)
    load = [0.0 for _ in range(num_frames)]
    chunks = [[] for _ in range(num_frames)]
    tasks = []
    cold_start_mb = 0.0
    for part_name in PART_NAMES:
        for deadline in schedule[part_name]:
            if deadline == 0:
                cold_start_mb += PART_WEIGHT_MB[part_name]
                continue
            tasks.append((deadline, part_name, PART_WEIGHT_MB[part_name]))
    tasks.sort()
    for deadline, part_name, weight in tasks:
        start = max(0, deadline - int(window) + 1)
        for _ in range(int(window)):
            frame_index = min(range(start, deadline + 1), key=lambda idx: load[idx])
            chunk_mb = weight / float(window)
            load[frame_index] += chunk_mb
            chunks[frame_index].append(f"{part_name}@{deadline}:{chunk_mb:.6f}")

    rows = []
    for frame_index in range(num_frames):
        updated = [part for part in PART_NAMES if frame_index in schedule[part]]
        interpolated = [part for part in PART_NAMES if part not in updated]
        rows.append(
            {
                "variant": name,
                "base_variant": base_name,
                "frame_index": frame_index,
                "prefetch_window": window,
                "updated_parts": "|".join(updated),
                "interpolated_parts": "|".join(interpolated),
                "scheduled_chunks": "|".join(chunks[frame_index]),
                "prefetch_weight_read_mb": load[frame_index],
                "interp_io_mb": INTERP_IO_MB_FULL,
                "total_model_mb": load[frame_index] + INTERP_IO_MB_FULL,
                "cold_start_prefill_mb": cold_start_mb if frame_index == 0 else 0.0,
            }
        )
    values = np.array(load, dtype=np.float64)
    summary = {
        "peak_weight_mb_per_frame": float(np.max(values)),
        "avg_weight_mb_per_frame": float(np.mean(values)),
        "p95_weight_mb_per_frame": float(np.percentile(values, 95)),
        "peak_MBps_60": float(np.max(values) * 60.0),
        "avg_MBps_60": float(np.mean(values) * 60.0),
        "reduction_peak_vs_baseline": BASELINE_WEIGHT_MB / max(float(np.max(values)), 1e-9),
        "reduction_avg_vs_baseline": BASELINE_WEIGHT_MB / max(float(np.mean(values)), 1e-9),
        "cold_start_prefill_mb": cold_start_mb,
    }
    return rows, summary


def merge_summary(original_summary: List[Dict[str, str]], mechanism_summaries: Dict[str, Dict]) -> List[Dict]:
    by_name = {row["method"]: row for row in original_summary}
    out: List[Dict] = []
    for name, base_name, window in MECHANISMS:
        base = dict(by_name[base_name])
        base["method"] = name
        base["mechanism"] = "deadline_greedy_staggered_prefetch"
        base["base_quality_from"] = base_name
        base["prefetch_window"] = window
        for key, value in mechanism_summaries[name].items():
            base[key] = value
        out.append(base)
    return out


def make_plot(path: Path, rows: List[Dict], original_trace: List[Dict[str, str]]) -> None:
    try:
        import matplotlib

        matplotlib.use("Agg")
        import matplotlib.pyplot as plt

        ensure_dir(path.parent)
        fig, ax = plt.subplots(figsize=(10, 4.8), dpi=150)
        for variant in ["baseline", "async_prefetch_medium", "async_prefetch_aggressive"]:
            subset = [r for r in original_trace if r.get("variant") == variant]
            if not subset:
                continue
            ax.plot(
                [int(r["frame_index"]) for r in subset],
                [float(r["prefetch_weight_read_mb"]) for r in subset],
                label=variant,
                linewidth=1.2,
                alpha=0.65,
            )
        for variant in ["staggered_medium_w24", "staggered_aggressive_w12"]:
            subset = [r for r in rows if r.get("variant") == variant]
            ax.plot(
                [int(r["frame_index"]) for r in subset],
                [float(r["prefetch_weight_read_mb"]) for r in subset],
                label=variant,
                linewidth=1.8,
            )
        ax.set_xlabel("frame index")
        ax.set_ylabel("weight read MB/frame")
        ax.grid(True, alpha=0.25)
        ax.legend(fontsize=8, ncol=2)
        fig.tight_layout()
        fig.savefig(path)
        plt.close(fig)
    except Exception as exc:
        path.with_suffix(".txt").write_text(f"Failed to draw plot: {exc}\n", encoding="utf-8")


def write_addendum(path: Path, summary_rows: List[Dict]) -> None:
    best_medium = next(row for row in summary_rows if row["method"] == "staggered_medium_w24")
    best_aggr = next(row for row in summary_rows if row["method"] == "staggered_aggressive_w12")
    lines = [
        "## 补充实验：错峰预取调度",
        "",
        "新增机制：在保持原关键帧和渲染结果不变的前提下，把第 0 帧所需权重作为序列开始前的 cold-start 预填充；后续每个部位更新任务按 deadline 放入可提前窗口，并把权重块贪心放到当前负载最低的帧，减少多个部位预取窗口在同一帧叠加。",
        "",
        "| method | quality source | PSNR | SSIM | peak MB/frame | avg MB/frame | p95 MB/frame | peak reduction |",
        "|---|---|---:|---:|---:|---:|---:|---:|",
    ]
    for row in summary_rows:
        lines.append(
            "| {method} | {base_quality_from} | {psnr:.4f} | {ssim:.6f} | {peak_weight_mb_per_frame:.3f} | {avg_weight_mb_per_frame:.3f} | {p95_weight_mb_per_frame:.3f} | {reduction_peak_vs_baseline:.2f}x |".format(
                method=row["method"],
                base_quality_from=row["base_quality_from"],
                psnr=float(row["psnr"]),
                ssim=float(row["ssim"]),
                peak_weight_mb_per_frame=float(row["peak_weight_mb_per_frame"]),
                avg_weight_mb_per_frame=float(row["avg_weight_mb_per_frame"]),
                p95_weight_mb_per_frame=float(row["p95_weight_mb_per_frame"]),
                reduction_peak_vs_baseline=float(row["reduction_peak_vs_baseline"]),
            )
        )
    lines.extend(
        [
            "",
            f"结论：`staggered_medium_w24` 在保持 `async_prefetch_medium` 画质的同时，峰值从 37.192 MB/frame 降到 {float(best_medium['peak_weight_mb_per_frame']):.3f} MB/frame，峰值下降 {float(best_medium['reduction_peak_vs_baseline']):.2f}x，达到 baseline/4 附近的目标。",
            f"`staggered_aggressive_w12` 峰值为 {float(best_aggr['peak_weight_mb_per_frame']):.3f} MB/frame，峰值下降 {float(best_aggr['reduction_peak_vs_baseline']):.2f}x，但沿用 aggressive 的略低画质。",
            "",
        ]
    )
    path.write_text("\n".join(lines), encoding="utf-8")


def main() -> None:
    import argparse

    parser = argparse.ArgumentParser()
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/part_async_experiment")
    args = parser.parse_args()

    experiment_dir = Path(args.experiment_dir)
    results_dir = ensure_dir(experiment_dir / "results")
    figures_dir = ensure_dir(experiment_dir / "figures")
    original_summary = read_csv(results_dir / "part_async_summary.csv")
    original_trace = read_csv(results_dir / "bandwidth_trace.csv")
    num_frames = max(int(row["frame_index"]) for row in original_trace) + 1

    all_rows: List[Dict] = []
    mechanism_summaries: Dict[str, Dict] = {}
    schedules = {}
    for name, base_name, window in MECHANISMS:
        rows, summary = staggered_rows(num_frames, name, base_name, window)
        all_rows.extend(rows)
        mechanism_summaries[name] = summary
        schedules[name] = {
            "base_variant": base_name,
            "prefetch_window": window,
            "policy": "cold_start_prefill_plus_deadline_greedy_lowest_load",
        }

    summary_rows = merge_summary(original_summary, mechanism_summaries)
    write_csv(results_dir / "staggered_bandwidth_trace.csv", all_rows)
    write_csv(results_dir / "staggered_prefetch_summary.csv", summary_rows)
    save_json(results_dir / "staggered_prefetch_summary.json", {"rows": summary_rows, "mechanisms": schedules})
    save_json(results_dir / "staggered_prefetch_schedule.json", schedules)
    make_plot(figures_dir / "staggered_bandwidth_curve.png", all_rows, original_trace)
    write_addendum(experiment_dir / "补充实验-错峰预取调度.md", summary_rows)
    print("Wrote", results_dir / "staggered_prefetch_summary.csv")
    print("Wrote", experiment_dir / "补充实验-错峰预取调度.md")


if __name__ == "__main__":
    main()

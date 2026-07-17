from __future__ import annotations

import argparse
import csv
from pathlib import Path


def read_csv(path: Path):
    with path.open("r", encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--experiment_dir", required=True)
    args = parser.parse_args()
    root = Path(args.experiment_dir)
    trace = read_csv(root / "results" / "cache_trace_cache_aggressive_15mb_scheduled.csv")
    sim_trace = root / "results" / "scheduler_trace.csv"
    sim = read_csv(sim_trace) if sim_trace.exists() else []
    (root / "figures").mkdir(parents=True, exist_ok=True)

    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    frames = [int(r["frame_id"]) for r in trace]
    actual = [float(r["actual_mb"]) for r in trace]
    plt.figure(figsize=(9, 4.6))
    plt.plot(frames, actual, label="render scheduled actual MB/frame", linewidth=2)
    if sim:
        sim_frames = [int(r["frame_id"]) for r in sim]
        sim_actual = [float(r["actual_mb"]) for r in sim]
        plt.plot(sim_frames, sim_actual, label="trace-level scheduled actual MB/frame", linewidth=1.5, alpha=0.8)
    plt.axhline(15.0, color="red", linestyle="--", label="15 MB budget")
    plt.axhline(88.2024, color="gray", linestyle=":", label="88.20 MB baseline")
    plt.xlabel("Frame")
    plt.ylabel("L4/L5 weight read (MB/frame)")
    plt.title("15MB Scheduled Bandwidth")
    plt.grid(True, alpha=0.25)
    plt.legend()
    plt.tight_layout()
    plt.savefig(root / "figures" / "bandwidth_curve.png", dpi=180)
    plt.close()

    queue = [int(r["queue_len_end"]) for r in trace]
    misses = [int(r["deadline_misses"]) for r in trace]
    plt.figure(figsize=(9, 4.6))
    plt.plot(frames, queue, label="render queue length", linewidth=2)
    plt.plot(frames, misses, label="deadline misses in frame", linewidth=1.5)
    plt.xlabel("Frame")
    plt.ylabel("Count")
    plt.title("15MB Scheduler Queue")
    plt.grid(True, alpha=0.25)
    plt.legend()
    plt.tight_layout()
    plt.savefig(root / "figures" / "queue_curve.png", dpi=180)
    plt.close()


if __name__ == "__main__":
    main()

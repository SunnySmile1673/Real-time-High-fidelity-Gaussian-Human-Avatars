from __future__ import annotations

import argparse
import json
import re
import shutil
from pathlib import Path

import pandas as pd


BASELINE_MB = 88.2024
BUDGET_MB = 15.0


def read_csv(path: Path) -> pd.DataFrame:
    if not path.exists():
        return pd.DataFrame()
    return pd.read_csv(path)


def write_csv(df: pd.DataFrame, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    df.to_csv(path, index=False, encoding="utf-8-sig")


def flatten_json(prefix: str, obj: object) -> dict[str, object]:
    if isinstance(obj, dict):
        out: dict[str, object] = {}
        for key, value in obj.items():
            child = flatten_json(f"{prefix}{key}_", value)
            out.update(child)
        return out
    if isinstance(obj, list):
        return {prefix[:-1]: json.dumps(obj, ensure_ascii=False)}
    return {prefix[:-1]: obj}


def parse_report_table(report_path: Path) -> pd.DataFrame:
    if not report_path.exists():
        return pd.DataFrame()
    text = report_path.read_text(encoding="utf-8", errors="ignore")
    rows = []
    for line in text.splitlines():
        line = line.strip()
        if not re.match(r"^\|\s*(baseline|cache_aggressive)", line):
            continue
        parts = [p.strip() for p in line.strip("|").split("|")]
        if len(parts) != 10:
            continue
        rows.append(
            {
                "method": parts[0],
                "psnr": float(parts[1]),
                "ssim": float(parts[2]),
                "avg_weight_mb_per_frame": float(parts[3]),
                "peak_weight_mb_per_frame": float(parts[4]),
                "p95_weight_mb_per_frame": float(parts[5]),
                "avg_reduction_vs_baseline": float(parts[6]),
                "peak_reduction_vs_baseline": float(parts[7]),
                "fps": float(parts[8]),
                "estimated_sram_kb": float(parts[9]),
            }
        )
    return pd.DataFrame(rows)


def build_tables(root: Path, out_dir: Path) -> dict[str, pd.DataFrame]:
    results = root / "results"
    render_dir = root / "renders" / "cache_aggressive_15mb_scheduled"

    summary = read_csv(results / "summary.csv")
    scheduler_summary = read_csv(results / "scheduler_summary.csv")
    per_image = read_csv(results / "per_image_metrics_cache_aggressive_15mb_scheduled.csv")
    per_bandwidth = read_csv(results / "per_frame_bandwidth_cache_aggressive_15mb_scheduled.csv")
    cache_trace = read_csv(results / "cache_trace_cache_aggressive_15mb_scheduled.csv")
    scheduler_trace = read_csv(results / "scheduler_trace.csv")
    task_trace = read_csv(results / "task_trace.csv")
    task_trace_render = read_csv(results / "task_trace_render.csv")
    report_summary = parse_report_table(root / "实验报告-体段缓存-15mb带宽-aggressive.md")

    if not per_image.empty:
        per_image["frame_id"] = per_image["frame"].astype(str).str.extract(r"(\d+)").astype(int)
    if not per_bandwidth.empty:
        per_bandwidth["frame_id"] = per_bandwidth["frame_id"].astype(int)
    if not cache_trace.empty:
        cache_trace["frame_id"] = cache_trace["frame_id"].astype(int)
    if not scheduler_trace.empty:
        scheduler_trace["frame_id"] = scheduler_trace["frame_id"].astype(int)

    frame_detail = cache_trace.copy()
    if not per_image.empty:
        frame_detail = frame_detail.merge(
            per_image[["frame_id", "psnr", "ssim"]],
            on="frame_id",
            how="left",
        )
    if not scheduler_trace.empty:
        frame_detail = frame_detail.merge(
            scheduler_trace.add_prefix("sim_"),
            left_on="frame_id",
            right_on="sim_frame_id",
            how="left",
        )
        frame_detail = frame_detail.drop(columns=["sim_frame_id"], errors="ignore")

    part_cols = [c for c in frame_detail.columns if c.endswith("_hit")]
    part_rows = []
    for _, row in frame_detail.iterrows():
        for hit_col in part_cols:
            part = hit_col.removesuffix("_hit")
            part_rows.append(
                {
                    "frame_id": int(row["frame_id"]),
                    "part": part,
                    "hit": row.get(f"{part}_hit"),
                    "reason": row.get(f"{part}_reason"),
                    "distance": row.get(f"{part}_distance"),
                }
            )
    part_state = pd.DataFrame(part_rows)

    json_rows = []
    for path in sorted(results.glob("*.json")) + sorted(render_dir.glob("*.json")):
        data = json.loads(path.read_text(encoding="utf-8"))
        row = {"source_file": str(path.relative_to(root))}
        row.update(flatten_json("", data))
        json_rows.append(row)
    json_summary = pd.DataFrame(json_rows)

    outputs = {
        "summary_primary": summary,
        "summary_report_all_methods": report_summary,
        "summary_scheduler": scheduler_summary,
        "frame_detail": frame_detail,
        "per_image_metrics": per_image,
        "per_frame_bandwidth": per_bandwidth,
        "cache_trace": cache_trace,
        "scheduler_trace": scheduler_trace,
        "part_state_long": part_state,
        "task_trace_simulation": task_trace,
        "task_trace_render": task_trace_render,
        "json_summary_flat": json_summary,
    }

    for name, df in outputs.items():
        if not df.empty:
            write_csv(df, out_dir / "csv" / f"{name}.csv")
    return outputs


def setup_matplotlib():
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    plt.rcParams.update(
        {
            "font.family": "DejaVu Sans",
            "font.size": 8.5,
            "axes.titlesize": 9.5,
            "axes.labelsize": 8.5,
            "xtick.labelsize": 7.5,
            "ytick.labelsize": 7.5,
            "legend.fontsize": 7.5,
            "axes.linewidth": 0.8,
            "grid.linewidth": 0.45,
            "lines.linewidth": 1.7,
            "pdf.fonttype": 42,
            "ps.fonttype": 42,
            "svg.fonttype": "none",
        }
    )
    return plt


def save_figure(fig, out_base: Path) -> None:
    out_base.parent.mkdir(parents=True, exist_ok=True)
    for ext in ("svg", "pdf", "png"):
        fig.savefig(out_base.with_suffix(f".{ext}"), dpi=300, bbox_inches="tight")


def make_figures(root: Path, out_dir: Path, tables: dict[str, pd.DataFrame]) -> None:
    plt = setup_matplotlib()
    fig_dir = out_dir / "figures_paper_style"
    blue = "#2f5f9f"
    cyan = "#4aa3a2"
    green = "#4f8a5b"
    orange = "#c86b31"
    red = "#b23a48"
    slate = "#2d3748"
    gray = "#718096"

    frame = tables.get("frame_detail", pd.DataFrame())
    if not frame.empty:
        x = frame["frame_id"]
        fig, ax = plt.subplots(figsize=(6.8, 2.7))
        ax.plot(x, frame["actual_mb"], color=blue, label="scheduled render")
        if "sim_actual_mb" in frame:
            ax.plot(x, frame["sim_actual_mb"], color=cyan, alpha=0.85, label="trace simulation")
        ax.axhline(BUDGET_MB, color=red, linestyle="--", linewidth=1.0, label="15 MB budget")
        ax.axhline(BASELINE_MB, color=gray, linestyle=":", linewidth=1.0, label="88.20 MB baseline")
        ax.fill_between(x, 0, BUDGET_MB, color="#dbeafe", alpha=0.18, linewidth=0)
        ax.set_title("Per-frame L4/L5 Weight Traffic")
        ax.set_xlabel("Frame")
        ax.set_ylabel("MB / frame")
        ax.grid(True, axis="y", alpha=0.32)
        ax.spines[["top", "right"]].set_visible(False)
        ax.legend(ncol=2, frameon=False, loc="upper right")
        save_figure(fig, fig_dir / "fig01_bandwidth_budget")
        plt.close(fig)

        fig, ax1 = plt.subplots(figsize=(6.8, 2.7))
        ax1.plot(x, frame["queue_len_end"], color=blue, label="queue length")
        ax1.set_xlabel("Frame")
        ax1.set_ylabel("Queue length")
        ax1.grid(True, axis="y", alpha=0.32)
        ax2 = ax1.twinx()
        ax2.bar(x, frame["deadline_misses"], color=orange, width=0.75, alpha=0.45, label="deadline misses")
        ax2.set_ylabel("Misses / frame")
        ax1.set_title("Scheduler Backlog and Deadline Pressure")
        ax1.spines["top"].set_visible(False)
        ax2.spines["top"].set_visible(False)
        h1, l1 = ax1.get_legend_handles_labels()
        h2, l2 = ax2.get_legend_handles_labels()
        ax1.legend(h1 + h2, l1 + l2, frameon=False, loc="upper right")
        save_figure(fig, fig_dir / "fig02_scheduler_pressure")
        plt.close(fig)

        if {"psnr", "ssim"}.issubset(frame.columns):
            fig, axes = plt.subplots(2, 1, figsize=(6.8, 3.7), sharex=True)
            axes[0].plot(x, frame["psnr"], color=green, label="PSNR")
            axes[0].axhline(29.554220, color=gray, linestyle=":", linewidth=1.0, label="baseline avg")
            axes[0].set_ylabel("PSNR (dB)")
            axes[0].legend(frameon=False, loc="lower right")
            axes[1].plot(x, frame["ssim"], color=blue, label="SSIM")
            axes[1].axhline(0.980039, color=gray, linestyle=":", linewidth=1.0, label="baseline avg")
            axes[1].set_xlabel("Frame")
            axes[1].set_ylabel("SSIM")
            axes[1].legend(frameon=False, loc="lower right")
            for ax in axes:
                ax.grid(True, axis="y", alpha=0.32)
                ax.spines[["top", "right"]].set_visible(False)
            fig.suptitle("Frame-level Reconstruction Quality", y=0.995, fontsize=9.5)
            save_figure(fig, fig_dir / "fig03_quality_trace")
            plt.close(fig)

    summary_all = tables.get("summary_report_all_methods", pd.DataFrame())
    if not summary_all.empty:
        methods = summary_all["method"].tolist()
        labels = ["baseline", "cache", "15MB sched"][: len(methods)]
        fig, axes = plt.subplots(1, 3, figsize=(7.1, 2.45))
        axes[0].bar(labels, summary_all["avg_weight_mb_per_frame"], color=[gray, cyan, blue])
        axes[0].set_ylabel("MB / frame")
        axes[0].set_title("Avg Traffic")
        axes[1].bar(labels, summary_all["peak_weight_mb_per_frame"], color=[gray, cyan, blue])
        axes[1].axhline(BUDGET_MB, color=red, linestyle="--", linewidth=1)
        axes[1].set_title("Peak Traffic")
        axes[2].bar(labels, summary_all["psnr"], color=[gray, cyan, blue])
        axes[2].set_title("PSNR")
        axes[2].set_ylabel("dB")
        for ax in axes:
            ax.grid(True, axis="y", alpha=0.28)
            ax.spines[["top", "right"]].set_visible(False)
            ax.tick_params(axis="x", rotation=18)
        fig.suptitle("Method-level Tradeoff Summary", y=1.02, fontsize=9.5)
        save_figure(fig, fig_dir / "fig04_method_tradeoff")
        plt.close(fig)

    tasks = tables.get("task_trace_render", pd.DataFrame())
    if not tasks.empty:
        fig, ax = plt.subplots(figsize=(6.4, 2.75))
        order = list(dict.fromkeys(tasks["part"].tolist()))
        data = [tasks.loc[tasks["part"] == part, "latency_frames"].dropna() for part in order]
        ax.boxplot(
            data,
            labels=order,
            patch_artist=True,
            medianprops={"color": slate, "linewidth": 1.2},
            boxprops={"facecolor": "#dbeafe", "edgecolor": blue, "linewidth": 1.0},
            whiskerprops={"color": blue},
            capprops={"color": blue},
            flierprops={"marker": "o", "markersize": 2.5, "markerfacecolor": orange, "markeredgecolor": orange},
        )
        ax.set_title("Scheduled Chunk Latency by Body Part")
        ax.set_xlabel("Body part")
        ax.set_ylabel("Latency (frames)")
        ax.grid(True, axis="y", alpha=0.32)
        ax.spines[["top", "right"]].set_visible(False)
        ax.tick_params(axis="x", rotation=18)
        save_figure(fig, fig_dir / "fig05_task_latency")
        plt.close(fig)

    part_state = tables.get("part_state_long", pd.DataFrame())
    if not part_state.empty:
        pivot = part_state.pivot(index="part", columns="frame_id", values="hit").fillna(0).astype(float)
        fig, ax = plt.subplots(figsize=(7.0, 2.35))
        ax.imshow(pivot.values, aspect="auto", cmap="YlGnBu", vmin=0, vmax=1)
        ax.set_title("Cache Hit State Timeline")
        ax.set_xlabel("Frame")
        ax.set_ylabel("Body part")
        ax.set_yticks(range(len(pivot.index)))
        ax.set_yticklabels(pivot.index)
        ax.spines[["top", "right", "left", "bottom"]].set_visible(False)
        save_figure(fig, fig_dir / "fig06_cache_hit_timeline")
        plt.close(fig)

    make_contact_sheet(root, fig_dir)


def make_contact_sheet(root: Path, fig_dir: Path) -> None:
    from PIL import Image, ImageDraw, ImageFont

    source = root / "figures"
    files = sorted(source.glob("comparison_*.png"))
    if not files:
        return
    images = [Image.open(path).convert("RGB") for path in files]
    thumb_w = 480
    thumb_h = int(images[0].height * thumb_w / images[0].width)
    label_h = 34
    pad = 14
    cols = 2
    rows = (len(images) + cols - 1) // cols
    canvas = Image.new("RGB", (cols * thumb_w + (cols + 1) * pad, rows * (thumb_h + label_h) + (rows + 1) * pad), "white")
    draw = ImageDraw.Draw(canvas)
    font = ImageFont.load_default()
    for idx, (path, image) in enumerate(zip(files, images)):
        row, col = divmod(idx, cols)
        x = pad + col * (thumb_w + pad)
        y = pad + row * (thumb_h + label_h + pad)
        thumb = image.resize((thumb_w, thumb_h), Image.Resampling.LANCZOS)
        canvas.paste(thumb, (x, y + label_h))
        draw.text((x, y + 8), path.stem.replace("comparison_", "frame "), fill=(45, 55, 72), font=font)
    fig_dir.mkdir(parents=True, exist_ok=True)
    canvas.save(fig_dir / "fig07_visual_comparison_contact_sheet.png")


def copy_originals(root: Path, out_dir: Path) -> None:
    original_dir = out_dir / "original_results_backup"
    original_dir.mkdir(parents=True, exist_ok=True)
    for path in sorted((root / "results").glob("*")):
        if path.is_file():
            shutil.copy2(path, original_dir / path.name)


def write_data_dictionary(out_dir: Path) -> None:
    rows = [
        ("summary_primary.csv", "Primary single-method summary exported by the experiment runner."),
        ("summary_report_all_methods.csv", "Method-level comparison parsed from the experiment report: baseline, unscheduled cache, and 15 MB scheduled cache."),
        ("summary_scheduler.csv", "Scheduler-only aggregate statistics, including queue length, latency, deadline, and stale-cache metrics."),
        ("frame_detail.csv", "Main per-frame wide table joining render cache trace, PSNR/SSIM, and scheduler simulation fields."),
        ("per_image_metrics.csv", "Per-frame reconstruction quality metrics from rendered images."),
        ("per_frame_bandwidth.csv", "Per-frame render bandwidth/cache/scheduler event table from the actual render path."),
        ("cache_trace.csv", "Original render cache trace with per-body-part hit/miss states and distances."),
        ("scheduler_trace.csv", "Scheduler simulation per-frame traffic, queue, and deadline trace."),
        ("part_state_long.csv", "Long-form cache hit table: one row per frame and body part."),
        ("task_trace_render.csv", "Actual render scheduler jobs/chunks with latency and deadline fields."),
        ("task_trace_simulation.csv", "Scheduler simulation tasks/chunks with latency and deadline fields."),
        ("json_summary_flat.csv", "Flattened JSON summaries and metadata for auditability."),
    ]
    df = pd.DataFrame(rows, columns=["file", "description"])
    write_csv(df, out_dir / "csv" / "data_dictionary.csv")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--experiment_dir", required=True)
    parser.add_argument("--output_dir", default=None)
    args = parser.parse_args()

    root = Path(args.experiment_dir)
    out_dir = Path(args.output_dir) if args.output_dir else root / "整理结果"
    out_dir.mkdir(parents=True, exist_ok=True)

    tables = build_tables(root, out_dir)
    make_figures(root, out_dir, tables)
    copy_originals(root, out_dir)
    write_data_dictionary(out_dir)

    manifest = {
        "experiment_dir": str(root),
        "output_dir": str(out_dir),
        "csv_files": sorted(str(p.relative_to(out_dir)) for p in (out_dir / "csv").glob("*.csv")),
        "figure_files": sorted(str(p.relative_to(out_dir)) for p in (out_dir / "figures_paper_style").glob("*")),
    }
    (out_dir / "manifest.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False), encoding="utf-8")
    print(json.dumps(manifest, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()

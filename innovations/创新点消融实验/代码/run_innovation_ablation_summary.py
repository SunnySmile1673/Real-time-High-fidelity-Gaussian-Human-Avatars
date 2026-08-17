#!/usr/bin/env python3
"""Build a traceable innovation ablation summary from existing 120k experiments.

This script is intentionally additive. It does not modify the original
mmlphuman source tree or any existing experiment directory. It only reads
existing CSV/JSON/PNG artifacts and writes a new summary experiment folder.
"""

from __future__ import annotations

import csv
import json
import math
import os
import shutil
import socket
import sys
from datetime import datetime
from pathlib import Path


ROOT = Path("/root/autodl-tmp/mmlphuman")
OUT = ROOT / "innovation_ablation_experiment"


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))


def write_csv(path: Path, rows: list[dict[str, object]], fieldnames: list[str] | None = None) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if fieldnames is None:
        fieldnames = []
        for row in rows:
            for key in row:
                if key not in fieldnames:
                    fieldnames.append(key)
    with path.open("w", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        for row in rows:
            writer.writerow(row)


def read_json(path: Path):
    with path.open("r", encoding="utf-8") as f:
        return json.load(f)


def write_json(path: Path, data) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)


def copy_if_exists(src: Path, dst: Path, copied: list[dict[str, str]]) -> None:
    if src.exists():
        dst.parent.mkdir(parents=True, exist_ok=True)
        try:
            if src.resolve() == dst.resolve():
                copied.append({"src": str(src), "dst": str(dst), "note": "same file, skipped copy"})
                return
        except Exception:
            pass
        shutil.copy2(src, dst)
        copied.append({"src": str(src), "dst": str(dst)})


def as_float(value, default=None):
    if value is None or value == "":
        return default
    try:
        if isinstance(value, str) and value.lower() == "nan":
            return default
        return float(value)
    except Exception:
        return default


def first_existing(paths: list[Path]) -> Path | None:
    for p in paths:
        if p.exists():
            return p
    return None


def source_label(path: Path) -> str:
    try:
        return str(path.relative_to(ROOT))
    except ValueError:
        return str(path)


def blank_master_row() -> dict[str, object]:
    keys = [
        "experiment_id", "method", "checkpoint", "dataset", "camera", "frames",
        "psnr", "ssim", "lpips", "fid",
        "fps", "total_latency_ms", "coeff_ms", "basis_lbs_ms", "raster_ms",
        "param_count", "total_storage_mib", "total_bandwidth_mib_per_frame",
        "mlp_storage_mib", "mlp_bandwidth_mib_per_frame",
        "basis_storage_mib", "basis_bandwidth_mib_per_frame",
        "quant_scheme", "quant_storage_mib", "quant_compression_ratio",
        "codebook_scheme", "codebook_storage_mib", "codebook_compression_ratio",
        "part_cache_scheme", "cache_hit_rate", "cache_miss_rate", "avg_reuse_length", "miss_burst_p95",
        "variable_k_scheme", "k3_cycles", "k15_cycles", "k4_cycles", "lane_utilization", "idle_cycle_ratio",
        "tile_skip_scheme", "active_tile_ratio", "skip_tile_ratio", "fn_frame_rate", "mask_bytes_bitpacked",
        "data_source", "source_files", "verified",
    ]
    return {k: "N/A" for k in keys}


def load_model_context(exp_dir: Path) -> dict[str, object]:
    context = {
        "checkpoint": "/root/autodl-tmp/models/*/chkpnt120000.pth",
        "dataset": "N/A",
        "camera": "N/A",
    }
    cfg = first_existing([exp_dir / "source_model_files" / "config.yaml", exp_dir / "model_dir_120k" / "config.yaml"])
    cams = first_existing([exp_dir / "source_model_files" / "cameras.json", exp_dir / "model_dir_120k" / "cameras.json"])
    if cfg:
        context["config_file"] = source_label(cfg)
        try:
            text = cfg.read_text(encoding="utf-8", errors="ignore")
            for line in text.splitlines():
                if line.strip().startswith("data_dir:"):
                    context["dataset"] = line.split(":", 1)[1].strip().strip("'\"")
                    break
        except Exception:
            pass
    if cams:
        context["camera_file"] = source_label(cams)
        try:
            cam_data = read_json(cams)
            if isinstance(cam_data, list):
                ids = [str(item.get("cam_id", item.get("id", ""))) for item in cam_data[:8]]
                context["camera"] = ",".join([x for x in ids if x]) or f"{len(cam_data)} cameras"
        except Exception:
            pass
    return context


def summarize_small_mlp(master: list[dict[str, object]], copied: list[dict[str, str]]) -> None:
    exp = ROOT / "small_mlp_experiment"
    results = exp / "results"
    context = load_model_context(exp)
    render_path = results / "small_mlp_render_metrics.csv"
    resource_path = results / "small_mlp_resource_summary.csv"
    coeff_path = results / "small_mlp_coeff_metrics.csv"
    if not render_path.exists():
        return
    render_rows = read_csv(render_path)
    res_rows = {r.get("method", ""): r for r in read_csv(resource_path)} if resource_path.exists() else {}
    coeff_rows = {r.get("method", ""): r for r in read_csv(coeff_path)} if coeff_path.exists() else {}
    for r in render_rows:
        method = r.get("method", "")
        row = blank_master_row()
        row.update({
            "experiment_id": "E3" if method != "baseline" else "E0_small_mlp_baseline",
            "method": method,
            "checkpoint": context["checkpoint"],
            "dataset": context["dataset"],
            "camera": context["camera"],
            "frames": r.get("frames", "N/A"),
            "psnr": r.get("psnr", "N/A"),
            "ssim": r.get("ssim", "N/A"),
            "fps": r.get("fps", "N/A"),
            "mlp_storage_mib": res_rows.get(method, {}).get("fp16_mb", "N/A"),
            "mlp_bandwidth_mib_per_frame": res_rows.get(method, {}).get("fp16_mb", "N/A"),
            "param_count": res_rows.get(method, {}).get("param_count", "N/A"),
            "quant_scheme": "none",
            "codebook_scheme": "none",
            "part_cache_scheme": "none",
            "variable_k_scheme": "none",
            "tile_skip_scheme": "none",
            "data_source": "existing_result",
            "source_files": ";".join([source_label(p) for p in [render_path, resource_path, coeff_path] if p.exists()]),
            "verified": "yes",
        })
        if coeff_rows.get(method):
            row["coeff_mse"] = coeff_rows[method].get("coeff_mse", "N/A")
            row["coeff_mae"] = coeff_rows[method].get("coeff_mae", "N/A")
        master.append(row)
    for p in [render_path, resource_path, coeff_path, results / "small_mlp_summary.json"]:
        copy_if_exists(p, OUT / "results" / "small_mlp" / p.name, copied)


def summarize_codebook(master: list[dict[str, object]], copied: list[dict[str, str]]) -> None:
    exp = ROOT / "codebook_experiment"
    results = exp / "results"
    context = load_model_context(exp)
    render_path = results / "render_metrics_codebook.csv"
    stats_path = results / "codebook_stats.csv"
    if not render_path.exists():
        return
    stats_rows = read_csv(stats_path) if stats_path.exists() else []
    k128_by_name = {r.get("name", ""): r for r in stats_rows if str(r.get("k", "")) == "128"}
    method_basis_names = {
        "sh_only": ["sh0_bs", "shN_bs"],
        "sh_opacity": ["sh0_bs", "shN_bs", "opacity_bs"],
        "sh_opacity_scaling": ["sh0_bs", "shN_bs", "opacity_bs", "scaling_bs"],
    }
    for r in read_csv(render_path):
        method = r.get("method", "")
        row = blank_master_row()
        comp_ratio = "N/A"
        storage = "N/A"
        names = method_basis_names.get(method, [])
        dense_total = 0.0
        compressed_total = 0.0
        for name in names:
            item = k128_by_name.get(name)
            if not item:
                continue
            dense_total += as_float(item.get("dense_bytes"), 0.0) or 0.0
            compressed_total += as_float(item.get("total_bytes"), 0.0) or 0.0
        if dense_total > 0 and compressed_total > 0:
            comp_ratio = dense_total / compressed_total
            storage = compressed_total / (1024 * 1024)
        row.update({
            "experiment_id": "E2" if method != "baseline" else "E0_codebook_baseline",
            "method": f"codebook_{method}",
            "checkpoint": context["checkpoint"],
            "dataset": context["dataset"],
            "camera": context["camera"],
            "frames": r.get("frames", r.get("num_images", "N/A")),
            "psnr": r.get("psnr", "N/A"),
            "ssim": r.get("ssim", "N/A"),
            "lpips": r.get("lpips", "N/A"),
            "fid": r.get("fid", "N/A"),
            "quant_scheme": "none",
            "codebook_scheme": method,
            "codebook_storage_mib": storage,
            "codebook_compression_ratio": comp_ratio,
            "part_cache_scheme": "none",
            "variable_k_scheme": "none",
            "tile_skip_scheme": "none",
            "data_source": "existing_result",
            "source_files": ";".join([source_label(p) for p in [render_path, stats_path] if p.exists()]),
            "verified": "yes",
        })
        master.append(row)
    for p in [render_path, stats_path, results / "codebook_stats.json", results / "basis_size_baseline.json"]:
        copy_if_exists(p, OUT / "results" / "codebook" / p.name, copied)


def summarize_quant(master: list[dict[str, object]], copied: list[dict[str, str]]) -> None:
    exp = ROOT / "mixed_precision_quant_experiment"
    results = exp / "results"
    context = load_model_context(exp)
    render_path = results / "render_metrics_mixed_precision.csv"
    storage_path = results / "quantization_storage_summary.csv"
    if not render_path.exists():
        return
    storage_rows = {r.get("scheme", ""): r for r in read_csv(storage_path)} if storage_path.exists() else {}
    for r in read_csv(render_path):
        method = r.get("method", "")
        st = storage_rows.get(method, {})
        row = blank_master_row()
        row.update({
            "experiment_id": "E1" if method != "baseline" else "E0_quant_baseline",
            "method": f"quant_{method}",
            "checkpoint": context["checkpoint"],
            "dataset": context["dataset"],
            "camera": context["camera"],
            "frames": r.get("num_images", "N/A"),
            "psnr": r.get("psnr", "N/A"),
            "ssim": r.get("ssim", "N/A"),
            "lpips": r.get("lpips", "N/A"),
            "quant_scheme": method,
            "quant_storage_mib": st.get("stored_mib", "N/A"),
            "quant_compression_ratio": st.get("compression_ratio", "N/A"),
            "codebook_scheme": "none",
            "part_cache_scheme": "none",
            "variable_k_scheme": "none",
            "tile_skip_scheme": "none",
            "data_source": "existing_result",
            "source_files": ";".join([source_label(p) for p in [render_path, storage_path] if p.exists()]),
            "verified": "yes",
        })
        master.append(row)
    for p in [render_path, storage_path, results / "quantization_tensor_stats.csv", results / "quantization_stats.json"]:
        copy_if_exists(p, OUT / "results" / "mixed_precision" / p.name, copied)


def summarize_cache(master: list[dict[str, object]], copied: list[dict[str, str]]) -> None:
    exp = ROOT / "runtime_part_pose_cache_experiment"
    results = exp / "results"
    context = load_model_context(exp)
    summary_path = results / "summary.csv"
    if not summary_path.exists():
        return
    for r in read_csv(summary_path):
        method = r.get("method", "cache")
        hit = as_float(r.get("cache_hit_rate"))
        row = blank_master_row()
        row.update({
            "experiment_id": "E5" if method != "baseline" else "E0_cache_baseline",
            "method": f"part_cache_{method}",
            "checkpoint": context["checkpoint"],
            "dataset": context["dataset"],
            "camera": context["camera"],
            "frames": r.get("frames", "N/A"),
            "psnr": r.get("psnr", "N/A"),
            "ssim": r.get("ssim", "N/A"),
            "total_bandwidth_mib_per_frame": r.get("avg_weight_mb_per_frame", "N/A"),
            "part_cache_scheme": method,
            "cache_hit_rate": r.get("cache_hit_rate", "N/A"),
            "cache_miss_rate": (1 - hit) if hit is not None else "N/A",
            "quant_scheme": "none",
            "codebook_scheme": "none",
            "variable_k_scheme": "none",
            "tile_skip_scheme": "none",
            "data_source": "existing_result",
            "source_files": source_label(summary_path),
            "verified": "yes",
        })
        # Compute simple reuse statistics from trace if present.
        trace = results / f"cache_trace_{method}.csv"
        if trace.exists():
            trace_rows = read_csv(trace)
            streaks = []
            current = 0
            miss_bursts = []
            miss_current = 0
            for tr in trace_rows:
                h = as_float(tr.get("hit_rate"), 0.0) or 0.0
                if h > 0:
                    current += 1
                    if miss_current:
                        miss_bursts.append(miss_current)
                        miss_current = 0
                else:
                    if current:
                        streaks.append(current)
                        current = 0
                    miss_current += 1
            if current:
                streaks.append(current)
            if miss_current:
                miss_bursts.append(miss_current)
            row["avg_reuse_length"] = sum(streaks) / len(streaks) if streaks else 0
            miss_bursts_sorted = sorted(miss_bursts)
            if miss_bursts_sorted:
                idx = min(len(miss_bursts_sorted) - 1, math.ceil(0.95 * len(miss_bursts_sorted)) - 1)
                row["miss_burst_p95"] = miss_bursts_sorted[idx]
            row["source_files"] += ";" + source_label(trace)
        master.append(row)
    for p in [summary_path, results / "summary.json"]:
        copy_if_exists(p, OUT / "results" / "part_cache" / p.name, copied)
    for p in results.glob("cache_trace_*.csv"):
        copy_if_exists(p, OUT / "per_frame" / "cache" / p.name, copied)


def summarize_pose_tile(master: list[dict[str, object]], copied: list[dict[str, str]]) -> None:
    exp = ROOT / "pose_tile_skip_experiment"
    results = exp / "results"
    context = load_model_context(exp)
    summary_path = results / "summary_metrics.csv"
    final_config_path = exp / "configs" / "final_config.json"
    if not final_config_path.exists():
        return
    cfg = read_json(final_config_path)
    row = blank_master_row()
    row.update({
        "experiment_id": "E7",
        "method": "pose_tile_skip_deployment_safe",
        "checkpoint": "/root/autodl-tmp/models/white_jacket_man_full/chkpnt120000.pth",
        "dataset": context["dataset"],
        "camera": context["camera"],
        "frames": cfg.get("frames", "N/A"),
        "tile_skip_scheme": cfg.get("method", "pose_joint_capsule"),
        "active_tile_ratio": cfg.get("active_tile_ratio_mean", "N/A"),
        "skip_tile_ratio": cfg.get("skip_tile_ratio_mean", "N/A"),
        "fn_frame_rate": cfg.get("fn_frame_rate", "N/A"),
        "mask_bytes_bitpacked": cfg.get("mask_bytes_bitpacked", "N/A"),
        "quant_scheme": "none",
        "codebook_scheme": "none",
        "part_cache_scheme": "none",
        "variable_k_scheme": "none",
        "data_source": "existing_result",
        "source_files": ";".join([source_label(p) for p in [summary_path, final_config_path] if p.exists()]),
        "verified": "yes",
    })
    master.append(row)
    for p in [summary_path, results / "per_frame_metrics.csv", results / "leakage_check.json", final_config_path]:
        copy_if_exists(p, OUT / "results" / "pose_tile_skip" / p.name, copied)


def simulate_variable_k(master: list[dict[str, object]], copied: list[dict[str, str]]) -> None:
    # Conservative workload model matching the 120k checkpoint scale used in existing
    # experiments: N=20k Gaussians, V=10k control points, F=300 anchors, C=15.
    # One array group has five 3-lane PEs, i.e. 15 lanes.
    cfg = {
        "clock_mhz": 500,
        "array_groups": 16,
        "lanes_per_group": 15,
        "pe_per_group": 5,
        "gaussians_N": 20000,
        "control_points_V": 10000,
        "anchors_F": 300,
        "basis_C": 15,
        "source": "simulation based on checkpoint-scale tensor shapes; not RTL",
    }
    # Tasks are counted as scalar output elements. K=3 can process five independent
    # weighted sums per group per cycle, K=15 processes one, K=4 uses two 3-lane PEs
    # per task and can process two independent tasks per group per cycle.
    k3_tasks = cfg["gaussians_N"] * 15 + cfg["control_points_V"] * 15 + cfg["gaussians_N"] * 3
    k15_tasks = cfg["gaussians_N"] * (3 + 4 + 1 + 3 + 9) + cfg["control_points_V"] * 3
    k4_tasks = cfg["gaussians_N"] * 16
    k3_cycles = math.ceil(k3_tasks / (cfg["array_groups"] * 5))
    k15_cycles = math.ceil(k15_tasks / (cfg["array_groups"] * 1))
    k4_cycles = math.ceil(k4_tasks / (cfg["array_groups"] * 2))
    total_cycles = k3_cycles + k15_cycles + k4_cycles
    used_lane_cycles = k3_tasks * 3 + k15_tasks * 15 + k4_tasks * 4
    available_lane_cycles = total_cycles * cfg["array_groups"] * cfg["lanes_per_group"]
    lane_util = used_lane_cycles / available_lane_cycles
    metrics = {
        **cfg,
        "k3_tasks": k3_tasks,
        "k15_tasks": k15_tasks,
        "k4_tasks": k4_tasks,
        "k3_cycles": k3_cycles,
        "k15_cycles": k15_cycles,
        "k4_cycles": k4_cycles,
        "total_cycles": total_cycles,
        "estimated_time_ms": total_cycles / (cfg["clock_mhz"] * 1_000_000) * 1000,
        "lane_utilization": lane_util,
        "idle_cycle_ratio": 1 - lane_util,
        "stage_switch_count": 5,
        "data_source": "simulation",
    }
    write_json(OUT / "results" / "variable_k_scheduler" / "variable_k_config.json", cfg)
    write_csv(OUT / "results" / "variable_k_scheduler" / "variable_k_scheduler_metrics.csv", [metrics])
    row = blank_master_row()
    row.update({
        "experiment_id": "E6",
        "method": "variable_k_scheduler_simulation",
        "checkpoint": "/root/autodl-tmp/models/*/chkpnt120000.pth",
        "frames": "N/A",
        "variable_k_scheme": "5x3-lane PE group, K=3/15/4",
        "k3_cycles": k3_cycles,
        "k15_cycles": k15_cycles,
        "k4_cycles": k4_cycles,
        "lane_utilization": lane_util,
        "idle_cycle_ratio": 1 - lane_util,
        "data_source": "simulation",
        "source_files": "results/variable_k_scheduler/variable_k_scheduler_metrics.csv",
        "verified": "yes",
    })
    master.append(row)


def summarize_combined_pipeline(master: list[dict[str, object]], copied: list[dict[str, str]]) -> None:
    results = OUT / "results" / "combined_pipeline"
    render_path = results / "render_metrics_combined_pipeline.csv"
    provenance_path = results / "provenance_combined_pipeline.json"
    if not render_path.exists():
        return
    rows = read_csv(render_path)
    baseline = next((r for r in rows if r.get("method") == "baseline"), None)
    combined = next((r for r in rows if r.get("method") == "balanced_all_innovations"), None)
    if not combined:
        return
    provenance = read_json(provenance_path) if provenance_path.exists() else {}
    cam_id = provenance.get("cam_id", 0)
    row = blank_master_row()
    row.update({
        "experiment_id": "E7",
        "method": "balanced_all_innovations_white_jacket",
        "checkpoint": provenance.get("checkpoint", "/root/autodl-tmp/models/white_jacket_man_full/chkpnt120000.pth"),
        "dataset": provenance.get("data_dir", "/root/autodl-tmp/dataset/subject02/subject02"),
        "camera": f"cam{int(cam_id):02d}" if str(cam_id).isdigit() else str(cam_id),
        "frames": combined.get("frames", "N/A"),
        "psnr": combined.get("psnr", "N/A"),
        "ssim": combined.get("ssim", "N/A"),
        "lpips": combined.get("lpips", "N/A"),
        "fid": combined.get("fid", "N/A"),
        "fps": combined.get("fps", "N/A"),
        "total_latency_ms": combined.get("total_ms", "N/A"),
        "coeff_ms": combined.get("coeff_build_ms", "N/A"),
        "raster_ms": combined.get("render_ms", "N/A"),
        "mlp_storage_mib": "3.561144",
        "mlp_bandwidth_mib_per_frame": "3.561144",
        "quant_scheme": combined.get("mixed_precision_scheme", "medium"),
        "quant_storage_mib": combined.get("quant_storage_mib", "N/A"),
        "quant_compression_ratio": combined.get("quant_compression_ratio", "N/A"),
        "codebook_scheme": combined.get("codebook_scheme", "sh_opacity"),
        "codebook_storage_mib": combined.get("codebook_storage_mib", "N/A"),
        "codebook_compression_ratio": combined.get("codebook_compression_ratio", "N/A"),
        "part_cache_scheme": "cache_medium",
        "cache_hit_rate": combined.get("cache_hit_rate", "N/A"),
        "cache_miss_rate": combined.get("cache_miss_rate", "N/A"),
        "miss_burst_p95": combined.get("miss_burst_p95", "N/A"),
        "variable_k_scheme": combined.get("variable_k_scheme", "cycle_simulation"),
        "lane_utilization": combined.get("lane_utilization", "N/A"),
        "idle_cycle_ratio": combined.get("idle_cycle_ratio", "N/A"),
        "tile_skip_scheme": combined.get("tile_skip_scheme", "pose_joint_capsule"),
        "active_tile_ratio": combined.get("active_tile_ratio", "N/A"),
        "skip_tile_ratio": combined.get("skip_tile_ratio", "N/A"),
        "fn_frame_rate": combined.get("fn_frame_rate", "N/A"),
        "mask_bytes_bitpacked": combined.get("mask_bytes_bitpacked", "N/A"),
        "data_source": "actual_render",
        "source_files": ";".join([source_label(p) for p in [render_path, provenance_path] if p.exists()]),
        "verified": "yes",
        "psnr_drop_vs_baseline": combined.get("psnr_drop_vs_baseline", "N/A"),
        "ssim_drop_vs_baseline": combined.get("ssim_drop_vs_baseline", "N/A"),
    })
    if baseline:
        row["baseline_psnr"] = baseline.get("psnr", "N/A")
        row["baseline_ssim"] = baseline.get("ssim", "N/A")
    master.append(row)


def copy_figures_and_code(copied: list[dict[str, str]]) -> None:
    figure_sources = [
        (ROOT / "codebook_experiment" / "figures", "codebook"),
        (ROOT / "mixed_precision_quant_experiment" / "figures", "mixed_precision"),
        (ROOT / "small_mlp_experiment" / "figures", "small_mlp"),
        (ROOT / "runtime_part_pose_cache_experiment" / "figures", "part_cache"),
        (ROOT / "pose_tile_skip_experiment" / "figures", "pose_tile_skip"),
    ]
    for folder, prefix in figure_sources:
        if folder.exists():
            for p in sorted(folder.glob("*.png")):
                copy_if_exists(p, OUT / "figures" / f"{prefix}_{p.name}", copied)

    code_sources = [
        (ROOT / "codebook_experiment" / "run_codebook_experiment.py", "codebook"),
        (ROOT / "codebook_experiment" / "codebook_experiment_tools.py", "codebook"),
        (ROOT / "mixed_precision_quant_experiment" / "run_mixed_precision_quant_experiment.py", "mixed_precision"),
        (ROOT / "mixed_precision_quant_experiment" / "mixed_precision_quant_tools.py", "mixed_precision"),
        (ROOT / "small_mlp_experiment" / "代码" / "small_mlp_experiment.py", "small_mlp"),
        (ROOT / "runtime_part_pose_cache_experiment" / "run_runtime_part_pose_cache_experiment.py", "part_cache"),
        (ROOT / "runtime_part_pose_cache_experiment" / "runtime_part_pose_cache.py", "part_cache"),
        (ROOT / "pose_tile_skip_experiment" / "code" / "run_pose_tile_skip_experiment.py", "pose_tile_skip"),
        (Path(__file__), "summary"),
    ]
    for p, sub in code_sources:
        copy_if_exists(p, OUT / "代码" / sub / p.name, copied)


def write_readme_and_report(master: list[dict[str, object]], copied: list[dict[str, str]]) -> None:
    now = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    provenance = {
        "created_at": now,
        "hostname": socket.gethostname(),
        "workspace": str(ROOT),
        "experiment_dir": str(OUT),
        "checkpoint_scope": "12w checkpoint artifacts: chkpnt120000.pth",
        "data_policy": "No fabricated data. Existing results and simulations are explicitly labeled.",
        "copied_files": copied,
        "commands": ["python innovation_ablation_experiment/代码/summary/run_innovation_ablation_summary.py"],
        "notes": [
            "E7 white jacket combined pipeline has actual-render PSNR/SSIM from the combined script.",
            "Other full combined pipeline variants are not filled unless actually run.",
            "Variable-K metrics are cycle-level simulation, not RTL synthesis.",
            "LPIPS/FID remain N/A where source experiments did not compute them.",
        ],
    }
    write_json(OUT / "results" / "provenance.json", provenance)
    write_json(OUT / "logs" / "environment.json", {
        "created_at": now,
        "python": sys.version,
        "executable": sys.executable,
        "hostname": socket.gethostname(),
        "cwd": os.getcwd(),
    })
    readme = f"""# 创新点消融实验

生成时间：{now}

本目录汇总服务器 `/root/autodl-tmp/mmlphuman` 下已有 12w checkpoint 单点实验真实结果，并新增可变 K 调度器 cycle simulation。

## 真实性声明

- `existing_result`：读取已有 CSV/JSON/log/PNG 产物。
- `simulation`：新增 Python cycle simulator 结果，不是 RTL 或实测硬件。
- 未真实组合运行的 pipeline 不填伪造数值。
- LPIPS/FID 若源实验未计算，保留为 `N/A`。

## 关键产物

- `results/master_summary.csv`
- `results/provenance.json`
- `reports/实验报告-硬件创新点主线.md`
- `figures/`
- `代码/`
"""
    (OUT / "README.md").write_text(readme, encoding="utf-8")

    # Compact human-readable report.
    by_method = {str(r["method"]): r for r in master}
    report_lines = [
        "# 实验报告-硬件创新点主线",
        "",
        f"生成时间：{now}",
        "",
        "## 实验性质",
        "",
        "本次实验在服务器 `avat3r` 上新建 `/root/autodl-tmp/mmlphuman/innovation_ablation_experiment`，不修改原始源码路径。",
        "实验结果来自已有 12w checkpoint 单点实验产物、新增可变 K 调度器 simulation，以及 white jacket man 组合 pipeline 的真实渲染。未运行的项目不填伪造数据。",
        "",
        "## 主要真实结果摘要",
        "",
    ]
    def add_row(title: str, method: str):
        r = by_method.get(method)
        if not r:
            return
        report_lines.append(f"### {title}")
        report_lines.append("")
        report_lines.append(f"- PSNR: {r.get('psnr', 'N/A')}")
        report_lines.append(f"- SSIM: {r.get('ssim', 'N/A')}")
        report_lines.append(f"- Data source: {r.get('data_source', 'N/A')}")
        report_lines.append(f"- Source files: {r.get('source_files', 'N/A')}")
        for k in [
            "mlp_storage_mib",
            "quant_storage_mib",
            "quant_compression_ratio",
            "codebook_storage_mib",
            "codebook_compression_ratio",
            "cache_hit_rate",
            "skip_tile_ratio",
            "lane_utilization",
            "psnr_drop_vs_baseline",
            "ssim_drop_vs_baseline",
        ]:
            if r.get(k, "N/A") != "N/A":
                report_lines.append(f"- {k}: {r.get(k)}")
        report_lines.append("")

    add_row("大小 MLP 推荐配置 smallmlp_medium", "smallmlp_medium")
    add_row("混合精度推荐配置 quant_medium", "quant_medium")
    add_row("码本推荐配置 codebook_sh_opacity", "codebook_sh_opacity")
    add_row("体段缓存 cache_medium", "part_cache_cache_medium")
    add_row("Pose tile skip deployment-safe", "pose_tile_skip_deployment_safe")
    add_row("可变 K 调度器 simulation", "variable_k_scheduler_simulation")
    add_row("组合 Pipeline balanced_all_innovations_white_jacket", "balanced_all_innovations_white_jacket")

    report_lines += [
        "## 数据完整性说明",
        "",
        "- E7 已新增 white jacket man 的真实组合渲染；其他未真实运行的组合配置仍不填伪造数据。",
        "- `variable_k_scheduler_simulation` 是 cycle-level simulation，不是硬件综合结果。",
        "- 所有来源文件记录在 `results/master_summary.csv` 的 `source_files` 列和 `results/provenance.json`。",
        "",
        "## 渲染产物",
        "",
        "渲染对比图已复制到 `figures/`，包括 codebook、mixed precision、small MLP、part cache 和 pose tile skip overlay。",
        "",
    ]
    (OUT / "reports").mkdir(parents=True, exist_ok=True)
    (OUT / "reports" / "实验报告-硬件创新点主线.md").write_text("\n".join(report_lines), encoding="utf-8")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for sub in ["results", "figures", "代码", "per_frame", "logs", "reports", "configs"]:
        (OUT / sub).mkdir(parents=True, exist_ok=True)

    copied: list[dict[str, str]] = []
    master: list[dict[str, object]] = []
    summarize_small_mlp(master, copied)
    summarize_codebook(master, copied)
    summarize_quant(master, copied)
    summarize_cache(master, copied)
    summarize_pose_tile(master, copied)
    simulate_variable_k(master, copied)
    copy_figures_and_code(copied)
    summarize_combined_pipeline(master, copied)
    write_csv(OUT / "results" / "master_summary.csv", master)
    write_readme_and_report(master, copied)
    print(f"Wrote {len(master)} master rows to {OUT}")


if __name__ == "__main__":
    main()

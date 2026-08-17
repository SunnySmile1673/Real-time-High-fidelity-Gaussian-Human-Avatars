from __future__ import annotations

import argparse
import csv
import json
import os
import shutil
import sys
import time
import types
from pathlib import Path
from typing import Dict, List

import numpy as np
from omegaconf import OmegaConf
import torch
from torch.utils.data import DataLoader
from tqdm import tqdm

try:
    import imageio.v3 as iio
except Exception:
    iio = None
    from PIL import Image

try:
    from skimage.metrics import structural_similarity
except Exception:
    structural_similarity = None

ROOT = Path(__file__).resolve().parents[1]
REPO = Path("/root/autodl-tmp/mmlphuman")
if str(REPO) not in sys.path:
    sys.path.insert(0, str(REPO))
if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))

# Reuse the private helper packages prepared by the earlier codebook experiment
# instead of changing the global server environment.  In practice this mainly
# provides ninja so gsplat can JIT-build its CUDA helpers.
PRIVATE_DEPS = REPO / "codebook_experiment" / "deps" / "python"
if PRIVATE_DEPS.exists() and str(PRIVATE_DEPS) not in sys.path:
    sys.path.insert(0, str(PRIVATE_DEPS))
PRIVATE_BIN = PRIVATE_DEPS / "bin"
if PRIVATE_BIN.exists():
    os.environ["PATH"] = str(PRIVATE_BIN) + os.pathsep + os.environ.get("PATH", "")
try:
    import ninja

    if Path(str(ninja.BIN_DIR)).exists():
        os.environ["PATH"] = str(ninja.BIN_DIR) + os.pathsep + os.environ.get("PATH", "")
except Exception:
    pass
os.environ.setdefault("TORCH_EXTENSIONS_DIR", "/root/autodl-tmp/mmlphuman/runtime_part_pose_cache_experiment/torch_extensions")

try:
    import pytorch3d  # noqa: F401
except Exception:
    pytorch3d_module = types.ModuleType("pytorch3d")
    ops_module = types.ModuleType("pytorch3d.ops")

    def _missing_knn_points(*args, **kwargs):
        raise ImportError("pytorch3d is required only for training/create_from_pcd, not this experiment")

    ops_module.knn_points = _missing_knn_points
    pytorch3d_module.ops = ops_module
    sys.modules["pytorch3d"] = pytorch3d_module
    sys.modules["pytorch3d.ops"] = ops_module

from scene.dataset import data_to_cam, get_dataset_type
from scene.net_vis import load_model
from utils.smpl_utils import init_smpl_pose

from runtime_part_pose_cache import (
    BASELINE_L4_L5_WEIGHT_MB,
    PART_NAMES,
    PRESETS,
    attach_runtime_part_pose_cache,
)


def ensure_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    return path


def save_json(path: Path, data) -> None:
    ensure_dir(path.parent)
    with path.open("w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)


def write_csv(path: Path, rows: List[Dict]) -> None:
    ensure_dir(path.parent)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    keys = []
    for row in rows:
        for key in row.keys():
            if key not in keys:
                keys.append(key)
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=keys)
        writer.writeheader()
        writer.writerows(rows)


def imwrite(file_path: Path, image: np.ndarray) -> None:
    ensure_dir(file_path.parent)
    if iio is not None:
        iio.imwrite(file_path, image)
    else:
        Image.fromarray(np.squeeze(image)).save(file_path)


def imread(file_path: Path) -> np.ndarray:
    if iio is not None:
        return iio.imread(file_path)
    return np.asarray(Image.open(file_path))


def make_short_test_config(source_config: Path, out_config: Path, num_frames: int, cam_id: int) -> None:
    text = source_config.read_text(encoding="utf-8")
    lines = text.splitlines()
    out = []
    in_test = False
    replaced_num = False
    replaced_cam = False
    skip_next_cam_item = False
    for line in lines:
        stripped = line.strip()
        if stripped == "test:":
            in_test = True
            out.append(line)
            continue
        if in_test and line and not line.startswith(" ") and not line.startswith("\t"):
            in_test = False
        if in_test and stripped.startswith("num_frame:"):
            out.append(f"  num_frame: {num_frames}")
            replaced_num = True
            continue
        if in_test and stripped.startswith("cam_ids:"):
            out.append("  cam_ids:")
            out.append(f"  - {cam_id}")
            replaced_cam = True
            skip_next_cam_item = True
            continue
        if skip_next_cam_item and in_test and stripped.startswith("-"):
            continue
        skip_next_cam_item = False
        out.append(line)
    if not replaced_num or not replaced_cam:
        out.append("")
        out.append("test:")
        out.append(f"  cam_ids:")
        out.append(f"  - {cam_id}")
        out.append(f"  num_frame: {num_frames}")
    out_config.write_text("\n".join(out) + "\n", encoding="utf-8")


def psnr(pred: np.ndarray, gt: np.ndarray) -> float:
    pred = pred.astype(np.float32) / 255.0
    gt = gt.astype(np.float32) / 255.0
    mse = float(np.mean((pred - gt) ** 2))
    if mse <= 1e-12:
        return 99.0
    return float(-10.0 * np.log10(mse))


def ssim(pred: np.ndarray, gt: np.ndarray) -> float:
    if structural_similarity is None:
        return float("nan")
    return float(structural_similarity(gt, pred, channel_axis=2, data_range=255))


def compute_metrics(render_dir: Path) -> List[Dict]:
    rows = []
    result_dir = render_dir / "result"
    gt_dir = render_dir / "gt"
    for result_path in sorted(result_dir.glob("*.png")):
        gt_path = gt_dir / result_path.name
        if not gt_path.exists():
            continue
        pred = imread(result_path)
        gt = imread(gt_path)
        rows.append({
            "frame": result_path.stem,
            "psnr": psnr(pred, gt),
            "ssim": ssim(pred, gt),
        })
    return rows


def summarize_metrics(rows: List[Dict]) -> Dict:
    if not rows:
        return {"frames": 0, "psnr": float("nan"), "ssim": float("nan")}
    return {
        "frames": len(rows),
        "psnr": float(np.nanmean([r["psnr"] for r in rows])),
        "ssim": float(np.nanmean([r["ssim"] for r in rows])),
    }


def summarize_trace(trace_rows: List[Dict], method: str) -> Dict:
    if method == "baseline":
        return {
            "cache_hit_rate": 0.0,
            "avg_weight_mb_per_frame": BASELINE_L4_L5_WEIGHT_MB,
            "peak_weight_mb_per_frame": BASELINE_L4_L5_WEIGHT_MB,
            "p95_weight_mb_per_frame": BASELINE_L4_L5_WEIGHT_MB,
            "avg_bandwidth_MBps_60fps": BASELINE_L4_L5_WEIGHT_MB * 60.0,
            "peak_bandwidth_MBps_60fps": BASELINE_L4_L5_WEIGHT_MB * 60.0,
            "avg_reduction_vs_baseline": 1.0,
            "peak_reduction_vs_baseline": 1.0,
        }
    weights = np.asarray([float(r["weight_mb"]) for r in trace_rows], dtype=np.float64)
    hits = np.asarray([float(r["cache_hit"]) for r in trace_rows], dtype=np.float64)
    misses = np.asarray([float(r["cache_miss"]) for r in trace_rows], dtype=np.float64)
    avg = float(np.mean(weights)) if len(weights) else float("nan")
    peak = float(np.max(weights)) if len(weights) else float("nan")
    p95 = float(np.percentile(weights, 95)) if len(weights) else float("nan")
    denom = float(np.sum(hits + misses))
    out = {
        "cache_hit_rate": float(np.sum(hits) / denom) if denom > 0 else 0.0,
        "avg_weight_mb_per_frame": avg,
        "peak_weight_mb_per_frame": peak,
        "p95_weight_mb_per_frame": p95,
        "avg_bandwidth_MBps_60fps": avg * 60.0,
        "peak_bandwidth_MBps_60fps": peak * 60.0,
        "avg_reduction_vs_baseline": BASELINE_L4_L5_WEIGHT_MB / avg if avg > 0 else float("nan"),
        "peak_reduction_vs_baseline": BASELINE_L4_L5_WEIGHT_MB / peak if peak > 0 else float("nan"),
    }
    for part in PART_NAMES:
        vals = [r.get(f"{part}_hit", "") for r in trace_rows]
        vals = [float(v) for v in vals if v != ""]
        out[f"{part}_hit_rate"] = float(np.mean(vals)) if vals else 0.0
    return out


@torch.no_grad()
def render_method(args, method: str, experiment_dir: Path) -> Dict:
    init_smpl_pose()
    out_dir = ensure_dir(experiment_dir / "renders" / method)
    for child in ["gt", "result", "mask"]:
        ensure_dir(out_dir / child)

    gaussians = load_model(args.model_dir)
    gaussians.is_test = args.test.is_test
    if gaussians.is_test:
        gaussians.prepare_test()

    attach_runtime_part_pose_cache(
        gaussians,
        data_dir=args.data_dir,
        preset_name=method,
        metadata_path=str(out_dir / "cache_metadata.json"),
    )

    background = torch.as_tensor(np.array(args.background)).float().cuda()
    frame_ids = np.arange(
        args.test.begin_ith_frame,
        args.test.begin_ith_frame + args.test.frame_interval * args.test.num_frame,
        args.test.frame_interval,
    ).tolist()
    cam_ids = np.array(args.test.cam_ids).tolist()
    DatasetType = get_dataset_type(args.data_dir)
    dataset = DatasetType(
        datadir=args.data_dir,
        frame_ids=frame_ids,
        cam_ids=cam_ids,
        background=np.array(args.background),
        image_scaling=args.image_scaling,
    )
    loader = DataLoader(dataset=dataset, batch_size=1, shuffle=False, num_workers=8, pin_memory=True)

    torch.cuda.synchronize()
    tic = time.perf_counter()
    frame_count = 0
    for cam in tqdm(loader, desc=method):
        cam = data_to_cam(cam, non_blocking=False)
        frame_id = int(cam["frame_id"])
        gaussians.runtime_part_pose_cache.set_frame(frame_id)
        gaussians.smpl_poses = cam["pose"]
        gaussians.Th, gaussians.Rh = cam["Th"], cam["Rh"]
        image, alpha, info = gaussians.render(cam, background=background)
        torch.cuda.synchronize()
        frame_count += 1

        pred = (torch.clamp(image, min=0, max=1.0) * 255).byte().contiguous().cpu().numpy()
        gt = cam["image"]
        gt[~cam["mask"]] = background
        gt = (gt * 255).byte().contiguous().cpu().numpy()
        mask = cam["mask"].byte().contiguous().cpu().numpy() * 255
        imwrite(out_dir / "result" / f"{frame_id:08d}.png", pred)
        imwrite(out_dir / "gt" / f"{frame_id:08d}.png", gt)
        imwrite(out_dir / "mask" / f"{frame_id:08d}.png", mask)

    torch.cuda.synchronize()
    elapsed = time.perf_counter() - tic
    fps = frame_count / elapsed if elapsed > 0 else 0.0
    trace_rows = gaussians.runtime_part_pose_cache.trace_rows
    write_csv(experiment_dir / "results" / f"cache_trace_{method}.csv", trace_rows)
    write_csv(experiment_dir / "results" / f"per_frame_bandwidth_{method}.csv", trace_rows)

    metric_rows = compute_metrics(out_dir)
    write_csv(experiment_dir / "results" / f"per_image_metrics_{method}.csv", metric_rows)
    summary = summarize_metrics(metric_rows)
    summary.update(summarize_trace(trace_rows, method))
    summary.update({
        "method": method,
        "fps": fps,
        "elapsed_sec": elapsed,
        "estimated_sram_kb": gaussians.runtime_part_pose_cache.estimated_sram_kb(),
        "cached_parts": ",".join(PRESETS[method]["cached_parts"]),
        "render_dir": str(out_dir),
    })
    save_json(out_dir / "fps_summary.json", {"frames": frame_count, "elapsed_sec": elapsed, "fps": fps})
    return summary


def make_comparison_figure(experiment_dir: Path, frame: str) -> None:
    from PIL import Image, ImageDraw, ImageFont

    methods = ["baseline", "cache_safe", "cache_medium", "cache_aggressive"]
    panels = []
    labels = []
    gt_path = experiment_dir / "renders" / "baseline" / "gt" / f"{frame}.png"
    if gt_path.exists():
        panels.append(Image.open(gt_path).convert("RGB"))
        labels.append("GT")
    for method in methods:
        p = experiment_dir / "renders" / method / "result" / f"{frame}.png"
        if p.exists():
            panels.append(Image.open(p).convert("RGB"))
            labels.append(method)
    if not panels:
        return
    w, h = panels[0].size
    label_h = 32
    canvas = Image.new("RGB", (w * len(panels), h + label_h), "white")
    draw = ImageDraw.Draw(canvas)
    for i, (img, label) in enumerate(zip(panels, labels)):
        canvas.paste(img, (i * w, label_h))
        draw.text((i * w + 8, 8), label, fill=(0, 0, 0))
    ensure_dir(experiment_dir / "figures")
    canvas.save(experiment_dir / "figures" / f"comparison_{frame}.png")


def write_report(experiment_dir: Path, rows: List[Dict]) -> None:
    path = experiment_dir / "实验报告-体段缓存-120k.md"
    baseline = next((r for r in rows if r["method"] == "baseline"), None)
    with path.open("w", encoding="utf-8") as f:
        f.write("# 体段缓存实验报告（120k checkpoint）\n\n")
        f.write("## 实验设置\n\n")
        f.write("- checkpoint: `/root/autodl-tmp/models/avrex_lbn1_full/chkpnt120000.pth`\n")
        f.write("- dataset: `/root/autodl-tmp/avatarrex_lbn1`\n")
        f.write("- 实验目录: `/root/autodl-tmp/mmlphuman/runtime_part_pose_cache_experiment`\n")
        f.write("- 源码策略: 不修改原始 `mmlphuman-master` 代码，只新增实验脚本。\n")
        f.write("- 硬件带宽 baseline: L4/L5 权重 `88.2024 MB/frame`。\n\n")
        f.write("## 汇总结果\n\n")
        cols = [
            "method", "psnr", "ssim", "fps", "cache_hit_rate",
            "avg_weight_mb_per_frame", "peak_weight_mb_per_frame",
            "p95_weight_mb_per_frame", "avg_reduction_vs_baseline",
            "estimated_sram_kb",
        ]
        f.write("| " + " | ".join(cols) + " |\n")
        f.write("| " + " | ".join(["---"] * len(cols)) + " |\n")
        for r in rows:
            vals = []
            for c in cols:
                v = r.get(c, "")
                if isinstance(v, float):
                    vals.append(f"{v:.6f}")
                else:
                    vals.append(str(v))
            f.write("| " + " | ".join(vals) + " |\n")
        f.write("\n## 画质相对 baseline\n\n")
        f.write("| method | PSNR drop | SSIM drop |\n|---|---:|---:|\n")
        if baseline:
            for r in rows:
                f.write(
                    f"| {r['method']} | {r.get('psnr', float('nan')) - baseline.get('psnr', float('nan')):.6f} "
                    f"| {r.get('ssim', float('nan')) - baseline.get('ssim', float('nan')):.6f} |\n"
                )
        f.write("\n## 结论\n\n")
        f.write("体段缓存通过缓存低频高资源部位的 anchor MLP 输出系数，在 cache hit 时绕过对应体段的 L4/L5 权重读取。")
        f.write("本实验保留原 checkpoint 和原始源码不变，只在推理端模拟硬件缓存行为。\n")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo_dir", default="/root/autodl-tmp/mmlphuman")
    parser.add_argument("--source_model_dir", default="/root/autodl-tmp/models/avrex_lbn1_full")
    parser.add_argument("--checkpoint", default="/root/autodl-tmp/models/avrex_lbn1_full/chkpnt120000.pth")
    parser.add_argument("--data_dir", default="/root/autodl-tmp/avatarrex_lbn1")
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/runtime_part_pose_cache_experiment")
    parser.add_argument("--num_render_frames", type=int, default=80)
    parser.add_argument("--cam_id", type=int, default=1)
    parser.add_argument("--methods", default="baseline,cache_safe,cache_medium,cache_aggressive")
    args = parser.parse_args()

    experiment_dir = ensure_dir(Path(args.experiment_dir))
    ensure_dir(experiment_dir / "results")
    ensure_dir(experiment_dir / "logs")
    ensure_dir(experiment_dir / "figures")
    ensure_dir(experiment_dir / "source_model_files")

    source_model_dir = Path(args.source_model_dir)
    for name in ["config.yaml", "cameras.json", "poses.json"]:
        src = source_model_dir / name
        if src.exists():
            shutil.copy2(src, experiment_dir / "source_model_files" / name)

    short_config = experiment_dir / "config_runtime_cache_eval.yaml"
    make_short_test_config(source_model_dir / "config.yaml", short_config, args.num_render_frames, args.cam_id)

    model_dir = experiment_dir / "model_dir_120k"
    ensure_dir(model_dir)
    for name in ["config.yaml", "cameras.json", "poses.json"]:
        src = source_model_dir / name
        if src.exists():
            shutil.copy2(src, model_dir / name)
    ckpt_link = model_dir / "chkpnt120000.pth"
    if ckpt_link.exists() or ckpt_link.is_symlink():
        ckpt_link.unlink()
    os.symlink(args.checkpoint, ckpt_link)

    cfg = OmegaConf.load(short_config)
    cfg.data_dir = args.data_dir
    cfg.model_dir = str(model_dir)
    cfg.test.cam_path = None
    cfg.test.pose_path = None
    # This experiment does not need the PCA-only test path.  Keeping it off
    # avoids an optional torch_pca dependency and leaves the checkpoint intact.
    cfg.test.is_test = False
    cfg.test.test_speed = False

    methods = [m.strip() for m in args.methods.split(",") if m.strip()]
    summaries = []
    for method in methods:
        print(f"=== Running {method} ===")
        cfg.out_dir = str(experiment_dir / "renders" / method)
        summary = render_method(cfg, method, experiment_dir)
        summaries.append(summary)
        save_json(experiment_dir / "results" / f"summary_{method}.json", summary)
        print(json.dumps(summary, ensure_ascii=False, indent=2))

    write_csv(experiment_dir / "results" / "summary.csv", summaries)
    save_json(experiment_dir / "results" / "summary.json", {"rows": summaries})
    for frame in ["00000000", "00000020", "00000040", "00000060"]:
        make_comparison_figure(experiment_dir, frame)
    write_report(experiment_dir, summaries)
    print(f"Report written to {experiment_dir / '实验报告-体段缓存-120k.md'}")


if __name__ == "__main__":
    main()

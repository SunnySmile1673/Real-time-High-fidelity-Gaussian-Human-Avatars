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

REPO = Path("/root/autodl-tmp/mmlphuman")
if str(REPO) not in sys.path:
    sys.path.insert(0, str(REPO))
if str(Path(__file__).resolve().parent) not in sys.path:
    sys.path.insert(0, str(Path(__file__).resolve().parent))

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
os.environ.setdefault("TORCH_EXTENSIONS_DIR", "/root/autodl-tmp/mmlphuman/runtime_part_pose_cache_15mb_experiment/torch_extensions")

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

from runtime_part_pose_cache_15mb import (
    BASELINE_L4_L5_WEIGHT_MB,
    MAX_BUDGET_MB_PER_FRAME,
    attach_runtime_part_pose_cache_15mb,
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
        out.extend(["", "test:", "  cam_ids:", f"  - {cam_id}", f"  num_frame: {num_frames}"])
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
    for result_path in sorted((render_dir / "result").glob("*.png")):
        gt_path = render_dir / "gt" / result_path.name
        if not gt_path.exists():
            continue
        pred = imread(result_path)
        gt = imread(gt_path)
        rows.append({"frame": result_path.stem, "psnr": psnr(pred, gt), "ssim": ssim(pred, gt)})
    return rows


def percentile(values: List[float], pct: float) -> float:
    if not values:
        return float("nan")
    xs = sorted(values)
    idx = (len(xs) - 1) * pct / 100.0
    lo = int(idx)
    hi = min(lo + 1, len(xs) - 1)
    frac = idx - lo
    return xs[lo] * (1.0 - frac) + xs[hi] * frac


def summarize(rows: List[Dict], trace_rows: List[Dict], fps: float, estimated_sram_kb: float) -> Dict:
    weights = [float(r["actual_mb"]) for r in trace_rows]
    psnrs = [float(r["psnr"]) for r in rows]
    ssims = [float(r["ssim"]) for r in rows]
    queue_lens = [int(r["queue_len_end"]) for r in trace_rows]
    deadline_misses = [int(r["deadline_misses"]) for r in trace_rows]
    return {
        "method": "cache_aggressive_15mb_scheduled",
        "frames": len(rows),
        "psnr": float(np.nanmean(psnrs)) if psnrs else float("nan"),
        "ssim": float(np.nanmean(ssims)) if ssims else float("nan"),
        "fps": fps,
        "cache_hit_rate": sum(float(r["cache_hit"]) for r in trace_rows) / max(1.0, sum(float(r["cache_hit"]) + float(r["cache_miss"]) for r in trace_rows)),
        "avg_weight_mb_per_frame": float(np.mean(weights)) if weights else 0.0,
        "peak_weight_mb_per_frame": max(weights) if weights else 0.0,
        "p95_weight_mb_per_frame": percentile(weights, 95),
        "avg_bandwidth_MBps_60fps": (float(np.mean(weights)) if weights else 0.0) * 60.0,
        "peak_bandwidth_MBps_60fps": (max(weights) if weights else 0.0) * 60.0,
        "avg_reduction_vs_baseline": BASELINE_L4_L5_WEIGHT_MB / float(np.mean(weights)) if weights else 0.0,
        "peak_reduction_vs_baseline": BASELINE_L4_L5_WEIGHT_MB / max(weights) if weights else 0.0,
        "max_budget_mb_per_frame": MAX_BUDGET_MB_PER_FRAME,
        "budget_satisfied": bool(weights and max(weights) <= MAX_BUDGET_MB_PER_FRAME + 1e-6),
        "queue_max_len": max(queue_lens) if queue_lens else 0,
        "queue_avg_len": float(np.mean(queue_lens)) if queue_lens else 0.0,
        "deadline_miss_count": sum(1 for x in deadline_misses if x > 0),
        "max_deadline_misses_in_frame": max(deadline_misses) if deadline_misses else 0,
        "estimated_sram_kb": estimated_sram_kb,
    }


@torch.no_grad()
def render_15mb(args, experiment_dir: Path) -> Dict:
    init_smpl_pose()
    method = "cache_aggressive_15mb_scheduled"
    out_dir = ensure_dir(experiment_dir / "renders" / method)
    for child in ["gt", "result", "mask"]:
        ensure_dir(out_dir / child)

    gaussians = load_model(args.model_dir)
    gaussians.is_test = args.test.is_test
    if gaussians.is_test:
        gaussians.prepare_test()
    attach_runtime_part_pose_cache_15mb(gaussians, args.data_dir, str(out_dir / "cache_metadata.json"))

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
    write_csv(experiment_dir / "results" / "cache_trace_cache_aggressive_15mb_scheduled.csv", trace_rows)
    write_csv(experiment_dir / "results" / "per_frame_bandwidth_cache_aggressive_15mb_scheduled.csv", trace_rows)
    write_csv(experiment_dir / "results" / "task_trace_render.csv", gaussians.runtime_part_pose_cache.task_rows)
    metric_rows = compute_metrics(out_dir)
    write_csv(experiment_dir / "results" / "per_image_metrics_cache_aggressive_15mb_scheduled.csv", metric_rows)
    summary = summarize(metric_rows, trace_rows, fps, gaussians.runtime_part_pose_cache.estimated_sram_kb())
    summary["render_dir"] = str(out_dir)
    save_json(experiment_dir / "results" / "summary_cache_aggressive_15mb_scheduled.json", summary)
    save_json(out_dir / "fps_summary.json", {"frames": frame_count, "elapsed_sec": elapsed, "fps": fps})
    return summary


def make_comparison_figure(experiment_dir: Path, frame: str, previous_dir: Path) -> None:
    from PIL import Image, ImageDraw

    panels = []
    labels = []
    sources = [
        ("GT", previous_dir / "renders" / "baseline" / "gt" / f"{frame}.png"),
        ("baseline", previous_dir / "renders" / "baseline" / "result" / f"{frame}.png"),
        ("aggressive", previous_dir / "renders" / "cache_aggressive" / "result" / f"{frame}.png"),
        ("15mb_sched", experiment_dir / "renders" / "cache_aggressive_15mb_scheduled" / "result" / f"{frame}.png"),
    ]
    for label, path in sources:
        if path.exists():
            panels.append(Image.open(path).convert("RGB"))
            labels.append(label)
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


def write_report(experiment_dir: Path, summary: Dict, previous_summary_path: Path) -> None:
    previous = {}
    if previous_summary_path.exists():
        with previous_summary_path.open("r", encoding="utf-8") as f:
            previous = json.load(f)
    baseline = None
    aggressive = None
    for row in previous.get("rows", []):
        if row.get("method") == "baseline":
            baseline = row
        if row.get("method") == "cache_aggressive":
            aggressive = row

    path = experiment_dir / "实验报告-体段缓存-15mb带宽-aggressive.md"
    with path.open("w", encoding="utf-8") as f:
        f.write("# 体段缓存 15MB 带宽整形 aggressive 实验报告\n\n")
        f.write("## 实验设置\n\n")
        f.write("- checkpoint: `/root/autodl-tmp/models/avrex_lbn1_full/chkpnt120000.pth`\n")
        f.write("- dataset: `/root/autodl-tmp/avatarrex_lbn1`\n")
        f.write("- 实验目录: `/root/autodl-tmp/mmlphuman/runtime_part_pose_cache_15mb_experiment`\n")
        f.write("- 源码策略: 不修改原始项目和上一轮体段缓存代码，只新增本轮实验脚本。\n")
        f.write("- baseline: L1/L2 全局共享、L3 按体段共享后，L4/L5 权重读取 `88.2024 MB/frame`。\n\n")
        f.write("## 关键设计\n\n")
        f.write("- `head_neck` 每帧精确更新，固定读取 `7.938216 MB/frame`。\n")
        f.write("- 其它体段 miss 后不整段立即更新，而是拆成 chunk 进入队列。\n")
        f.write("- 每帧最多调度 1 个非头颈 chunk，使 `head_neck + chunk <= 15 MB`。\n")
        f.write("- 软件渲染版为了保持画面连续，冷启动无缓存时使用 exact coeff 作为视觉 fallback；实时带宽只统计调度器实际执行的 chunk。\n\n")
        f.write("## 汇总结果\n\n")
        f.write("| method | PSNR | SSIM | avg MB/frame | peak MB/frame | p95 MB/frame | avg reduction | peak reduction | FPS | SRAM KB |\n")
        f.write("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|\n")
        rows = []
        if baseline:
            rows.append(baseline)
        if aggressive:
            rows.append(aggressive)
        rows.append(summary)
        for row in rows:
            f.write(
                f"| {row.get('method')} | {float(row.get('psnr', float('nan'))):.6f} | "
                f"{float(row.get('ssim', float('nan'))):.6f} | "
                f"{float(row.get('avg_weight_mb_per_frame', float('nan'))):.6f} | "
                f"{float(row.get('peak_weight_mb_per_frame', float('nan'))):.6f} | "
                f"{float(row.get('p95_weight_mb_per_frame', float('nan'))):.6f} | "
                f"{float(row.get('avg_reduction_vs_baseline', float('nan'))):.6f} | "
                f"{float(row.get('peak_reduction_vs_baseline', float('nan'))):.6f} | "
                f"{float(row.get('fps', float('nan'))):.6f} | "
                f"{float(row.get('estimated_sram_kb', 0.0)):.6f} |\n"
            )
        f.write("\n## 结论\n\n")
        f.write(f"- 本轮最大实时 L4/L5 权重读取为 `{summary['peak_weight_mb_per_frame']:.6f} MB/frame`，预算满足状态: `{summary['budget_satisfied']}`。\n")
        f.write(f"- 相比 `88.2024 MB/frame` baseline，峰值带宽降低 `{summary['peak_reduction_vs_baseline']:.6f}x`。\n")
        f.write(f"- 平均带宽为 `{summary['avg_weight_mb_per_frame']:.6f} MB/frame`，平均降低 `{summary['avg_reduction_vs_baseline']:.6f}x`。\n")
        if baseline:
            f.write(f"- 相比 baseline，PSNR 变化 `{summary['psnr'] - baseline['psnr']:.6f}`，SSIM 变化 `{summary['ssim'] - baseline['ssim']:.6f}`。\n")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source_model_dir", default="/root/autodl-tmp/models/avrex_lbn1_full")
    parser.add_argument("--checkpoint", default="/root/autodl-tmp/models/avrex_lbn1_full/chkpnt120000.pth")
    parser.add_argument("--data_dir", default="/root/autodl-tmp/avatarrex_lbn1")
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/runtime_part_pose_cache_15mb_experiment")
    parser.add_argument("--previous_experiment_dir", default="/root/autodl-tmp/mmlphuman/runtime_part_pose_cache_experiment")
    parser.add_argument("--num_render_frames", type=int, default=80)
    parser.add_argument("--cam_id", type=int, default=1)
    args = parser.parse_args()

    experiment_dir = ensure_dir(Path(args.experiment_dir))
    for child in ["results", "logs", "figures", "source_model_files", "代码"]:
        ensure_dir(experiment_dir / child)

    source_model_dir = Path(args.source_model_dir)
    for name in ["config.yaml", "cameras.json", "poses.json"]:
        src = source_model_dir / name
        if src.exists():
            shutil.copy2(src, experiment_dir / "source_model_files" / name)

    short_config = experiment_dir / "config_15mb_scheduled_eval.yaml"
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
    cfg.test.is_test = False
    cfg.test.test_speed = False

    summary = render_15mb(cfg, experiment_dir)
    write_csv(experiment_dir / "results" / "summary.csv", [summary])
    save_json(experiment_dir / "results" / "summary.json", {"rows": [summary]})
    previous_dir = Path(args.previous_experiment_dir)
    for frame in ["00000000", "00000020", "00000040", "00000060"]:
        make_comparison_figure(experiment_dir, frame, previous_dir)
    write_report(experiment_dir, summary, previous_dir / "results" / "summary.json")
    print(json.dumps(summary, ensure_ascii=False, indent=2))
    print(f"Report written to {experiment_dir / '实验报告-体段缓存-15mb带宽-aggressive.md'}")


if __name__ == "__main__":
    main()

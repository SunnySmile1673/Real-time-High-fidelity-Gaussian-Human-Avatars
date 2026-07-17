"""Run the part-level async update + interpolation experiment.

This runner only creates files under the experiment directory.  It leaves the
original MMLP-Human source tree and checkpoint paths unchanged.
"""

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
from typing import Dict, List, Optional

import numpy as np
import torch

from part_async_inference import (
    BASELINE_WEIGHT_MB,
    INTERP_IO_MB_FULL,
    PART_NAMES,
    build_bandwidth_rows,
    build_gaussian_part_id,
    compose_async_params,
    compute_full_gaussian_params,
    part_counts,
    render_from_params,
    save_schedule,
    selected_variants,
    summarize_bandwidth,
    variant_keyframes,
)


def install_import_stubs() -> None:
    try:
        import pytorch3d  # noqa: F401
    except Exception:
        pytorch3d_module = types.ModuleType("pytorch3d")
        ops_module = types.ModuleType("pytorch3d.ops")

        def missing_knn_points(*args, **kwargs):
            raise ImportError("pytorch3d.ops.knn_points is unavailable")

        ops_module.knn_points = missing_knn_points
        pytorch3d_module.ops = ops_module
        sys.modules["pytorch3d"] = pytorch3d_module
        sys.modules["pytorch3d.ops"] = ops_module

    try:
        import torch_pca  # noqa: F401
    except Exception:
        torch_pca_module = types.ModuleType("torch_pca")

        class PCA:
            def __init__(self, n_components: int):
                self.n_components = int(n_components)

            def fit(self, x: torch.Tensor):
                x = x.float()
                self.mean_ = x.mean(dim=0, keepdim=True)
                centered = x - self.mean_
                _, singular_values, vh = torch.linalg.svd(centered, full_matrices=False)
                self.components_ = vh[: self.n_components]
                denom = max(int(x.shape[0]) - 1, 1)
                self.explained_variance_ = (singular_values[: self.n_components] ** 2) / denom
                return self

            def transform(self, x: torch.Tensor) -> torch.Tensor:
                return (x.float() - self.mean_) @ self.components_.transpose(0, 1)

            def inverse_transform(self, z: torch.Tensor) -> torch.Tensor:
                return z.float() @ self.components_ + self.mean_

        torch_pca_module.PCA = PCA
        sys.modules["torch_pca"] = torch_pca_module


def ensure_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    return path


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
    with path.open("w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2, allow_nan=True)


def image_to_uint8(image: torch.Tensor) -> np.ndarray:
    return (torch.clamp(image, 0.0, 1.0) * 255.0).byte().contiguous().cpu().numpy()


def psnr_torch(img: torch.Tensor, ref: torch.Tensor) -> float:
    mse = torch.mean((torch.clamp(img, 0.0, 1.0) - torch.clamp(ref, 0.0, 1.0)) ** 2)
    if float(mse) <= 0.0:
        return float("inf")
    return float(-10.0 * torch.log10(mse))


def ssim_torch(img: torch.Tensor, ref: torch.Tensor) -> float:
    x_cpu = torch.clamp(img, 0.0, 1.0).detach().cpu().numpy()
    y_cpu = torch.clamp(ref, 0.0, 1.0).detach().cpu().numpy()
    try:
        from skimage.metrics import structural_similarity

        return float(structural_similarity(x_cpu, y_cpu, data_range=1.0, channel_axis=2))
    except Exception:
        pass
    try:
        from torchmetrics.functional.image import structural_similarity_index_measure

        x = torch.clamp(img, 0.0, 1.0).permute(2, 0, 1)[None]
        y = torch.clamp(ref, 0.0, 1.0).permute(2, 0, 1)[None]
        return float(structural_similarity_index_measure(x, y, data_range=1.0))
    except Exception:
        return float("nan")


def try_lpips(img: torch.Tensor, ref: torch.Tensor, state: Dict) -> float:
    if state.get("disabled"):
        return float("nan")
    try:
        if "metric" not in state:
            import lpips

            state["metric"] = lpips.LPIPS(net="alex").to(img.device).eval()
        x = torch.clamp(img, 0.0, 1.0).permute(2, 0, 1)[None] * 2.0 - 1.0
        y = torch.clamp(ref, 0.0, 1.0).permute(2, 0, 1)[None] * 2.0 - 1.0
        return float(state["metric"](x, y).detach().cpu())
    except Exception as exc:
        state["disabled"] = True
        state["reason"] = str(exc)
        return float("nan")


def load_project(repo_dir: Path, experiment_dir: Path):
    os.environ.setdefault("TORCH_EXTENSIONS_DIR", str(experiment_dir / "torch_extensions"))
    if str(repo_dir) not in sys.path:
        sys.path.insert(0, str(repo_dir))
    private_deps = repo_dir / "codebook_experiment" / "deps" / "python"
    if private_deps.exists() and str(private_deps) not in sys.path:
        sys.path.insert(0, str(private_deps))
    private_bin = private_deps / "bin"
    if private_bin.exists():
        os.environ["PATH"] = str(private_bin) + os.pathsep + os.environ.get("PATH", "")
    try:
        import ninja

        if Path(str(ninja.BIN_DIR)).exists():
            os.environ["PATH"] = str(ninja.BIN_DIR) + os.pathsep + os.environ.get("PATH", "")
    except Exception:
        pass
    install_import_stubs()
    from omegaconf import OmegaConf
    from torch.utils.data import DataLoader
    from gsplat import rasterization
    from scene.dataset import data_to_cam, get_dataset_type
    from scene.net_vis import load_model
    from utils.smpl_utils import init_smpl_pose

    return {
        "OmegaConf": OmegaConf,
        "DataLoader": DataLoader,
        "rasterization": rasterization,
        "data_to_cam": data_to_cam,
        "get_dataset_type": get_dataset_type,
        "load_model": load_model,
        "init_smpl_pose": init_smpl_pose,
    }


def make_model_dir_from_checkpoint(source_model_dir: Path, ckpt_path: Path, out_dir: Path) -> Path:
    ensure_dir(out_dir)
    for name in ["config.yaml", "cameras.json", "poses.json"]:
        src = source_model_dir / name
        if src.exists():
            shutil.copy2(src, out_dir / name)
    shutil.copy2(ckpt_path, out_dir / ckpt_path.name)
    return out_dir


def copy_source_files(args: argparse.Namespace, experiment_dir: Path, model_dir: Path) -> None:
    def copy_if_different(src: Path, dst: Path) -> None:
        try:
            if src.resolve() == dst.resolve():
                return
        except Exception:
            pass
        shutil.copy2(src, dst)

    dst = ensure_dir(experiment_dir / "source_model_files")
    for name in ["config.yaml", "cameras.json", "poses.json"]:
        src = model_dir / name
        if src.exists():
            copy_if_different(src, dst / name)
    for key in ["calibration.json", "smpl_params.npz", "missing_img_files.txt", "missing_msk_files.txt"]:
        src = Path(args.data_dir) / key
        if src.exists():
            copy_if_different(src, dst / key)
    copy_if_different(Path(__file__), experiment_dir / "run_part_async_experiment.py")
    helper = Path(__file__).with_name("part_async_inference.py")
    if helper.exists():
        copy_if_different(helper, experiment_dir / "part_async_inference.py")
    if Path(args.config).exists():
        copy_if_different(Path(args.config), experiment_dir / "config_part_async_eval.yaml")


def mean_value(rows: List[Dict], key: str) -> float:
    vals = []
    for row in rows:
        value = row.get(key)
        if value in (None, ""):
            continue
        try:
            val = float(value)
        except Exception:
            continue
        if np.isfinite(val):
            vals.append(val)
    return float(np.mean(vals)) if vals else float("nan")


def summarize_metrics(rows: List[Dict], bandwidth_rows: List[Dict]) -> List[Dict]:
    bandwidth_by_variant: Dict[str, List[Dict]] = {}
    for row in bandwidth_rows:
        bandwidth_by_variant.setdefault(row["variant"], []).append(row)
    baseline_psnr = mean_value([r for r in rows if r["variant"] == "baseline"], "psnr_gt")
    baseline_ssim = mean_value([r for r in rows if r["variant"] == "baseline"], "ssim_gt")
    summary: List[Dict] = []
    for variant in sorted({r["variant"] for r in rows}):
        subset = [r for r in rows if r["variant"] == variant]
        render_ms = mean_value(subset, "render_ms")
        param_ms = mean_value(subset, "param_build_ms")
        total_ms = mean_value(subset, "total_ms")
        item = {
            "method": variant,
            "frames": len(subset),
            "psnr": mean_value(subset, "psnr_gt"),
            "ssim": mean_value(subset, "ssim_gt"),
            "lpips": mean_value(subset, "lpips_gt"),
            "psnr_vs_baseline": mean_value(subset, "psnr_vs_baseline"),
            "ssim_vs_baseline": mean_value(subset, "ssim_vs_baseline"),
            "psnr_drop_vs_baseline_gt": baseline_psnr - mean_value(subset, "psnr_gt"),
            "ssim_drop_vs_baseline_gt": baseline_ssim - mean_value(subset, "ssim_gt"),
            "param_build_ms": param_ms,
            "render_ms": render_ms,
            "total_ms": total_ms,
            "fps": 1000.0 / total_ms if total_ms > 0 else float("nan"),
        }
        item.update(summarize_bandwidth(bandwidth_by_variant.get(variant, [])))
        summary.append(item)
    return summary


def make_bandwidth_plot(path: Path, bandwidth_rows: List[Dict]) -> None:
    try:
        import matplotlib

        matplotlib.use("Agg")
        import matplotlib.pyplot as plt

        ensure_dir(path.parent)
        fig, ax = plt.subplots(figsize=(10, 4.8), dpi=150)
        for variant in sorted({r["variant"] for r in bandwidth_rows}):
            rows = [r for r in bandwidth_rows if r["variant"] == variant]
            ax.plot(
                [int(r["frame_index"]) for r in rows],
                [float(r["prefetch_weight_read_mb"]) for r in rows],
                label=variant,
                linewidth=1.4,
            )
        ax.set_xlabel("frame index")
        ax.set_ylabel("weight read MB/frame")
        ax.grid(True, alpha=0.25)
        ax.legend(fontsize=7, ncol=2)
        fig.tight_layout()
        fig.savefig(path)
        plt.close(fig)
    except Exception as exc:
        path.with_suffix(".txt").write_text(f"Failed to draw bandwidth plot: {exc}\n", encoding="utf-8")


def make_comparison_figure(path: Path, images: Dict[str, np.ndarray]) -> None:
    try:
        import matplotlib

        matplotlib.use("Agg")
        import matplotlib.pyplot as plt

        names = [name for name in ["gt", "baseline", "async_interp_medium", "async_prefetch_medium", "async_interp_aggressive"] if name in images]
        if not names:
            return
        ensure_dir(path.parent)
        fig, axes = plt.subplots(1, len(names), figsize=(3.2 * len(names), 3.4), dpi=150)
        if len(names) == 1:
            axes = [axes]
        for ax, name in zip(axes, names):
            ax.imshow(images[name])
            ax.set_title(name, fontsize=9)
            ax.axis("off")
        fig.tight_layout()
        fig.savefig(path)
        plt.close(fig)
    except Exception as exc:
        path.with_suffix(".txt").write_text(f"Failed to draw comparison figure: {exc}\n", encoding="utf-8")


def write_report(path: Path, summary: List[Dict], args: argparse.Namespace, counts: Dict[str, int], lpips_state: Dict, device: str) -> None:
    best_prefetch = next((r for r in summary if r["method"] == "async_prefetch_medium"), None)
    baseline = next((r for r in summary if r["method"] == "baseline"), None)
    lines = [
        "# 部位级共享 + 插值补全实验报告",
        "",
        "## 实验配置",
        f"- checkpoint: `{args.ckpt_path}`",
        "- dataset: `dataset/subject02/subject02`",
        "- sequence type: continuous",
        "- excluded_main_baseline: server discontinuous sequence",
        f"- data_dir: `{args.data_dir}`",
        f"- camera: `{args.cam_id}`",
        f"- frames: `{args.frames}`",
        f"- device: `{device}`",
        f"- baseline weight model: `{BASELINE_WEIGHT_MB:.6f} MB/frame`, interpolation cache IO: `{INTERP_IO_MB_FULL:.3f} MB/frame`",
        f"- gaussian part counts: `{counts}`",
        "",
        "## 方法对比表",
        "",
        "| method | PSNR | SSIM | LPIPS | FPS | peak MB/frame | avg MB/frame | p95 MB/frame | peak MB/s@60 | peak reduction |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]
    for row in summary:
        lines.append(
            "| {method} | {psnr:.4f} | {ssim:.6f} | {lpips:.4f} | {fps:.2f} | {peak_weight_mb_per_frame:.3f} | {avg_weight_mb_per_frame:.3f} | {p95_weight_mb_per_frame:.3f} | {peak_MBps_60:.1f} | {reduction_peak_vs_baseline:.2f}x |".format(
                **row
            )
        )
    lines.extend(["", "## 带宽曲线结论"])
    if baseline:
        lines.append(f"- baseline 峰值: {baseline['peak_weight_mb_per_frame']:.3f} MB/frame ({baseline['peak_MBps_60']:.1f} MB/s @60fps).")
    if best_prefetch:
        lines.append(
            f"- async_prefetch_medium 峰值: {best_prefetch['peak_weight_mb_per_frame']:.3f} MB/frame，峰值下降 {best_prefetch['reduction_peak_vs_baseline']:.2f}x。"
        )
        lines.append(
            f"- async_prefetch_medium 平均: {best_prefetch['avg_weight_mb_per_frame']:.3f} MB/frame，平均下降 {best_prefetch['reduction_avg_vs_baseline']:.2f}x。"
        )
    lines.extend(["", "## 质量结论"])
    if best_prefetch:
        lines.append(
            f"- async_prefetch_medium: PSNR drop {best_prefetch['psnr_drop_vs_baseline_gt']:.4f} dB, SSIM drop {best_prefetch['ssim_drop_vs_baseline_gt']:.6f}."
        )
    if lpips_state.get("disabled"):
        lines.append(f"- LPIPS 不可用，原因: `{lpips_state.get('reason', 'unknown')}`。")
    lines.extend(
        [
            "",
            "## 观察和风险",
            "- covariance 采用矩阵线性插值并做对称化；若后续出现异常帧，应改成 scaling/rotation 属性级插值后重建 covariance。",
            "- color 由固定相机视角下的 `get_color(cam_pos)` 生成；多相机版本应缓存 SH 或按相机重新生成颜色。",
            "- Python 原型 FPS 主要用于确认渲染管线可运行，硬件收益应以片外 L4-L5 权重峰值带宽模型为主。",
            "",
            "## 推荐后续",
            "- 优先采用 async_prefetch_medium 作为主策略，若质量跌幅超阈值，先缩短 head_neck 和双臂间隔。",
            "- 增加误差贪心关键帧选择，和固定间隔 schedule 做同数据集对照。",
            "- 增加 attr-level 插值，替代 covariance 直接插值的风险路径。",
        ]
    )
    ensure_dir(path.parent)
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


@torch.no_grad()
def run(args: argparse.Namespace) -> None:
    repo_dir = Path(args.repo_dir)
    experiment_dir = ensure_dir(Path(args.experiment_dir))
    results_dir = ensure_dir(experiment_dir / "results")
    renders_dir = ensure_dir(experiment_dir / "renders")
    figures_dir = ensure_dir(experiment_dir / "figures")
    ensure_dir(experiment_dir / "logs")

    model_dir = Path(args.model_dir)
    ckpt_path = Path(args.ckpt_path)
    if ckpt_path.exists() and (not model_dir.exists() or ckpt_path.parent != model_dir):
        model_dir = make_model_dir_from_checkpoint(Path(args.source_model_dir), ckpt_path, experiment_dir / "model_dirs" / "baseline")

    project = load_project(repo_dir, experiment_dir)
    torch.backends.cuda.matmul.allow_tf32 = True
    project["init_smpl_pose"]()
    cfg = project["OmegaConf"].load(args.config)
    cfg.data_dir = args.data_dir
    cfg.model_dir = str(model_dir)
    cfg.test.num_frame = int(args.frames)
    cfg.test.cam_ids = [int(args.cam_id)]

    copy_source_files(args, experiment_dir, model_dir)
    gaussians = project["load_model"](str(model_dir))
    gaussians.is_test = bool(args.use_test_pca)
    if gaussians.is_test:
        gaussians.prepare_test()

    background = torch.as_tensor(np.array(cfg.background)).float().cuda()
    frame_ids = np.arange(
        int(cfg.test.begin_ith_frame),
        int(cfg.test.begin_ith_frame) + int(cfg.test.frame_interval) * int(cfg.test.num_frame),
        int(cfg.test.frame_interval),
    ).tolist()
    DatasetType = project["get_dataset_type"](args.data_dir)
    testset = DatasetType(
        datadir=args.data_dir,
        frame_ids=frame_ids,
        cam_ids=[int(args.cam_id)],
        background=np.array(cfg.background),
        image_scaling=cfg.test.image_scaling,
    )
    loader = project["DataLoader"](testset, batch_size=1, shuffle=False, num_workers=0, pin_memory=True)
    cams: List[Dict] = []
    gt_images: List[torch.Tensor] = []
    exact_params: List[Dict[str, torch.Tensor]] = []
    frame_meta: List[Dict] = []

    variants = selected_variants(args.variants)
    part_id = build_gaussian_part_id(gaussians, Path(args.data_dir))
    counts = part_counts(part_id)
    save_json(results_dir / "part_counts.json", counts)
    print("Gaussian part counts:", counts)

    for frame_index, cam_raw in enumerate(loader):
        if frame_index >= int(args.frames):
            break
        cam = project["data_to_cam"](cam_raw, non_blocking=False)
        frame_id = int(cam["frame_id"])
        gaussians.smpl_poses = cam["pose"]
        gaussians.Th, gaussians.Rh = cam["Th"], cam["Rh"]
        image_gt = cam["image"]
        image_gt[~cam["mask"]] = background
        params = compute_full_gaussian_params(gaussians, cam)
        cams.append(cam)
        gt_images.append(image_gt.detach())
        exact_params.append({key: value.detach().clone() for key, value in params.items()})
        frame_meta.append({"frame_index": frame_index, "frame_id": frame_id, "cam_id": int(cam["cam_id"])})
        if (frame_index + 1) % 5 == 0 or frame_index == 0:
            print(f"Precomputed exact params {frame_index + 1}/{args.frames}")

    num_frames = len(exact_params)
    if num_frames == 0:
        raise RuntimeError("No frames were loaded. Check data_dir, frame range, and cam_id.")

    save_schedule(results_dir / "keyframe_schedule.json", num_frames, variants)
    bandwidth_rows: List[Dict] = []
    for variant in variants:
        rows = build_bandwidth_rows(num_frames, variant)
        for row in rows:
            row["frame_id"] = frame_meta[int(row["frame_index"])]["frame_id"]
        bandwidth_rows.extend(rows)
    write_csv(results_dir / "bandwidth_trace.csv", bandwidth_rows)

    per_frame: List[Dict] = []
    lpips_state: Dict = {}
    save_frames = set(int(x) for x in args.save_frames)
    for variant in variants:
        schedule = variant_keyframes(num_frames, variant)
        for frame_index in range(num_frames):
            cam = cams[frame_index]
            image_gt = gt_images[frame_index]
            if torch.cuda.is_available():
                torch.cuda.synchronize()
            t0 = time.perf_counter()
            params, updated, interpolated = compose_async_params(exact_params, frame_index, part_id, variant, schedule)
            if torch.cuda.is_available():
                torch.cuda.synchronize()
            t1 = time.perf_counter()
            image = torch.clamp(render_from_params(project, params, cam, background), 0.0, 1.0)
            if torch.cuda.is_available():
                torch.cuda.synchronize()
            t2 = time.perf_counter()
            baseline_image = torch.clamp(render_from_params(project, exact_params[frame_index], cam, background), 0.0, 1.0) if variant.name == "baseline" else None
            if variant.name != "baseline":
                baseline_image = torch.clamp(render_from_params(project, exact_params[frame_index], cam, background), 0.0, 1.0)
            assert baseline_image is not None

            row = {
                "variant": variant.name,
                "frame_index": frame_index,
                "frame_id": frame_meta[frame_index]["frame_id"],
                "cam_id": frame_meta[frame_index]["cam_id"],
                "updated_parts": "|".join(updated),
                "interpolated_parts": "|".join(interpolated),
                "param_build_ms": (t1 - t0) * 1000.0,
                "render_ms": (t2 - t1) * 1000.0,
                "total_ms": (t2 - t0) * 1000.0,
                "psnr_gt": psnr_torch(image, image_gt),
                "ssim_gt": ssim_torch(image, image_gt),
                "lpips_gt": try_lpips(image, image_gt, lpips_state) if args.compute_lpips else float("nan"),
                "psnr_vs_baseline": psnr_torch(image, baseline_image),
                "ssim_vs_baseline": ssim_torch(image, baseline_image),
            }
            per_frame.append(row)

            if frame_index in save_frames:
                import imageio.v3 as iio

                frame_id = int(frame_meta[frame_index]["frame_id"])
                out_dir = ensure_dir(renders_dir / variant.name / "result")
                png = image_to_uint8(image)
                iio.imwrite(out_dir / f"{frame_id:08d}.png", png)
                if variant.name == "baseline":
                    iio.imwrite(ensure_dir(renders_dir / "gt") / f"{frame_id:08d}.png", image_to_uint8(image_gt))
        print(f"Rendered variant {variant.name}")

    write_csv(results_dir / "part_async_per_frame.csv", per_frame)
    summary = summarize_metrics(per_frame, bandwidth_rows)
    write_csv(results_dir / "part_async_summary.csv", summary)
    save_json(results_dir / "part_async_summary.json", {"rows": summary, "part_counts": counts, "lpips": lpips_state})
    make_bandwidth_plot(figures_dir / "bandwidth_curve.png", bandwidth_rows)

    for frame_index in sorted(save_frames):
        if frame_index >= num_frames:
            continue
        frame_id = int(frame_meta[frame_index]["frame_id"])
        images = {}
        for name in ["gt"] + [v.name for v in variants]:
            image_path = (renders_dir / name / f"{frame_id:08d}.png") if name == "gt" else (renders_dir / name / "result" / f"{frame_id:08d}.png")
            if image_path.exists():
                import imageio.v3 as iio

                images[name] = iio.imread(image_path)
        make_comparison_figure(figures_dir / f"comparison_{frame_id:08d}.png", images)

    device = torch.cuda.get_device_name(0) if torch.cuda.is_available() else "cpu"
    write_report(experiment_dir / "实验报告-部位级共享插值补全.md", summary, args, counts, lpips_state, device)
    print("Wrote", results_dir / "part_async_summary.csv")
    print("Wrote", experiment_dir / "实验报告-部位级共享插值补全.md")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo_dir", default="/root/autodl-tmp/mmlphuman")
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/part_async_experiment")
    parser.add_argument("--config", default="/root/autodl-tmp/mmlphuman/codebook_experiment/config_codebook_eval.yaml")
    parser.add_argument("--source_model_dir", default="/root/autodl-tmp/mmlphuman/codebook_experiment/model_dirs/baseline")
    parser.add_argument("--model_dir", default="/root/autodl-tmp/mmlphuman/codebook_experiment/model_dirs/baseline")
    parser.add_argument("--ckpt_path", default="/root/autodl-tmp/mmlphuman/codebook_experiment/model_dirs/baseline/chkpnt120000.pth")
    parser.add_argument("--data_dir", default="/root/autodl-tmp/dataset/subject02/subject02")
    parser.add_argument("--frames", type=int, default=80)
    parser.add_argument("--cam_id", type=int, default=0)
    parser.add_argument("--variants", default="all")
    parser.add_argument("--use_test_pca", action="store_true")
    parser.add_argument("--compute_lpips", action="store_true")
    parser.add_argument("--save_frames", type=int, nargs="*", default=[0, 20, 40, 60])
    return parser.parse_args()


if __name__ == "__main__":
    run(parse_args())

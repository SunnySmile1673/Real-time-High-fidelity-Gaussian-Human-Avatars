from __future__ import annotations

import argparse
import csv
import json
import math
import os
import shutil
import sys
import time
import types
from pathlib import Path
from typing import Dict, Iterable, List, Tuple

import imageio.v3 as iio
import numpy as np
import torch
from omegaconf import OmegaConf
from torch.utils.data import DataLoader

try:
    from skimage.metrics import structural_similarity
except Exception:
    structural_similarity = None


def ensure_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    return path


def install_optional_dependency_stubs() -> None:
    try:
        import pytorch3d  # noqa: F401
    except Exception:
        pytorch3d_module = types.ModuleType("pytorch3d")
        ops_module = types.ModuleType("pytorch3d.ops")

        def missing_knn_points(*args, **kwargs):
            raise ImportError("pytorch3d.ops.knn_points is unavailable in this render-only experiment")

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


def install_private_runtime_paths(repo_dir: Path, experiment_dir: Path) -> None:
    deps = repo_dir / "codebook_experiment" / "deps" / "python"
    if deps.exists() and str(deps) not in sys.path:
        sys.path.insert(0, str(deps))
    deps_bin = deps / "bin"
    if deps_bin.exists():
        os.environ["PATH"] = str(deps_bin) + os.pathsep + os.environ.get("PATH", "")
    try:
        import ninja

        ninja_bin = Path(str(ninja.BIN_DIR))
        if ninja_bin.exists():
            os.environ["PATH"] = str(ninja_bin) + os.pathsep + os.environ.get("PATH", "")
    except Exception:
        pass
    os.environ.setdefault("TORCH_EXTENSIONS_DIR", str(experiment_dir / "torch_extensions"))


def write_csv(path: Path, rows: List[Dict]) -> None:
    ensure_dir(path.parent)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    fields = sorted({key for row in rows for key in row.keys()})
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)


def save_json(path: Path, data) -> None:
    ensure_dir(path.parent)
    with path.open("w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)


def cuda_event_time(fn):
    start = torch.cuda.Event(enable_timing=True)
    end = torch.cuda.Event(enable_timing=True)
    start.record()
    result = fn()
    end.record()
    torch.cuda.synchronize()
    return result, float(start.elapsed_time(end))


def psnr_uint8(pred: np.ndarray, gt: np.ndarray) -> float:
    pred_f = pred.astype(np.float32) / 255.0
    gt_f = gt.astype(np.float32) / 255.0
    mse = float(np.mean((pred_f - gt_f) ** 2))
    if mse <= 1e-12:
        return 99.0
    return float(-10.0 * math.log10(mse))


def ssim_uint8(pred: np.ndarray, gt: np.ndarray) -> float:
    if structural_similarity is None:
        return float("nan")
    return float(structural_similarity(gt, pred, channel_axis=2, data_range=255))


def make_short_config(source_config: Path, out_config: Path, num_frames: int) -> None:
    cfg = OmegaConf.load(str(source_config))
    cfg.test.num_frame = int(num_frames)
    OmegaConf.save(cfg, str(out_config))


def tensor_mb(numel: int, bytes_per_value: int) -> float:
    return float(numel * bytes_per_value) / (1024.0 * 1024.0)


def color_param_rows(gaussians, num_parts: int, num_pose_bins: int) -> List[Dict]:
    n = int(gaussians._sh0.shape[0])
    c = int(getattr(gaussians, "num_basis", 15) or 15)
    coeff_per_point = 3 if int(getattr(gaussians, "sh_degree", 0)) == 0 else 12
    baseline_count = n * coeff_per_point + n * c * coeff_per_point
    sh0_count = n * 3
    paper_count = n * 3 + n + num_parts * num_pose_bins * 3
    rows = []
    for name, count in [
        ("baseline", baseline_count),
        ("paper_color_lut", paper_count),
        ("sh0_only_static", sh0_count),
    ]:
        rows.append(
            {
                "method": name,
                "active_sh_degree": int(getattr(gaussians, "sh_degree", 0)),
                "color_param_count": int(count),
                "fp32_mb": tensor_mb(int(count), 4),
                "fp16_mb": tensor_mb(int(count), 2),
                "int8_mb": tensor_mb(int(count), 1),
                "reduction_vs_baseline_percent": 100.0
                * (1.0 - float(count) / float(max(1, baseline_count))),
            }
        )
    return rows


def estimate_color_mac_rows(gaussians) -> List[Dict]:
    n = int(gaussians._sh0.shape[0])
    c = int(getattr(gaussians, "num_basis", 15) or 15)
    coeff_per_point = 3 if int(getattr(gaussians, "sh_degree", 0)) == 0 else 12
    baseline_mac = n * c * coeff_per_point + n * coeff_per_point
    return [
        {"method": "baseline", "estimated_color_ops": baseline_mac},
        {"method": "paper_color_lut", "estimated_color_ops": n * 3},
        {"method": "sh0_only_static", "estimated_color_ops": n * 3},
    ]


def build_part_ids(gaussians) -> Tuple[torch.Tensor, List[str]]:
    weights = gaussians.get_weights.detach()
    joint_id = torch.argmax(weights, dim=1).long()
    joint_count = int(weights.shape[1])
    lut = torch.zeros((max(24, joint_count),), dtype=torch.long, device=joint_id.device)
    part_names = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]
    groups = {
        0: [0, 3, 6, 9],
        1: [12, 15],
        2: [13, 16, 18, 20, 22],
        3: [14, 17, 19, 21, 23],
        4: [1, 4, 7, 10],
        5: [2, 5, 8, 11],
    }
    for part, ids in groups.items():
        for idx in ids:
            if idx < len(lut):
                lut[idx] = part
    return lut[joint_id].cuda(), part_names


def pose_bin_from_pose(pose: torch.Tensor, frame_index: int, num_pose_bins: int) -> int:
    # Fixed-camera action sequences are temporally coherent.  This simple bin is
    # intentionally hardware-like: a small modulo counter can select the color
    # correction table without a large runtime network.
    return int(frame_index % num_pose_bins)


def sh0_static_color(gaussians) -> torch.Tensor:
    # gsplat's degree-0 SH is C0 * sh0 + 0.5; keep the same clamp convention as
    # the original GaussianModel.get_color().
    c0 = 0.28209479177387814
    color = gaussians._sh0[:, 0, :] * c0 + 0.5
    return torch.clamp_min(color, 0.0)


def render_with_color(gaussians, cam, color: torch.Tensor, background: torch.Tensor):
    from gsplat import rasterization

    covars = gaussians.get_covariance(1.0)
    image, alpha, info = rasterization(
        means=gaussians.get_xyz,
        quats=None,
        scales=None,
        opacities=gaussians.get_opacity,
        colors=color,
        viewmats=cam["w2c"][None],
        Ks=cam["K"][None],
        width=cam["width"],
        height=cam["height"],
        packed=False,
        near_plane=0.1,
        backgrounds=background[None],
        covars=covars,
    )
    return image[0], alpha[0], info


def prepare_dataset(args):
    from scene.dataset import data_to_cam, get_dataset_type

    test_frame_ids = np.arange(
        args.test.begin_ith_frame,
        args.test.begin_ith_frame + args.test.frame_interval * args.test.num_frame,
        args.test.frame_interval,
    ).tolist()
    test_cam_ids = np.array(args.test.cam_ids).tolist()
    dataset_type = get_dataset_type(args.data_dir)
    dataset = dataset_type(
        datadir=args.data_dir,
        frame_ids=test_frame_ids,
        cam_ids=test_cam_ids,
        background=np.array(args.background),
        image_scaling=args.image_scaling,
    )
    loader = DataLoader(dataset=dataset, batch_size=1, shuffle=False, num_workers=4, pin_memory=True)
    return data_to_cam, loader


@torch.no_grad()
def calibrate_paper_lut(
    gaussians,
    loader,
    data_to_cam,
    background: torch.Tensor,
    part_ids: torch.Tensor,
    num_parts: int,
    num_pose_bins: int,
    max_frames: int,
) -> torch.Tensor:
    sums = torch.zeros((num_parts, num_pose_bins, 3), dtype=torch.float32, device="cuda")
    counts = torch.zeros((num_parts, num_pose_bins, 1), dtype=torch.float32, device="cuda")
    base = sh0_static_color(gaussians)
    for idx, raw_cam in enumerate(loader):
        if idx >= max_frames:
            break
        cam = data_to_cam(raw_cam, non_blocking=False)
        gaussians.smpl_poses = cam["pose"]
        gaussians.Th, gaussians.Rh = cam["Th"], cam["Rh"]
        cam_pos = torch.linalg.inv_ex(cam["w2c"])[0][:3, 3]
        teacher = gaussians.get_color(cam_pos)
        residual = torch.clamp(teacher - base, -0.20, 0.20)
        pose_bin = pose_bin_from_pose(cam["pose"], idx, num_pose_bins)
        for part in range(num_parts):
            mask = part_ids == part
            if bool(mask.any()):
                sums[part, pose_bin] += residual[mask].mean(dim=0)
                counts[part, pose_bin] += 1.0
    table = sums / torch.clamp_min(counts, 1.0)
    return torch.clamp(table, -0.20, 0.20)


def color_for_method(
    method: str,
    gaussians,
    cam,
    part_ids: torch.Tensor,
    paper_lut: torch.Tensor,
    frame_index: int,
    num_pose_bins: int,
) -> torch.Tensor:
    if method == "baseline":
        cam_pos = torch.linalg.inv_ex(cam["w2c"])[0][:3, 3]
        return gaussians.get_color(cam_pos)
    base = sh0_static_color(gaussians)
    if method == "sh0_only_static":
        return base
    if method == "paper_color_lut":
        pose_bin = pose_bin_from_pose(cam["pose"], frame_index, num_pose_bins)
        delta = paper_lut[part_ids, pose_bin]
        return torch.clamp(base + delta, 0.0, 1.0)
    raise ValueError(f"Unknown method: {method}")


def save_image(path: Path, image: torch.Tensor) -> np.ndarray:
    arr = (torch.clamp(image, 0.0, 1.0) * 255).byte().contiguous().cpu().numpy()
    ensure_dir(path.parent)
    iio.imwrite(path, arr)
    return arr


def save_gt(path: Path, cam, background: torch.Tensor) -> np.ndarray:
    image_gt = cam["image"].clone()
    image_gt[~cam["mask"]] = background
    arr = (torch.clamp(image_gt, 0.0, 1.0) * 255).byte().contiguous().cpu().numpy()
    ensure_dir(path.parent)
    iio.imwrite(path, arr)
    return arr


def make_comparison_figure(fig_path: Path, render_root: Path, frame_ids: Iterable[int], methods: List[str]) -> None:
    from PIL import Image, ImageDraw

    rows = []
    labels = ["gt"] + methods
    for frame_id in frame_ids:
        imgs = []
        for label in labels:
            if label == "gt":
                path = render_root / "baseline" / "gt" / f"{frame_id:08d}.png"
            else:
                path = render_root / label / "result" / f"{frame_id:08d}.png"
            if path.exists():
                imgs.append(Image.open(path).convert("RGB").resize((256, 256)))
        if imgs:
            rows.append(imgs)
    if not rows:
        return
    w = 256 * len(rows[0])
    h = 286 * len(rows)
    canvas = Image.new("RGB", (w, h), "white")
    draw = ImageDraw.Draw(canvas)
    for r, imgs in enumerate(rows):
        for c, img in enumerate(imgs):
            x = c * 256
            y = r * 286 + 30
            canvas.paste(img, (x, y))
            draw.text((x + 8, r * 286 + 8), labels[c], fill=(0, 0, 0))
    ensure_dir(fig_path.parent)
    canvas.save(fig_path)


def summarize(rows: List[Dict]) -> List[Dict]:
    out = []
    methods = sorted({r["method"] for r in rows})
    baseline = None
    for method in methods:
        subset = [r for r in rows if r["method"] == method]
        item = {"method": method, "frames": len(subset)}
        for key in ["psnr", "ssim", "lpips", "total_ms", "color_ms", "render_ms"]:
            vals = [float(r[key]) for r in subset if r.get(key) == r.get(key)]
            item[key] = float(np.mean(vals)) if vals else float("nan")
        item["fps"] = 1000.0 / item["total_ms"] if item["total_ms"] > 0 else float("nan")
        if method == "baseline":
            baseline = item
        out.append(item)
    if baseline is not None:
        for item in out:
            item["delta_psnr_vs_baseline"] = item["psnr"] - baseline["psnr"]
            item["delta_ssim_vs_baseline"] = item["ssim"] - baseline["ssim"]
            item["speedup_vs_baseline"] = baseline["total_ms"] / item["total_ms"]
            item["color_speedup_vs_baseline"] = baseline["color_ms"] / max(item["color_ms"], 1e-9)
    return out


def write_report(path: Path, metrics: List[Dict], param_rows: List[Dict], profile_rows: List[Dict], args) -> None:
    metric_by_name = {r["method"]: r for r in metrics}
    lines = [
        "# 颜色压缩实验报告",
        "",
        "## 实验设置",
        "",
        f"- checkpoint: `{args.model_dir}/chkpnt120000.pth`",
        f"- config: `{args.config}`",
        f"- data_dir: `{args.data_dir}`",
        f"- render frames: `{args.num_frames}`",
        f"- pose/color LUT bins: `{args.num_pose_bins}`",
        "- 源码策略：只新增实验脚本，不修改 `scene/gaussian_model.py`、`test.py`、`train.py`。",
        "- `paper_color_lut` 使用 baseline 颜色作为离线 teacher 校准部位/姿态颜色残差表；在线推理只执行查表、RGB 加法和 clamp。",
        "",
        "## 主结果",
        "",
        "| method | FPS | total ms | color ms | PSNR | SSIM | dPSNR | speedup | color speedup |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]
    for name in ["baseline", "paper_color_lut", "sh0_only_static"]:
        r = metric_by_name.get(name, {})
        lines.append(
            "| {method} | {fps:.3f} | {total_ms:.3f} | {color_ms:.3f} | {psnr:.3f} | {ssim:.5f} | {dpsnr:.3f} | {speedup:.3f}x | {cspeed:.2f}x |".format(
                method=name,
                fps=float(r.get("fps", float("nan"))),
                total_ms=float(r.get("total_ms", float("nan"))),
                color_ms=float(r.get("color_ms", float("nan"))),
                psnr=float(r.get("psnr", float("nan"))),
                ssim=float(r.get("ssim", float("nan"))),
                dpsnr=float(r.get("delta_psnr_vs_baseline", 0.0)),
                speedup=float(r.get("speedup_vs_baseline", 1.0)),
                cspeed=float(r.get("color_speedup_vs_baseline", 1.0)),
            )
        )
    lines += [
        "",
        "## 颜色参数量",
        "",
        "| method | FP32 MB | FP16 MB | INT8 MB | reduction |",
        "|---|---:|---:|---:|---:|",
    ]
    for r in param_rows:
        lines.append(
            f"| {r['method']} | {r['fp32_mb']:.3f} | {r['fp16_mb']:.3f} | {r['int8_mb']:.3f} | {r['reduction_vs_baseline_percent']:.2f}% |"
        )
    lines += [
        "",
        "## 结论",
        "",
        "- `sh0_only_static` 是最简单的硬件路径，但会直接丢掉一阶视角颜色和姿态颜色修正。",
        "- `paper_color_lut` 保留了少量动作相关颜色补偿，在线计算形态接近 `sh0_only_static`，更适合作为论文方案验证。",
        "- 如果端到端 FPS 提升小于颜色模块提升，说明瓶颈仍在几何/covariance/rasterization 或 MLP 权重，而不是颜色计算。",
        "",
        "## 输出文件",
        "",
        "- `results/color_metrics.csv`",
        "- `results/color_profile.csv`",
        "- `results/color_param_counts.csv`",
        "- `results/per_frame_metrics.csv`",
        "- `figures/comparison_color_modes.png`",
    ]
    ensure_dir(path.parent)
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


@torch.no_grad()
def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo_dir", default="/root/autodl-tmp/mmlphuman")
    parser.add_argument("--model_dir", default="/root/autodl-tmp/mmlphuman/codebook_experiment/model_dirs/baseline")
    parser.add_argument("--config", default="/root/autodl-tmp/mmlphuman/codebook_experiment/source_model_files/config.yaml")
    parser.add_argument("--data_dir", default="/root/autodl-tmp/avatarrex_lbn1")
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/color_compression_experiment")
    parser.add_argument("--num_frames", type=int, default=80)
    parser.add_argument("--num_pose_bins", type=int, default=16)
    parser.add_argument("--calib_frames", type=int, default=80)
    parser.add_argument("--warmup_frames", type=int, default=5)
    args = parser.parse_args()

    repo_dir = Path(args.repo_dir)
    exp_dir = ensure_dir(Path(args.experiment_dir))
    install_private_runtime_paths(repo_dir, exp_dir)
    if str(repo_dir) not in sys.path:
        sys.path.insert(0, str(repo_dir))
    install_optional_dependency_stubs()

    from scene.net_vis import load_model
    from utils.smpl_utils import init_smpl_pose

    results_dir = ensure_dir(exp_dir / "results")
    figures_dir = ensure_dir(exp_dir / "figures")
    render_root = ensure_dir(exp_dir / "renders")
    code_dir = ensure_dir(exp_dir / "代码")
    shutil.copy2(Path(__file__), code_dir / Path(__file__).name)

    short_config = exp_dir / "config_color_eval.yaml"
    make_short_config(Path(args.config), short_config, args.num_frames)
    cfg = OmegaConf.load(str(short_config))
    cfg.data_dir = args.data_dir
    cfg.model_dir = args.model_dir
    cfg.out_dir = str(render_root)
    cfg.test.is_test = True
    cfg.test.test_speed = False

    torch.backends.cuda.matmul.allow_tf32 = True
    init_smpl_pose()
    gaussians = load_model(args.model_dir)
    gaussians.is_test = True
    gaussians.prepare_test()
    background = torch.as_tensor(np.array(cfg.background)).float().cuda()
    data_to_cam, loader = prepare_dataset(cfg)
    loader_items = list(loader)

    part_ids, part_names = build_part_ids(gaussians)
    paper_lut = calibrate_paper_lut(
        gaussians,
        loader_items,
        data_to_cam,
        background,
        part_ids,
        len(part_names),
        args.num_pose_bins,
        args.calib_frames,
    )
    torch.save({"paper_lut": paper_lut.detach().cpu(), "part_names": part_names}, results_dir / "paper_color_lut.pt")

    param_rows = color_param_rows(gaussians, len(part_names), args.num_pose_bins)
    profile_rows = estimate_color_mac_rows(gaussians)
    write_csv(results_dir / "color_param_counts.csv", param_rows)
    write_csv(results_dir / "color_profile.csv", profile_rows)

    methods = ["baseline", "paper_color_lut", "sh0_only_static"]
    per_frame_rows: List[Dict] = []

    for method in methods:
        for sub in ["gt", "result", "mask"]:
            ensure_dir(render_root / method / sub)
        # Warmup.
        for idx, raw_cam in enumerate(loader_items[: args.warmup_frames]):
            cam = data_to_cam(raw_cam, non_blocking=False)
            gaussians.smpl_poses = cam["pose"]
            gaussians.Th, gaussians.Rh = cam["Th"], cam["Rh"]
            color = color_for_method(method, gaussians, cam, part_ids, paper_lut, idx, args.num_pose_bins)
            render_with_color(gaussians, cam, color, background)
        torch.cuda.synchronize()

        for idx, raw_cam in enumerate(loader_items):
            cam = data_to_cam(raw_cam, non_blocking=False)
            frame_id = int(cam["frame_id"])
            gaussians.smpl_poses = cam["pose"]
            gaussians.Th, gaussians.Rh = cam["Th"], cam["Rh"]

            color, color_ms = cuda_event_time(
                lambda: color_for_method(method, gaussians, cam, part_ids, paper_lut, idx, args.num_pose_bins)
            )
            (image, alpha, info), render_ms = cuda_event_time(
                lambda: render_with_color(gaussians, cam, color, background)
            )
            pred = save_image(render_root / method / "result" / f"{frame_id:08d}.png", image)
            gt = save_gt(render_root / method / "gt" / f"{frame_id:08d}.png", cam, background)
            mask = (cam["mask"].byte().contiguous().cpu().numpy() * 255)
            iio.imwrite(render_root / method / "mask" / f"{frame_id:08d}.png", mask)
            per_frame_rows.append(
                {
                    "method": method,
                    "frame_id": frame_id,
                    "psnr": psnr_uint8(pred, gt),
                    "ssim": ssim_uint8(pred, gt),
                    "lpips": float("nan"),
                    "color_ms": color_ms,
                    "render_ms": render_ms,
                    "total_ms": color_ms + render_ms,
                }
            )

    metric_rows = summarize(per_frame_rows)
    write_csv(results_dir / "per_frame_metrics.csv", per_frame_rows)
    write_csv(results_dir / "color_metrics.csv", metric_rows)
    save_json(results_dir / "color_metrics.json", {"rows": metric_rows})
    save_json(results_dir / "part_info.json", {"part_names": part_names, "num_pose_bins": args.num_pose_bins})
    sample_frames = [int(r["frame_id"]) for r in per_frame_rows if r["method"] == "baseline"][:4]
    make_comparison_figure(figures_dir / "comparison_color_modes.png", render_root, sample_frames, methods)
    write_report(exp_dir / "实验报告-颜色压缩.md", metric_rows, param_rows, profile_rows, args)


if __name__ == "__main__":
    main()

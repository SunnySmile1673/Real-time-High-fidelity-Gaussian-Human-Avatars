"""Run a real combined innovation pipeline against a same-script baseline.

This file is intentionally standalone and incremental. It does not edit the
original MMLP-Human source tree. The combined image-quality path is:

baseline checkpoint
  -> mixed-precision medium quantize-dequantize checkpoint
  -> basis codebook sh_opacity checkpoint reconstruction
  -> smallmlp_medium coefficient generator at runtime
  -> cache_medium coefficient reuse at runtime
  -> render and measure PSNR/SSIM against GT

Variable-K scheduling and pose tile skip are recorded as companion hardware /
backend metadata, because they do not directly change pose-to-Gaussian image
coefficients in the current software renderer.
"""

from __future__ import annotations

import argparse
import csv
import importlib.util
import json
import math
import os
import platform
import shutil
import sys
import time
import types
from pathlib import Path
from typing import Dict, List, Optional, Sequence

import numpy as np
import torch
from torch import nn
from torch.utils.data import DataLoader

try:
    import imageio.v3 as iio
except Exception:
    iio = None
    from PIL import Image

try:
    from skimage.metrics import structural_similarity
except Exception:
    structural_similarity = None


def ensure_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    return path


def write_json(path: Path, data) -> None:
    ensure_dir(path.parent)
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")


def write_csv(path: Path, rows: Sequence[Dict]) -> None:
    ensure_dir(path.parent)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    fields: List[str] = []
    for row in rows:
        for key in row:
            if key not in fields:
                fields.append(key)
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)


def import_from_path(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, str(path))
    if spec is None or spec.loader is None:
        raise ImportError(f"Cannot import {name} from {path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


def install_dependency_stubs(repo_dir: Path, experiment_dir: Path) -> None:
    private_deps = repo_dir / "codebook_experiment" / "deps" / "python"
    if private_deps.exists() and str(private_deps) not in sys.path:
        sys.path.insert(0, str(private_deps))
    private_bin = private_deps / "bin"
    if private_bin.exists():
        os.environ["PATH"] = str(private_bin) + os.pathsep + os.environ.get("PATH", "")
    for required in ["/usr/bin", "/bin", "/usr/local/bin"]:
        if required not in os.environ.get("PATH", ""):
            os.environ["PATH"] = os.environ.get("PATH", "") + os.pathsep + required
    try:
        import ninja

        if Path(str(ninja.BIN_DIR)).exists():
            os.environ["PATH"] = str(ninja.BIN_DIR) + os.pathsep + os.environ.get("PATH", "")
    except Exception:
        pass
    os.environ.setdefault("TORCH_EXTENSIONS_DIR", str(repo_dir / "codebook_experiment" / "torch_extensions"))
    try:
        import pytorch3d  # noqa: F401
    except Exception:
        pytorch3d_module = types.ModuleType("pytorch3d")
        ops_module = types.ModuleType("pytorch3d.ops")

        def missing_knn_points(*args, **kwargs):
            raise ImportError("pytorch3d.ops.knn_points is unavailable in this experiment process")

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


def read_image(path: Path) -> np.ndarray:
    if iio is not None:
        return iio.imread(path)
    return np.asarray(Image.open(path))


def write_image(path: Path, image: np.ndarray) -> None:
    ensure_dir(path.parent)
    if iio is not None:
        iio.imwrite(path, image)
    else:
        Image.fromarray(np.squeeze(image)).save(path)


def psnr(pred: np.ndarray, gt: np.ndarray) -> float:
    pred_f = pred.astype(np.float32) / 255.0
    gt_f = gt.astype(np.float32) / 255.0
    mse = float(np.mean((pred_f - gt_f) ** 2))
    if mse <= 1e-12:
        return 99.0
    return float(-10.0 * math.log10(mse))


def ssim_value(pred: np.ndarray, gt: np.ndarray) -> float:
    if structural_similarity is None:
        return float("nan")
    return float(structural_similarity(gt, pred, channel_axis=-1, data_range=255))


def make_model_dir(source_model_dir: Path, out_model_dir: Path, checkpoint: Dict) -> None:
    if out_model_dir.exists():
        shutil.rmtree(out_model_dir)
    ensure_dir(out_model_dir)
    for name in ["config.yaml", "cameras.json", "poses.json"]:
        src = source_model_dir / name
        if src.exists():
            shutil.copy2(src, out_model_dir / name)
    torch.save(checkpoint, out_model_dir / "chkpnt120000.pth")


def build_combined_checkpoint(repo_dir: Path, source_model_dir: Path, checkpoint_path: Path, out_dir: Path) -> Dict:
    mp_tools = import_from_path(
        "combined_mixed_precision_quant_tools",
        repo_dir / "mixed_precision_quant_experiment" / "mixed_precision_quant_tools.py",
    )
    codebook_tools = import_from_path(
        "combined_codebook_experiment_tools",
        repo_dir / "codebook_experiment" / "codebook_experiment_tools.py",
    )
    checkpoint = mp_tools.load_checkpoint(checkpoint_path, repo_dir)
    quantized, quant_rows = mp_tools.quantize_checkpoint(checkpoint, "medium")
    combined, codebook_rows = codebook_tools.quantize_checkpoint_variant(
        quantized,
        tensor_names=["sh0_bs", "shN_bs", "opacity_bs"],
        k=128,
        seed=2026,
        iterations=24,
        train_sample=80000,
        chunk_size=65536,
        device=None,
    )
    model_dir = ensure_dir(out_dir / "model_dirs" / "balanced_all_innovations")
    render_ready_checkpoint = codebook_tools.checkpoint_for_original_render_devices(combined)
    make_model_dir(source_model_dir, model_dir, render_ready_checkpoint)
    quant_storage = mp_tools.aggregate_storage(quant_rows)
    dense_bytes = sum(int(r["dense_bytes"]) for r in codebook_rows)
    codebook_total_bytes = sum(int(r["total_bytes"]) for r in codebook_rows)
    write_csv(out_dir / "results" / "combined_quant_tensor_stats.csv", quant_rows)
    write_csv(out_dir / "results" / "combined_codebook_tensor_stats.csv", codebook_rows)
    write_json(
        out_dir / "results" / "combined_checkpoint_build.json",
        {
            "source_checkpoint": str(checkpoint_path),
            "combined_model_dir": str(model_dir),
            "mixed_precision_scheme": "medium",
            "codebook_scheme": "sh_opacity",
            "codebook_k": 128,
            "quant_storage": quant_storage,
            "codebook_storage_mib": codebook_total_bytes / (1024.0 * 1024.0),
            "codebook_compression_ratio": float(dense_bytes) / float(max(1, codebook_total_bytes)),
        },
    )
    return {
        "model_dir": str(model_dir),
        "quant_storage": quant_storage,
        "codebook_storage_mib": codebook_total_bytes / (1024.0 * 1024.0),
        "codebook_compression_ratio": float(dense_bytes) / float(max(1, codebook_total_bytes)),
    }


def load_student(small_module, checkpoint_path: Path, device: torch.device) -> tuple[nn.Module, torch.Tensor, Dict]:
    payload = torch.load(str(checkpoint_path), map_location=device, weights_only=False)
    cfg_data = payload["config"]
    cfg = small_module.SmallMlpConfig(
        name=cfg_data["name"],
        trunk_layers=tuple(cfg_data["trunk_layers"]),
        adapter_hidden=int(cfg_data["adapter_hidden"]),
        lambda_reg=float(cfg_data["lambda_reg"]),
        lambda_coeff=float(cfg_data["lambda_coeff"]),
    )
    student = small_module.PartTrunkAnchorAdapter(cfg).to(device)
    student.load_state_dict(payload["state_dict"])
    student.eval()
    anchor_part_id = payload["anchor_part_id"].to(device)
    return student, anchor_part_id, payload.get("coeff_summary", {})


def install_combined_feature_property(cache_module, student: nn.Module, anchor_part_id: torch.Tensor):
    from scene.gaussian_model import GaussianModel

    def combined_get_encoded_feature(self):
        if "get_encoded_feature" in self.cache_dict:
            return self.cache_dict["get_encoded_feature"]
        pose = self.get_joint_features
        exact = student(pose, anchor_part_id)
        if hasattr(self, "runtime_part_pose_cache"):
            features = self.runtime_part_pose_cache.process(exact, pose)
        else:
            features = exact
        self.cache_dict["get_encoded_feature"] = features
        return features

    GaussianModel.get_encoded_feature = property(combined_get_encoded_feature)


@torch.no_grad()
def render_method(
    method: str,
    model_dir: Path,
    cfg,
    data_dir: str,
    background: torch.Tensor,
    out_dir: Path,
    cache_module=None,
    cache_preset: Optional[str] = None,
    student: Optional[nn.Module] = None,
    anchor_part_id: Optional[torch.Tensor] = None,
) -> Dict:
    from scene.dataset import data_to_cam, get_dataset_type
    from scene.net_vis import load_model
    from utils.smpl_utils import init_smpl_pose

    init_smpl_pose()
    for child in ["gt", "result", "mask"]:
        ensure_dir(out_dir / child)
    gaussians = load_model(str(model_dir))
    gaussians.is_test = False
    if cache_module is not None and cache_preset is not None:
        cache_module.attach_runtime_part_pose_cache(
            gaussians,
            data_dir=data_dir,
            preset_name=cache_preset,
            metadata_path=str(out_dir / "cache_metadata.json"),
        )
    if student is not None and anchor_part_id is not None:
        install_combined_feature_property(cache_module, student, anchor_part_id)
    frame_ids = np.arange(
        cfg.test.begin_ith_frame,
        cfg.test.begin_ith_frame + cfg.test.frame_interval * cfg.test.num_frame,
        cfg.test.frame_interval,
    ).tolist()
    cam_ids = np.array(cfg.test.cam_ids).tolist()
    DatasetType = get_dataset_type(data_dir)
    dataset = DatasetType(
        datadir=data_dir,
        frame_ids=frame_ids,
        cam_ids=cam_ids,
        background=np.array(cfg.background),
        image_scaling=cfg.image_scaling,
    )
    loader = DataLoader(dataset, batch_size=1, shuffle=False, num_workers=4, pin_memory=True)
    rows = []
    coeff_ms: List[float] = []
    render_ms: List[float] = []
    total_ms: List[float] = []
    torch.cuda.synchronize()
    start_all = time.perf_counter()
    for cam in loader:
        frame_start = time.perf_counter()
        cam = data_to_cam(cam, non_blocking=False)
        frame_id = int(cam["frame_id"])
        if hasattr(gaussians, "runtime_part_pose_cache"):
            gaussians.runtime_part_pose_cache.set_frame(frame_id)
        gaussians.smpl_poses = cam["pose"]
        gaussians.Th, gaussians.Rh = cam["Th"], cam["Rh"]
        t0 = time.perf_counter()
        _ = gaussians.get_encoded_feature
        torch.cuda.synchronize()
        t1 = time.perf_counter()
        image, alpha, info = gaussians.render(cam, background=background)
        torch.cuda.synchronize()
        t2 = time.perf_counter()
        pred = (torch.clamp(image, min=0, max=1.0) * 255).byte().contiguous().cpu().numpy()
        gt = cam["image"]
        gt[~cam["mask"]] = background
        gt_np = (gt * 255).byte().contiguous().cpu().numpy()
        mask_np = cam["mask"].byte().contiguous().cpu().numpy() * 255
        write_image(out_dir / "result" / f"{frame_id:08d}.png", pred)
        write_image(out_dir / "gt" / f"{frame_id:08d}.png", gt_np)
        write_image(out_dir / "mask" / f"{frame_id:08d}.png", mask_np)
        rows.append({"method": method, "frame_id": frame_id, "psnr": psnr(pred, gt_np), "ssim": ssim_value(pred, gt_np)})
        coeff_ms.append((t1 - t0) * 1000.0)
        render_ms.append((t2 - t1) * 1000.0)
        total_ms.append((time.perf_counter() - frame_start) * 1000.0)
    torch.cuda.synchronize()
    elapsed = time.perf_counter() - start_all
    trace_rows = getattr(getattr(gaussians, "runtime_part_pose_cache", None), "trace_rows", [])
    return {
        "method": method,
        "frames": len(rows),
        "psnr": float(np.mean([r["psnr"] for r in rows])) if rows else float("nan"),
        "ssim": float(np.nanmean([r["ssim"] for r in rows])) if rows else float("nan"),
        "lpips": float("nan"),
        "fid": "N/A",
        "coeff_build_ms": float(np.mean(coeff_ms)) if coeff_ms else float("nan"),
        "render_ms": float(np.mean(render_ms)) if render_ms else float("nan"),
        "total_ms": float(np.mean(total_ms)) if total_ms else float("nan"),
        "fps": float(len(rows) / elapsed) if elapsed > 0 else 0.0,
        "elapsed_sec": elapsed,
        "per_frame_rows": rows,
        "cache_trace_rows": trace_rows,
        "render_dir": str(out_dir),
    }


def summarize_cache(cache_module, trace_rows: Sequence[Dict], method: str) -> Dict:
    if not trace_rows:
        return {
            "cache_hit_rate": "N/A",
            "cache_miss_rate": "N/A",
            "avg_reuse_length": "N/A",
            "miss_burst_p95": "N/A",
            "estimated_sram_kb": "N/A",
        }
    weights = np.asarray([float(r.get("weight_mb", 0.0)) for r in trace_rows], dtype=np.float64)
    hits = np.asarray([float(r.get("cache_hit", 0.0)) for r in trace_rows], dtype=np.float64)
    misses = np.asarray([float(r.get("cache_miss", 0.0)) for r in trace_rows], dtype=np.float64)
    denom = float(np.sum(hits + misses))
    miss_bursts: List[int] = []
    cur = 0
    for r in trace_rows:
        if float(r.get("cache_miss", 0.0)) > 0:
            cur += 1
        elif cur:
            miss_bursts.append(cur)
            cur = 0
    if cur:
        miss_bursts.append(cur)
    hit_rate = float(np.sum(hits) / denom) if denom > 0 else 0.0
    return {
        "cache_hit_rate": hit_rate,
        "cache_miss_rate": 1.0 - hit_rate,
        "avg_weight_mb_per_frame_cache_model": float(np.mean(weights)) if len(weights) else float("nan"),
        "avg_bandwidth_MBps_60fps_cache_model": float(np.mean(weights) * 60.0) if len(weights) else float("nan"),
        "miss_burst_p95": float(np.percentile(miss_bursts, 95)) if miss_bursts else 0.0,
        "estimated_sram_kb": cache_module.PRESETS["cache_medium"].get("estimated_sram_kb", "computed_by_runtime"),
    }


def patch_cache_anchor_part_device(cache_module) -> None:
    def fixed_build_anchor_part_id(weights_grid_info: Dict[str, torch.Tensor], xyz_ft: torch.Tensor) -> torch.Tensor:
        anchor_lbs = cache_module.interpolate_skinningfield(weights_grid_info, xyz_ft)
        anchor_joint_id = torch.argmax(anchor_lbs, dim=-1)
        base_joint_to_part = [
            0, 4, 5, 0, 4, 5, 0, 4,
            5, 0, 4, 5, 1, 2, 3, 1,
            2, 3, 2, 3, 2, 3, 1, 1,
        ]
        num_joints = int(anchor_lbs.shape[-1])
        if num_joints > len(base_joint_to_part):
            for jid in range(len(base_joint_to_part), num_joints):
                if jid == 24:
                    base_joint_to_part.append(1)
                elif 25 <= jid <= 39:
                    base_joint_to_part.append(2)
                elif 40 <= jid <= 54:
                    base_joint_to_part.append(3)
                else:
                    base_joint_to_part.append(0)
        joint_to_part = torch.tensor(base_joint_to_part[:num_joints], device=anchor_joint_id.device)
        return joint_to_part[anchor_joint_id]

    cache_module.build_anchor_part_id = fixed_build_anchor_part_id


def make_comparison_figure(render_root: Path, figure_path: Path, frame_id: int) -> None:
    from PIL import Image, ImageDraw

    labels_paths = [
        ("GT", render_root / "baseline" / "gt" / f"{frame_id:08d}.png"),
        ("baseline", render_root / "baseline" / "result" / f"{frame_id:08d}.png"),
        ("balanced_all", render_root / "balanced_all_innovations" / "result" / f"{frame_id:08d}.png"),
    ]
    panels = [(label, Image.open(path).convert("RGB")) for label, path in labels_paths if path.exists()]
    if not panels:
        return
    target_h = 360
    resized = []
    for label, img in panels:
        w, h = img.size
        resized.append((label, img.resize((max(1, int(w * target_h / h)), target_h))))
    label_h = 32
    total_w = sum(img.size[0] for _, img in resized)
    canvas = Image.new("RGB", (total_w, target_h + label_h), "white")
    draw = ImageDraw.Draw(canvas)
    x = 0
    for label, img in resized:
        canvas.paste(img, (x, label_h))
        draw.text((x + 8, 8), label, fill=(0, 0, 0))
        x += img.size[0]
    ensure_dir(figure_path.parent)
    canvas.save(figure_path)


def load_csv_rows(path: Path) -> List[Dict]:
    if not path.exists():
        return []
    with path.open("r", encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo_dir", default="/root/autodl-tmp/mmlphuman")
    parser.add_argument("--source_model_dir", default="/root/autodl-tmp/models/avrex_lbn1_full")
    parser.add_argument("--checkpoint", default="/root/autodl-tmp/models/avrex_lbn1_full/chkpnt120000.pth")
    parser.add_argument("--data_dir", default="/root/autodl-tmp/avatarrex_lbn1")
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/innovation_ablation_experiment")
    parser.add_argument("--small_mlp_script", default="/root/autodl-tmp/mmlphuman/small_mlp_experiment.py")
    parser.add_argument("--student_checkpoint", default="/root/autodl-tmp/mmlphuman/small_mlp_experiment/student_checkpoints/smallmlp_medium.pth")
    parser.add_argument("--num_render_frames", type=int, default=80)
    parser.add_argument("--cam_id", type=int, default=1)
    parser.add_argument("--skip_checkpoint_build", action="store_true")
    args = parser.parse_args()

    repo_dir = Path(args.repo_dir)
    source_model_dir = Path(args.source_model_dir)
    checkpoint_path = Path(args.checkpoint)
    experiment_dir = ensure_dir(Path(args.experiment_dir))
    combined_root = ensure_dir(experiment_dir / "combined_pipeline")
    results_dir = ensure_dir(experiment_dir / "results" / "combined_pipeline")
    render_root = ensure_dir(experiment_dir / "renders" / "combined_pipeline")
    figures_dir = ensure_dir(experiment_dir / "figures" / "combined_pipeline")
    code_dir = ensure_dir(experiment_dir / "代码" / "combined")
    logs_dir = ensure_dir(experiment_dir / "logs" / "combined_pipeline")
    source_copy_dir = ensure_dir(combined_root / "source_model_files")
    install_dependency_stubs(repo_dir, combined_root)
    if str(repo_dir) not in sys.path:
        sys.path.insert(0, str(repo_dir))
    for path in [repo_dir / "runtime_part_pose_cache_experiment", repo_dir / "mixed_precision_quant_experiment", repo_dir / "codebook_experiment"]:
        if str(path) not in sys.path:
            sys.path.insert(0, str(path))

    for name in ["config.yaml", "cameras.json", "poses.json"]:
        src = source_model_dir / name
        if src.exists():
            shutil.copy2(src, source_copy_dir / name)
    self_src = Path(__file__).resolve()
    self_dst = code_dir / Path(__file__).name
    if self_src != self_dst.resolve():
        shutil.copy2(self_src, self_dst)

    from omegaconf import OmegaConf

    cfg = OmegaConf.load(str(source_model_dir / "config.yaml"))
    cfg.data_dir = args.data_dir
    cfg.test.num_frame = int(args.num_render_frames)
    cfg.test.cam_ids = [int(args.cam_id)]
    cfg.test.is_test = False
    cfg.test.test_speed = False
    OmegaConf.save(cfg, str(combined_root / "config_combined_pipeline_eval.yaml"))
    background = torch.as_tensor(np.array(cfg.background)).float().cuda()

    build_json = results_dir / "combined_checkpoint_build.json"
    if args.skip_checkpoint_build and build_json.exists():
        build_info = json.loads(build_json.read_text(encoding="utf-8"))
        if "model_dir" not in build_info and "combined_model_dir" in build_info:
            build_info["model_dir"] = build_info["combined_model_dir"]
    else:
        build_info = build_combined_checkpoint(repo_dir, source_model_dir, checkpoint_path, combined_root)
        shutil.copy2(combined_root / "results" / "combined_checkpoint_build.json", build_json)
        for name in ["combined_quant_tensor_stats.csv", "combined_codebook_tensor_stats.csv"]:
            src = combined_root / "results" / name
            if src.exists():
                shutil.copy2(src, results_dir / name)

    cache_module = import_from_path("combined_runtime_part_pose_cache", repo_dir / "runtime_part_pose_cache_experiment" / "runtime_part_pose_cache.py")
    rows = []
    per_frame_all = []
    cache_trace_all = []
    baseline = render_method(
        "baseline",
        source_model_dir,
        cfg,
        args.data_dir,
        background,
        render_root / "baseline",
    )
    write_csv(results_dir / "per_image_metrics_baseline.csv", baseline.pop("per_frame_rows"))
    baseline_trace = baseline.pop("cache_trace_rows")
    rows.append(baseline)

    small_module = import_from_path("combined_small_mlp_experiment", Path(args.small_mlp_script))
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    student, anchor_part_id, coeff_summary = load_student(
        small_module,
        Path(args.student_checkpoint),
        device,
    )
    patch_cache_anchor_part_device(cache_module)
    combined = render_method(
        "balanced_all_innovations",
        Path(build_info["model_dir"]),
        cfg,
        args.data_dir,
        background,
        render_root / "balanced_all_innovations",
        cache_module=cache_module,
        cache_preset="cache_medium",
        student=student,
        anchor_part_id=anchor_part_id,
    )
    combined_frames = combined.pop("per_frame_rows")
    combined_trace = combined.pop("cache_trace_rows")
    write_csv(results_dir / "per_image_metrics_balanced_all_innovations.csv", combined_frames)
    write_csv(results_dir / "cache_trace_balanced_all_innovations.csv", combined_trace)
    per_frame_all.extend(combined_frames)
    cache_trace_all.extend(combined_trace)
    combined.update(summarize_cache(cache_module, combined_trace, "cache_medium"))
    combined["psnr_drop_vs_baseline"] = float(baseline["psnr"] - combined["psnr"])
    combined["ssim_drop_vs_baseline"] = float(baseline["ssim"] - combined["ssim"])
    combined["small_mlp_scheme"] = "smallmlp_medium"
    combined["small_mlp_coeff_mse"] = coeff_summary.get("coeff_mse", "N/A")
    combined["small_mlp_coeff_mae"] = coeff_summary.get("coeff_mae", "N/A")
    combined["mixed_precision_scheme"] = "medium"
    combined["quant_storage_mib"] = build_info["quant_storage"]["stored_mib"]
    combined["quant_compression_ratio"] = build_info["quant_storage"]["compression_ratio"]
    combined["codebook_scheme"] = "sh_opacity"
    combined["codebook_storage_mib"] = build_info["codebook_storage_mib"]
    combined["codebook_compression_ratio"] = build_info["codebook_compression_ratio"]

    variable_k_rows = load_csv_rows(experiment_dir / "results" / "variable_k_scheduler" / "variable_k_scheduler_metrics.csv")
    if variable_k_rows:
        preferred = next((r for r in variable_k_rows if r.get("method") == "variable_k_scheduler_simulation"), variable_k_rows[0])
        combined["variable_k_scheme"] = "cycle_simulation"
        combined["lane_utilization"] = preferred.get("lane_utilization", "N/A")
        combined["idle_cycle_ratio"] = preferred.get("idle_cycle_ratio", "N/A")
    else:
        combined["variable_k_scheme"] = "cycle_simulation_missing"
        combined["lane_utilization"] = "N/A"
        combined["idle_cycle_ratio"] = "N/A"

    final_tile_config = repo_dir / "pose_tile_skip_experiment" / "configs" / "final_config.json"
    tile_rows = load_csv_rows(repo_dir / "pose_tile_skip_experiment" / "results" / "summary_metrics.csv")
    if final_tile_config.exists():
        preferred = json.loads(final_tile_config.read_text(encoding="utf-8"))
        combined["tile_skip_scheme"] = preferred.get("method", "deployment_safe")
        combined["active_tile_ratio"] = preferred.get("active_tile_ratio_mean", "N/A")
        combined["skip_tile_ratio"] = preferred.get("skip_tile_ratio_mean", "N/A")
        combined["fn_frame_rate"] = preferred.get("fn_frame_rate", "N/A")
        combined["tile_recall_min"] = preferred.get("recall_min", "N/A")
        combined["mask_bytes_bitpacked"] = preferred.get("mask_bytes_bitpacked", "N/A")
    elif tile_rows:
        safe_rows = [r for r in tile_rows if r.get("fn_frame_rate") in {"0", "0.0"}]
        preferred = max(safe_rows or tile_rows, key=lambda r: float(r.get("skip_tile_ratio_mean", "0") or 0.0))
        combined["tile_skip_scheme"] = preferred.get("method", "deployment_safe")
        combined["active_tile_ratio"] = preferred.get("active_tile_ratio_mean", "N/A")
        combined["skip_tile_ratio"] = preferred.get("skip_tile_ratio_mean", "N/A")
        combined["fn_frame_rate"] = preferred.get("fn_frame_rate", "N/A")
        combined["tile_recall_min"] = preferred.get("recall_min", "N/A")
        combined["mask_bytes_bitpacked"] = preferred.get("mask_bytes_bitpacked", "N/A")
    else:
        combined["tile_skip_scheme"] = "deployment_safe_missing"
        combined["active_tile_ratio"] = "N/A"
        combined["skip_tile_ratio"] = "N/A"
        combined["fn_frame_rate"] = "N/A"

    rows.append(combined)
    write_csv(results_dir / "render_metrics_combined_pipeline.csv", rows)
    write_json(results_dir / "render_metrics_combined_pipeline.json", {"rows": rows})
    write_json(
        results_dir / "provenance_combined_pipeline.json",
        {
            "generated_at": time.strftime("%Y-%m-%d %H:%M:%S"),
            "host": platform.node(),
            "repo_dir": str(repo_dir),
            "source_model_dir": str(source_model_dir),
            "checkpoint": str(checkpoint_path),
            "data_dir": args.data_dir,
            "num_render_frames": args.num_render_frames,
            "cam_id": args.cam_id,
            "baseline_model_dir": str(source_model_dir),
            "combined_model_dir": build_info["model_dir"],
            "small_mlp_script": str(Path(args.small_mlp_script)),
            "student_checkpoint": str(Path(args.student_checkpoint)),
            "cache_preset": "cache_medium",
            "image_quality_data_source": "actual_render",
            "variable_k_data_source": "existing_cycle_simulation",
            "pose_tile_skip_data_source": "existing_pose_tile_skip_result",
            "lpips_fid": "N/A; dependencies/official full evaluation path not run in this combined script",
        },
    )
    for frame in [0, 20, 40, 60]:
        make_comparison_figure(render_root, figures_dir / f"combined_comparison_{frame:08d}.png", frame)

    report_lines = [
        "# 组合创新点 Pipeline 实验报告",
        "",
        f"- 实验目录：`{experiment_dir}`",
        f"- 组合结果目录：`{results_dir}`",
        f"- checkpoint：`{checkpoint_path}`",
        f"- 数据集：`{args.data_dir}`",
        f"- 帧数 / 相机：{args.num_render_frames} frames, cam{args.cam_id:02d}",
        "- 代码策略：不修改原始源码，仅新增组合实验脚本。",
        "",
        "## 真实渲染 PSNR/SSIM",
        "",
        "| method | frames | PSNR | SSIM | PSNR drop vs baseline | SSIM drop vs baseline | FPS |",
        "|---|---:|---:|---:|---:|---:|---:|",
    ]
    for row in rows:
        report_lines.append(
            f"| {row['method']} | {row['frames']} | {float(row['psnr']):.6f} | {float(row['ssim']):.6f} | "
            f"{float(row.get('psnr_drop_vs_baseline', 0.0)):.6f} | {float(row.get('ssim_drop_vs_baseline', 0.0)):.6f} | {float(row['fps']):.4f} |"
        )
    report_lines.extend([
        "",
        "## 组合配置与硬件指标",
        "",
        f"- mixed precision: medium, storage {combined['quant_storage_mib']} MiB, compression {combined['quant_compression_ratio']}x",
        f"- codebook: sh_opacity, storage {combined['codebook_storage_mib']} MiB, compression {combined['codebook_compression_ratio']}x",
        f"- small MLP: smallmlp_medium, coeff MSE {combined['small_mlp_coeff_mse']}, coeff MAE {combined['small_mlp_coeff_mae']}",
        f"- part cache: cache_medium, hit rate {combined['cache_hit_rate']}, miss rate {combined['cache_miss_rate']}",
        f"- variable-K scheduler: {combined['variable_k_scheme']}, lane utilization {combined['lane_utilization']}",
        f"- pose tile skip: {combined['tile_skip_scheme']}, skip tile ratio {combined['skip_tile_ratio']}, FN frame rate {combined['fn_frame_rate']}",
        "",
        "## 数据真实性说明",
        "",
        "- baseline 与 balanced_all_innovations 的 PSNR/SSIM 均由本脚本重新渲染并逐帧计算。",
        "- variable-K scheduler 仍是 cycle-level simulation，不是硬件综合结果。",
        "- pose tile skip 指标引用已有部署安全配置结果；当前软件渲染未把 tile mask 接入 rasterizer 裁剪，因此它不参与 PSNR 改变。",
        "- LPIPS/FID 未计算，保持 N/A。",
    ])
    report_path = experiment_dir / "reports" / "实验报告-组合创新点Pipeline.md"
    ensure_dir(report_path.parent)
    report_path.write_text("\n".join(report_lines) + "\n", encoding="utf-8")
    print(json.dumps({"rows": rows, "report": str(report_path)}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()

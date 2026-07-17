"""Run the small/big MLP experiment without editing the original repository.

The script loads a trained MMLP-Human checkpoint as the teacher.  It trains
three student pose encoders:

    part-level big trunk + anchor-level small adapter

The original source tree is only imported.  No file under scene/, train.py, or
test.py is modified.
"""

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
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Sequence, Tuple

import numpy as np
import torch
from torch import nn
import torch.nn.functional as F

try:
    import imageio.v3 as iio
except Exception:  # pragma: no cover
    iio = None
    from PIL import Image

try:
    from skimage.metrics import structural_similarity
except Exception:  # pragma: no cover
    structural_similarity = None


BASELINE_PARAM_COUNT = 91_017_000
NUM_ANCHORS = 300
OUT_DIM = 30
NUM_PARTS = 6


@dataclass(frozen=True)
class SmallMlpConfig:
    name: str
    trunk_layers: Tuple[int, ...]
    adapter_hidden: int
    lambda_reg: float
    lambda_coeff: float


CONFIGS = [
    SmallMlpConfig("smallmlp_safe", (63, 256, 256, 128), 64, 0.001, 1.0),
    SmallMlpConfig("smallmlp_medium", (63, 192, 128), 32, 0.003, 1.0),
    SmallMlpConfig("smallmlp_aggressive", (63, 128), 16, 0.005, 1.5),
]


def install_dependency_stubs(repo_dir: Path, experiment_dir: Path) -> None:
    """Install process-local stubs/private paths used by prior experiments."""
    private_deps = repo_dir / "codebook_experiment" / "deps" / "python"
    if private_deps.exists() and str(private_deps) not in sys.path:
        sys.path.insert(0, str(private_deps))
    private_bin = private_deps / "bin"
    if private_bin.exists():
        os.environ["PATH"] = str(private_bin) + os.pathsep + os.environ.get("PATH", "")
    path_parts = os.environ.get("PATH", "").split(os.pathsep)
    for required_path in ["/usr/bin", "/bin", "/usr/local/bin"]:
        if required_path not in path_parts:
            os.environ["PATH"] = os.environ.get("PATH", "") + os.pathsep + required_path
    try:
        import ninja

        if Path(str(ninja.BIN_DIR)).exists():
            os.environ["PATH"] = str(ninja.BIN_DIR) + os.pathsep + os.environ.get("PATH", "")
    except Exception:
        pass
    shared_extensions = repo_dir / "codebook_experiment" / "torch_extensions"
    if shared_extensions.exists():
        os.environ.setdefault("TORCH_EXTENSIONS_DIR", str(shared_extensions))
    else:
        os.environ.setdefault("TORCH_EXTENSIONS_DIR", str(experiment_dir / "torch_extensions"))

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


def ensure_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    return path


def save_json(path: Path, data) -> None:
    ensure_dir(path.parent)
    with path.open("w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)


def write_csv(path: Path, rows: Sequence[Dict]) -> None:
    ensure_dir(path.parent)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    fieldnames = []
    for row in rows:
        for key in row.keys():
            if key not in fieldnames:
                fieldnames.append(key)
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(rows)


def read_image(path: Path) -> np.ndarray:
    if iio is not None:
        return iio.imread(path)
    return np.asarray(Image.open(path))


def write_image(path: Path, image: np.ndarray) -> None:
    ensure_dir(path.parent)
    if iio is not None:
        iio.imwrite(path, image)
    else:
        Image.fromarray(image).save(path)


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


def make_mlp(sizes: Sequence[int]) -> nn.Sequential:
    layers: List[nn.Module] = []
    for i in range(len(sizes) - 2):
        layers.append(nn.Linear(sizes[i], sizes[i + 1]))
        layers.append(nn.ReLU())
    layers.append(nn.Linear(sizes[-2], sizes[-1]))
    return nn.Sequential(*layers)


class PartTrunkAnchorAdapter(nn.Module):
    """Part trunks plus vectorized per-anchor adapters."""

    def __init__(self, config: SmallMlpConfig, num_parts: int = 6, num_anchors: int = 300):
        super().__init__()
        self.config = config
        self.num_parts = num_parts
        self.num_anchors = num_anchors
        self.feature_dim = int(config.trunk_layers[-1])
        self.adapter_hidden = int(config.adapter_hidden)
        self.trunks = nn.ModuleList([make_mlp(config.trunk_layers) for _ in range(num_parts)])
        self.part_heads = nn.ModuleList([nn.Linear(self.feature_dim, OUT_DIM) for _ in range(num_parts)])
        scale = 0.02
        self.adapter_w1 = nn.Parameter(torch.randn(num_anchors, self.adapter_hidden, self.feature_dim) * scale)
        self.adapter_b1 = nn.Parameter(torch.zeros(num_anchors, self.adapter_hidden))
        self.adapter_w2 = nn.Parameter(torch.randn(num_anchors, OUT_DIM, self.adapter_hidden) * scale)
        self.adapter_b2 = nn.Parameter(torch.zeros(num_anchors, OUT_DIM))

    def forward(self, pose: torch.Tensor, anchor_part_id: torch.Tensor) -> torch.Tensor:
        squeeze = False
        if pose.ndim == 1:
            pose = pose[None]
            squeeze = True
        part_features = torch.stack([trunk(pose) for trunk in self.trunks], dim=1)
        selected = part_features[:, anchor_part_id, :]
        hidden = torch.einsum("ahf,baf->bah", self.adapter_w1, selected) + self.adapter_b1[None]
        hidden = F.relu(hidden)
        delta = torch.einsum("aoh,bah->bao", self.adapter_w2, hidden) + self.adapter_b2[None]
        part_coeff = torch.stack([head(part_features[:, pid, :]) for pid, head in enumerate(self.part_heads)], dim=1)
        coeff = part_coeff[:, anchor_part_id, :] + delta
        return coeff[0] if squeeze else coeff


def patch_gaussian_model(repo_dir: Path):
    if str(repo_dir) not in sys.path:
        sys.path.insert(0, str(repo_dir))
    from scene.gaussian_model import GaussianModel
    from scene.mlp import vmap_mlp

    original_get_encoded = GaussianModel.get_encoded_feature.fget

    def small_get_encoded_feature(self):
        if not hasattr(self, "small_mlp_model") or self.small_mlp_model is None:
            return original_get_encoded(self)
        if "get_encoded_feature" in self.cache_dict:
            return self.cache_dict["get_encoded_feature"]
        pose = self.get_joint_features
        coeff = self.small_mlp_model(pose, self.small_mlp_anchor_part_id)
        self.cache_dict["get_encoded_feature"] = coeff
        return coeff

    GaussianModel.get_encoded_feature = property(small_get_encoded_feature)
    return original_get_encoded, vmap_mlp


def load_project_objects(repo_dir: Path):
    if str(repo_dir) not in sys.path:
        sys.path.insert(0, str(repo_dir))
    from omegaconf import OmegaConf
    from scene.dataset import get_dataset_type, data_to_cam
    from scene.net_vis import load_model
    from utils.smpl_utils import interpolate_skinningfield, init_smpl_pose

    return OmegaConf, get_dataset_type, data_to_cam, load_model, interpolate_skinningfield, init_smpl_pose


def model_size_rows(configs: Sequence[SmallMlpConfig], device: torch.device, anchor_part_id: torch.Tensor) -> List[Dict]:
    rows = []
    for cfg in configs:
        model = PartTrunkAnchorAdapter(cfg).to(device)
        count = int(sum(p.numel() for p in model.parameters()))
        rows.append(resource_row(cfg.name, count))
    rows.insert(0, resource_row("baseline", BASELINE_PARAM_COUNT))
    return rows


def resource_row(name: str, param_count: int) -> Dict:
    fp32_mb = param_count * 4.0 / 1_000_000.0
    fp16_mb = param_count * 2.0 / 1_000_000.0
    int8_mb = param_count / 1_000_000.0
    return {
        "method": name,
        "param_count": param_count,
        "fp32_mb": fp32_mb,
        "fp16_mb": fp16_mb,
        "int8_mb": int8_mb,
        "fp32_mb_s_60fps": fp32_mb * 60.0,
        "fp16_mb_s_60fps": fp16_mb * 60.0,
        "int8_mb_s_60fps": int8_mb * 60.0,
        "param_reduction_percent": (1.0 - param_count / BASELINE_PARAM_COUNT) * 100.0,
        "avg_weight_mb_per_frame": fp16_mb,
        "peak_weight_mb_per_frame": fp16_mb,
        "p95_weight_mb_per_frame": fp16_mb,
        "avg_bandwidth_MBps_60fps": fp16_mb * 60.0,
        "peak_bandwidth_MBps_60fps": fp16_mb * 60.0,
    }


def collect_pose_tensor(gaussians, max_train_poses: int) -> torch.Tensor:
    poses = []
    for key in sorted(gaussians.all_poses.keys(), key=lambda x: int(x)):
        pose = gaussians.all_poses[key]
        poses.append(pose[3 : 22 * 3].reshape(-1).float())
    if max_train_poses > 0:
        poses = poses[:max_train_poses]
    return torch.stack(poses, dim=0)


@torch.no_grad()
def extract_teacher_coeffs(gaussians, poses: torch.Tensor, original_get_encoded, device: torch.device, batch_report: int = 100) -> torch.Tensor:
    coeffs = []
    for idx, pose63 in enumerate(poses):
        full_pose = torch.zeros(165, dtype=torch.float32)
        full_pose[3 : 22 * 3] = pose63
        gaussians.smpl_poses = full_pose
        coeff = original_get_encoded(gaussians).detach().float().cpu()
        coeffs.append(coeff)
        if (idx + 1) % batch_report == 0:
            print(f"teacher coeffs {idx + 1}/{len(poses)}", flush=True)
    return torch.stack(coeffs, dim=0)


def build_anchor_part_id(gaussians, interpolate_skinningfield) -> torch.Tensor:
    xyz_ft = gaussians.xyz_ft
    anchor_lbs = interpolate_skinningfield(gaussians.weights_grid_info, xyz_ft)
    anchor_joint_id = torch.argmax(anchor_lbs, dim=-1)
    joint_to_part_base = torch.tensor(
        [
            0, 4, 5, 0, 4, 5, 0, 4,
            5, 0, 4, 5, 1, 2, 3, 1,
            2, 3, 2, 3, 2, 3, 2, 3,
        ],
        device=xyz_ft.device,
    )
    part = torch.zeros_like(anchor_joint_id)
    known = anchor_joint_id < len(joint_to_part_base)
    part[known] = joint_to_part_base[anchor_joint_id[known]]
    # SMPL-X extended joints: use broad, conservative grouping.
    part[~known] = 1
    return part.long()


def attach_weights_grid_info(gaussians, data_dir: Path, device: torch.device) -> None:
    if hasattr(gaussians, "weights_grid_info"):
        return
    grid_path = data_dir / "gaussian" / "lbs_weights_grid.npz"
    if not grid_path.exists():
        raise FileNotFoundError(f"Missing LBS weights grid: {grid_path}")
    ginfo = dict(np.load(grid_path, allow_pickle=True))
    for key in ["grid", "bbox_min", "bbox_max", "grid_dims"]:
        if key in ginfo:
            ginfo[key] = torch.as_tensor(ginfo[key]).detach().to(device)
    gaussians.weights_grid_info = ginfo


def per_part_errors(pred: torch.Tensor, target: torch.Tensor, anchor_part_id: torch.Tensor) -> Dict[str, float]:
    names = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]
    out = {}
    for pid, name in enumerate(names):
        mask = anchor_part_id.cpu() == pid
        if int(mask.sum()) == 0:
            out[f"{name}_coeff_mse"] = float("nan")
            continue
        out[f"{name}_coeff_mse"] = float(torch.mean((pred[:, mask, :] - target[:, mask, :]) ** 2).item())
    return out


def train_student(
    cfg: SmallMlpConfig,
    poses: torch.Tensor,
    teacher: torch.Tensor,
    anchor_part_id: torch.Tensor,
    device: torch.device,
    epochs: int,
    batch_size: int,
    lr: float,
) -> Tuple[PartTrunkAnchorAdapter, Dict]:
    model = PartTrunkAnchorAdapter(cfg).to(device)
    poses_gpu = poses.to(device)
    teacher_gpu = teacher.to(device)
    anchor_part_id = anchor_part_id.to(device)
    optimizer = torch.optim.AdamW(model.parameters(), lr=lr, weight_decay=1e-5)
    n = poses_gpu.shape[0]
    history = []
    start = time.time()
    for epoch in range(epochs):
        perm = torch.randperm(n, device=device)
        total = 0.0
        for start_i in range(0, n, batch_size):
            ids = perm[start_i : start_i + batch_size]
            pred = model(poses_gpu[ids], anchor_part_id)
            coeff_loss = F.mse_loss(pred, teacher_gpu[ids])
            mae_loss = F.l1_loss(pred, teacher_gpu[ids])
            reg = torch.mean(pred ** 2)
            loss = cfg.lambda_coeff * coeff_loss + 0.1 * mae_loss + cfg.lambda_reg * reg
            optimizer.zero_grad(set_to_none=True)
            loss.backward()
            optimizer.step()
            total += float(loss.item()) * int(len(ids))
        if epoch == 0 or (epoch + 1) % max(1, epochs // 10) == 0:
            with torch.no_grad():
                pred_all = model(poses_gpu, anchor_part_id)
                mse = F.mse_loss(pred_all, teacher_gpu).item()
                mae = F.l1_loss(pred_all, teacher_gpu).item()
            row = {"epoch": epoch + 1, "loss": total / n, "coeff_mse": mse, "coeff_mae": mae}
            history.append(row)
            print(f"{cfg.name} epoch {epoch + 1}/{epochs} mse={mse:.6f} mae={mae:.6f}", flush=True)
    with torch.no_grad():
        pred = model(poses_gpu, anchor_part_id).detach().cpu()
    summary = {
        "method": cfg.name,
        "train_seconds": time.time() - start,
        "coeff_mse": float(torch.mean((pred - teacher) ** 2).item()),
        "coeff_mae": float(torch.mean(torch.abs(pred - teacher)).item()),
        "history": history,
    }
    summary.update(per_part_errors(pred, teacher, anchor_part_id.cpu()))
    return model, summary


def make_short_config(source_config: Path, out_config: Path, num_frames: int, cam_id: int) -> None:
    text = source_config.read_text(encoding="utf-8")
    lines = text.splitlines()
    out = []
    in_test = False
    saw_num = False
    saw_cam = False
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
            saw_num = True
        elif in_test and stripped.startswith("cam_ids:"):
            out.append(f"  cam_ids: [{cam_id}]")
            saw_cam = True
        else:
            out.append(line)
    if not saw_num or not saw_cam:
        out.append("")
        out.append("test:")
        if not saw_cam:
            out.append(f"  cam_ids: [{cam_id}]")
        if not saw_num:
            out.append(f"  num_frame: {num_frames}")
    out_config.write_text("\n".join(out) + "\n", encoding="utf-8")


@torch.no_grad()
def render_method(
    method: str,
    gaussians,
    args,
    get_dataset_type,
    data_to_cam,
    out_dir: Path,
    background: torch.Tensor,
    student: Optional[nn.Module],
    anchor_part_id: Optional[torch.Tensor],
    device: torch.device,
) -> Dict:
    ensure_dir(out_dir / "gt")
    ensure_dir(out_dir / "result")
    ensure_dir(out_dir / "mask")
    if student is not None:
        gaussians.small_mlp_model = student.eval()
        gaussians.small_mlp_anchor_part_id = anchor_part_id.to(device)
    else:
        gaussians.small_mlp_model = None

    DatasetType = get_dataset_type(args.data_dir)
    test_frame_ids = np.arange(
        args.test.begin_ith_frame,
        args.test.begin_ith_frame + args.test.frame_interval * args.test.num_frame,
        args.test.frame_interval,
    ).tolist()
    test_cam_ids = np.array(args.test.cam_ids).tolist()
    testset = DatasetType(
        datadir=args.data_dir,
        frame_ids=test_frame_ids,
        cam_ids=test_cam_ids,
        background=np.array(args.background),
        image_scaling=args.image_scaling,
    )
    loader = torch.utils.data.DataLoader(testset, batch_size=1, shuffle=False, num_workers=4, pin_memory=True)
    frame_rows = []
    total_start = time.time()
    coeff_ms = []
    render_ms = []
    total_ms = []
    for cam in loader:
        frame_start = time.time()
        cam = data_to_cam(cam, non_blocking=False)
        frame_id = int(cam["frame_id"])
        gaussians.smpl_poses = cam["pose"]
        gaussians.Th, gaussians.Rh = cam["Th"], cam["Rh"]

        t0 = time.time()
        _ = gaussians.get_encoded_feature
        torch.cuda.synchronize()
        t1 = time.time()
        image, alpha, info = gaussians.render(cam, background=background)
        torch.cuda.synchronize()
        t2 = time.time()

        image_np = (torch.clamp(image, min=0, max=1.0) * 255).byte().contiguous().cpu().numpy()
        gt = cam["image"]
        gt[~cam["mask"]] = background
        gt_np = (gt * 255).byte().contiguous().cpu().numpy()
        mask_np = cam["mask"].byte().contiguous().cpu().numpy() * 255

        write_image(out_dir / "result" / f"{frame_id:08d}.png", image_np)
        write_image(out_dir / "gt" / f"{frame_id:08d}.png", gt_np)
        write_image(out_dir / "mask" / f"{frame_id:08d}.png", mask_np)

        row = {
            "method": method,
            "frame_id": frame_id,
            "psnr": psnr(image_np, gt_np),
            "ssim": ssim_value(image_np, gt_np),
        }
        frame_rows.append(row)
        coeff_ms.append((t1 - t0) * 1000.0)
        render_ms.append((t2 - t1) * 1000.0)
        total_ms.append((time.time() - frame_start) * 1000.0)
    elapsed = time.time() - total_start
    return {
        "method": method,
        "frames": len(frame_rows),
        "psnr": float(np.mean([r["psnr"] for r in frame_rows])),
        "ssim": float(np.nanmean([r["ssim"] for r in frame_rows])),
        "lpips": float("nan"),
        "fid": float("nan"),
        "coeff_build_ms": float(np.mean(coeff_ms)),
        "render_ms": float(np.mean(render_ms)),
        "total_ms": float(np.mean(total_ms)),
        "fps": float(len(frame_rows) / elapsed),
        "elapsed_sec": elapsed,
        "frame_rows": frame_rows,
    }


def make_comparison_figure(render_root: Path, figure_path: Path, frame_id: int, methods: Sequence[str]) -> None:
    from PIL import Image, ImageDraw, ImageFont

    panels = []
    labels = []
    gt_path = render_root / "baseline" / "gt" / f"{frame_id:08d}.png"
    if gt_path.exists():
        panels.append(Image.open(gt_path).convert("RGB"))
        labels.append("GT")
    for method in methods:
        path = render_root / method / "result" / f"{frame_id:08d}.png"
        if path.exists():
            panels.append(Image.open(path).convert("RGB"))
            labels.append(method)
    if not panels:
        return
    target_h = 360
    resized = []
    for im in panels:
        w, h = im.size
        new_w = max(1, int(w * target_h / h))
        resized.append(im.resize((new_w, target_h)))
    label_h = 32
    total_w = sum(im.size[0] for im in resized)
    canvas = Image.new("RGB", (total_w, target_h + label_h), "white")
    draw = ImageDraw.Draw(canvas)
    x = 0
    for im, label in zip(resized, labels):
        canvas.paste(im, (x, label_h))
        draw.text((x + 8, 8), label, fill=(0, 0, 0))
        x += im.size[0]
    ensure_dir(figure_path.parent)
    canvas.save(figure_path)


def make_report(path: Path, summary: Dict) -> None:
    lines = []
    lines.append("# 大小 MLP 实验报告（120k checkpoint）")
    lines.append("")
    lines.append("## 实验配置")
    for key in ["repo_dir", "source_model_dir", "checkpoint", "data_dir", "num_train_poses", "num_eval_frames", "epochs", "batch_size", "device"]:
        lines.append(f"- {key}: `{summary.get(key)}`")
    lines.append("- training_mode: `Stage A coefficient distillation + render evaluation`")
    lines.append("")
    lines.append("## 资源与带宽")
    lines.append("| method | params | FP32 MB | FP16 MB | INT8 MB | peak MB/s@60(FP16) | reduction |")
    lines.append("|---|---:|---:|---:|---:|---:|---:|")
    for row in summary["resource_rows"]:
        lines.append(
            f"| {row['method']} | {row['param_count']} | {row['fp32_mb']:.3f} | {row['fp16_mb']:.3f} | "
            f"{row['int8_mb']:.3f} | {row['peak_bandwidth_MBps_60fps']:.1f} | {row['param_reduction_percent']:.2f}% |"
        )
    lines.append("")
    lines.append("## 渲染质量与速度")
    lines.append("| method | PSNR | SSIM | FPS | coeff MSE | coeff MAE | coeff ms | render ms | total ms |")
    lines.append("|---|---:|---:|---:|---:|---:|---:|---:|---:|")
    coeff_by_method = {r["method"]: r for r in summary["coeff_rows"]}
    for row in summary["render_rows"]:
        coeff = coeff_by_method.get(row["method"], {})
        lines.append(
            f"| {row['method']} | {row['psnr']:.4f} | {row['ssim']:.6f} | {row['fps']:.2f} | "
            f"{float(coeff.get('coeff_mse', 0.0)):.6f} | {float(coeff.get('coeff_mae', 0.0)):.6f} | "
            f"{row['coeff_build_ms']:.3f} | {row['render_ms']:.3f} | {row['total_ms']:.3f} |"
        )
    lines.append("")
    lines.append("## 结论")
    baseline = next((r for r in summary["render_rows"] if r["method"] == "baseline"), None)
    if baseline:
        for row in summary["render_rows"]:
            if row["method"] == "baseline":
                continue
            lines.append(
                f"- {row['method']}: PSNR drop {baseline['psnr'] - row['psnr']:.4f} dB, "
                f"SSIM drop {baseline['ssim'] - row['ssim']:.6f}."
            )
    lines.append("")
    lines.append("本轮没有修改原始 `mmlphuman` 源码；所有实验代码和产物均保存在独立实验目录。")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo_dir", default="/root/autodl-tmp/mmlphuman")
    parser.add_argument("--source_model_dir", default="/root/autodl-tmp/models/avrex_lbn1_full")
    parser.add_argument("--data_dir", default="/root/autodl-tmp/avatarrex_lbn1")
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/small_mlp_experiment")
    parser.add_argument("--num_train_poses", type=int, default=900)
    parser.add_argument("--num_eval_frames", type=int, default=80)
    parser.add_argument("--cam_id", type=int, default=1)
    parser.add_argument("--epochs", type=int, default=500)
    parser.add_argument("--batch_size", type=int, default=64)
    parser.add_argument("--lr", type=float, default=1e-3)
    parser.add_argument("--seed", type=int, default=2026)
    args_ns = parser.parse_args()

    torch.manual_seed(args_ns.seed)
    np.random.seed(args_ns.seed)
    repo_dir = Path(args_ns.repo_dir)
    source_model_dir = Path(args_ns.source_model_dir)
    experiment_dir = ensure_dir(Path(args_ns.experiment_dir))
    results_dir = ensure_dir(experiment_dir / "results")
    render_root = ensure_dir(experiment_dir / "renders")
    figures_dir = ensure_dir(experiment_dir / "figures")
    code_dir = ensure_dir(experiment_dir / "代码")
    student_dir = ensure_dir(experiment_dir / "student_checkpoints")
    source_copy = ensure_dir(experiment_dir / "source_model_files")
    install_dependency_stubs(repo_dir, experiment_dir)

    this_file = Path(__file__).resolve()
    shutil.copy2(this_file, code_dir / this_file.name)
    for name in ["config.yaml", "cameras.json", "poses.json", "chkpnt120000.pth"]:
        src = source_model_dir / name
        if src.exists() and name != "chkpnt120000.pth":
            shutil.copy2(src, source_copy / name)

    original_get_encoded, _ = patch_gaussian_model(repo_dir)
    OmegaConf, get_dataset_type, data_to_cam, load_model, interpolate_skinningfield, init_smpl_pose = load_project_objects(repo_dir)
    init_smpl_pose()
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    print(f"device={device}", flush=True)

    short_config = experiment_dir / "config_small_mlp_eval.yaml"
    cfg_args = OmegaConf.load(str(source_model_dir / "config.yaml"))
    cfg_args.test.num_frame = int(args_ns.num_eval_frames)
    cfg_args.test.cam_ids = [int(args_ns.cam_id)]
    OmegaConf.save(cfg_args, str(short_config))
    cfg_args.data_dir = args_ns.data_dir

    print("loading teacher model", flush=True)
    gaussians = load_model(str(source_model_dir))
    gaussians.is_test = False
    attach_weights_grid_info(gaussians, Path(args_ns.data_dir), device)
    anchor_part_id = build_anchor_part_id(gaussians, interpolate_skinningfield).to(device)
    save_json(results_dir / "anchor_part_counts.json", {
        str(pid): int((anchor_part_id == pid).sum().item()) for pid in range(NUM_PARTS)
    })

    poses = collect_pose_tensor(gaussians, args_ns.num_train_poses)
    print(f"training poses={len(poses)}", flush=True)
    teacher_cache = results_dir / f"teacher_coeffs_{len(poses)}.pt"
    if teacher_cache.exists():
        teacher = torch.load(teacher_cache, map_location="cpu")
    else:
        teacher = extract_teacher_coeffs(gaussians, poses, original_get_encoded, device)
        torch.save(teacher, teacher_cache)

    resource_rows = model_size_rows(CONFIGS, device, anchor_part_id)
    write_csv(results_dir / "small_mlp_resource_summary.csv", resource_rows)

    coeff_rows = [{"method": "baseline", "coeff_mse": 0.0, "coeff_mae": 0.0, "train_seconds": 0.0}]
    students: Dict[str, PartTrunkAnchorAdapter] = {}
    for cfg in CONFIGS:
        student, coeff_summary = train_student(
            cfg,
            poses,
            teacher,
            anchor_part_id,
            device,
            epochs=args_ns.epochs,
            batch_size=args_ns.batch_size,
            lr=args_ns.lr,
        )
        students[cfg.name] = student
        coeff_rows.append({k: v for k, v in coeff_summary.items() if k != "history"})
        torch.save(
            {
                "config": cfg.__dict__,
                "state_dict": student.state_dict(),
                "coeff_summary": coeff_summary,
                "anchor_part_id": anchor_part_id.detach().cpu(),
            },
            student_dir / f"{cfg.name}.pth",
        )
        save_json(results_dir / f"{cfg.name}_train_history.json", coeff_summary)
    write_csv(results_dir / "small_mlp_coeff_metrics.csv", coeff_rows)

    background = torch.as_tensor(np.array(cfg_args.background)).float().cuda()
    render_rows = []
    frame_rows_all = []
    for method, student in [("baseline", None)] + [(cfg.name, students[cfg.name]) for cfg in CONFIGS]:
        print(f"rendering {method}", flush=True)
        # Reload the model for each method so caches and learned attributes do not leak.
        gaussians_render = load_model(str(source_model_dir))
        gaussians_render.is_test = False
        attach_weights_grid_info(gaussians_render, Path(args_ns.data_dir), device)
        row = render_method(
            method,
            gaussians_render,
            cfg_args,
            get_dataset_type,
            data_to_cam,
            render_root / method,
            background,
            student,
            anchor_part_id,
            device,
        )
        frame_rows = row.pop("frame_rows")
        render_rows.append(row)
        frame_rows_all.extend(frame_rows)
        write_csv(results_dir / f"per_image_metrics_{method}.csv", frame_rows)
        del gaussians_render
        torch.cuda.empty_cache()

    baseline_render = next(r for r in render_rows if r["method"] == "baseline")
    for row in render_rows:
        row["psnr_drop_vs_baseline"] = baseline_render["psnr"] - row["psnr"]
        row["ssim_drop_vs_baseline"] = baseline_render["ssim"] - row["ssim"]
        resource = next((r for r in resource_rows if r["method"] == row["method"]), None)
        if resource:
            row.update({
                "param_count": resource["param_count"],
                "fp32_mb": resource["fp32_mb"],
                "fp16_mb": resource["fp16_mb"],
                "int8_mb": resource["int8_mb"],
                "peak_weight_mb_per_frame": resource["peak_weight_mb_per_frame"],
                "avg_weight_mb_per_frame": resource["avg_weight_mb_per_frame"],
                "peak_bandwidth_MBps_60fps": resource["peak_bandwidth_MBps_60fps"],
            })
    write_csv(results_dir / "small_mlp_render_metrics.csv", render_rows)

    for frame_id in [0, 20, 40, 60]:
        make_comparison_figure(
            render_root,
            figures_dir / f"comparison_{frame_id:08d}.png",
            frame_id,
            ["baseline", "smallmlp_safe", "smallmlp_medium", "smallmlp_aggressive"],
        )

    summary = {
        "repo_dir": str(repo_dir),
        "source_model_dir": str(source_model_dir),
        "checkpoint": str(source_model_dir / "chkpnt120000.pth"),
        "data_dir": args_ns.data_dir,
        "num_train_poses": args_ns.num_train_poses,
        "num_eval_frames": args_ns.num_eval_frames,
        "epochs": args_ns.epochs,
        "batch_size": args_ns.batch_size,
        "device": str(device),
        "resource_rows": resource_rows,
        "coeff_rows": coeff_rows,
        "render_rows": render_rows,
    }
    save_json(results_dir / "small_mlp_summary.json", summary)
    make_report(experiment_dir / "实验报告-大小MLP-120k.md", summary)
    make_report(experiment_dir / "SmallMLP_Experiment_Report.md", summary)
    print(json.dumps(summary, ensure_ascii=False, indent=2), flush=True)


if __name__ == "__main__":
    main()

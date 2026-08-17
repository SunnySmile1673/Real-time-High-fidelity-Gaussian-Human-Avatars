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


SPLITS = {
    "train_distill": (0, 1900),
    "paper_test_cam00": (0, 499),
}

PART_NAMES = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]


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
        "fp32_weight_MB_per_frame": fp32_mb,
        "fp16_weight_MB_per_frame": fp16_mb,
        "int8_weight_MB_per_frame": int8_mb,
        "theoretical_fp16_weight_MBps_at_60fps": fp16_mb * 60.0,
        "param_reduction_percent": (1.0 - param_count / BASELINE_PARAM_COUNT) * 100.0,
        "theoretical_reduction_vs_baseline": BASELINE_PARAM_COUNT / param_count,
        "avg_weight_mb_per_frame": fp16_mb,
        "peak_weight_mb_per_frame": fp16_mb,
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


def split_frame_ids(split_name: str) -> List[int]:
    start, end = SPLITS[split_name]
    return list(range(start, end + 1))


def build_train_frame_ids(mode: str, num_frames: int) -> Tuple[List[int], Dict]:
    if mode == "original_0_899":
        frame_ids = split_frame_ids("train_distill")
        return frame_ids, {
            "name": "original_0_899",
            "description": "frames 00000000-00000899, continuous 900-pose distillation set",
            "start": 0,
            "end": 899,
            "stride": 1,
            "num_frames": len(frame_ids),
        }
    if mode == "stride3_full":
        frame_ids = list(range(0, int(num_frames), 3))
        return frame_ids, {
            "name": "stride3_full",
            "description": "full subject02 pose sequence sampled every 3 frames; offline sequence-specific distillation",
            "start": 0,
            "end": int(frame_ids[-1]) if frame_ids else -1,
            "stride": 3,
            "num_frames": len(frame_ids),
        }
    if mode == "first2000_stride2":
        limit = min(2000, int(num_frames))
        frame_ids = list(range(0, limit, 2))
        return frame_ids, {
            "name": "first2000_stride2",
            "description": "frames 00000000-00001999 sampled every 2 frames; extrapolation is evaluated after frame 00002000",
            "start": 0,
            "end": int(frame_ids[-1]) if frame_ids else -1,
            "stride": 2,
            "num_frames": len(frame_ids),
            "source_range_start": 0,
            "source_range_end": limit - 1,
        }
    if mode == "teacher_train_0_1900":
        limit = min(1901, int(num_frames))
        frame_ids = list(range(0, limit, 1))
        return frame_ids, {
            "name": "teacher_train_0_1900",
            "description": "frames 00000000-00001900, identical to the current white_jacket_man cam00 teacher training frame range",
            "start": 0,
            "end": int(frame_ids[-1]) if frame_ids else -1,
            "stride": 1,
            "num_frames": len(frame_ids),
            "source_range_start": 0,
            "source_range_end": limit - 1,
        }
    raise ValueError(f"Unknown train pose mode: {mode}")


def load_subject_pose63(data_dir: Path) -> torch.Tensor:
    smpl_path = data_dir / "smpl_params.npz"
    if not smpl_path.exists():
        raise FileNotFoundError(f"Missing smpl params: {smpl_path}")
    params = np.load(smpl_path)
    body_pose = params["body_pose"].astype(np.float32)
    if body_pose.ndim != 2 or body_pose.shape[1] != 63:
        raise ValueError(f"Expected body_pose [N,63], got {body_pose.shape}")
    return torch.from_numpy(body_pose)


def summarize_values(values: Sequence[float]) -> Dict[str, float]:
    arr = np.asarray(values, dtype=np.float64)
    if arr.size == 0:
        return {"mean": float("nan"), "median": float("nan"), "p95": float("nan"), "max": float("nan")}
    return {
        "mean": float(np.mean(arr)),
        "median": float(np.median(arr)),
        "p95": float(np.percentile(arr, 95)),
        "max": float(np.max(arr)),
    }


@torch.no_grad()
def predict_student_coeffs(
    student: nn.Module,
    poses: torch.Tensor,
    anchor_part_id: torch.Tensor,
    device: torch.device,
    batch_size: int = 64,
) -> torch.Tensor:
    out = []
    student.eval()
    for start in range(0, poses.shape[0], batch_size):
        batch = poses[start : start + batch_size].to(device)
        out.append(student(batch, anchor_part_id.to(device)).detach().cpu())
    return torch.cat(out, dim=0)


def coeff_metrics_for_split(
    split_name: str,
    frame_ids: Sequence[int],
    teacher_by_frame: Dict[int, torch.Tensor],
    pred_by_frame: Dict[int, torch.Tensor],
    anchor_part_id: torch.Tensor,
) -> Tuple[Dict, List[Dict]]:
    per_frame = []
    errors = []
    for frame_id in frame_ids:
        target = teacher_by_frame[int(frame_id)]
        pred = pred_by_frame[int(frame_id)]
        diff = pred - target
        mse = float(torch.mean(diff ** 2).item())
        mae = float(torch.mean(torch.abs(diff)).item())
        row = {
            "split": split_name,
            "frame_id": int(frame_id),
            "coeff_mse": mse,
            "coeff_mae": mae,
        }
        row.update(per_part_errors(pred[None], target[None], anchor_part_id.cpu()))
        per_frame.append(row)
        errors.append(mse)
    stats = summarize_values(errors)
    worst_idx = int(np.argmax(np.asarray(errors))) if errors else 0
    summary = {
        "split": split_name,
        "coeff_mse_mean": stats["mean"],
        "coeff_mae_mean": float(np.mean([r["coeff_mae"] for r in per_frame])) if per_frame else float("nan"),
        "coeff_mse_median": stats["median"],
        "coeff_mse_p95": stats["p95"],
        "coeff_mse_max": stats["max"],
        "worst_frame_id": int(frame_ids[worst_idx]) if frame_ids else -1,
    }
    for part in PART_NAMES:
        key = f"{part}_coeff_mse"
        vals = [r[key] for r in per_frame if not math.isnan(float(r[key]))]
        summary[key] = float(np.mean(vals)) if vals else float("nan")
    return summary, per_frame


def temporal_metrics_for_split(
    split_name: str,
    frame_ids: Sequence[int],
    teacher_by_frame: Dict[int, torch.Tensor],
    pred_by_frame: Dict[int, torch.Tensor],
) -> Tuple[Dict, List[Dict]]:
    rows = []
    values = []
    for prev_id, frame_id in zip(frame_ids[:-1], frame_ids[1:]):
        teacher_delta = teacher_by_frame[int(frame_id)] - teacher_by_frame[int(prev_id)]
        pred_delta = pred_by_frame[int(frame_id)] - pred_by_frame[int(prev_id)]
        err = float(torch.mean((pred_delta - teacher_delta) ** 2).item())
        rows.append({
            "split": split_name,
            "prev_frame_id": int(prev_id),
            "frame_id": int(frame_id),
            "temporal_coeff_delta_mse": err,
        })
        values.append(err)
    stats = summarize_values(values)
    worst_idx = int(np.argmax(np.asarray(values))) if values else 0
    summary = {
        "split": split_name,
        "temporal_delta_mse_mean": stats["mean"],
        "temporal_delta_mse_median": stats["median"],
        "temporal_delta_mse_p95": stats["p95"],
        "temporal_delta_mse_max": stats["max"],
        "worst_frame_pair": (
            f"{rows[worst_idx]['prev_frame_id']}-{rows[worst_idx]['frame_id']}" if rows else ""
        ),
    }
    return summary, rows


def configure_split_args(cfg_args, split_name: str, cam_id: int):
    start, end = SPLITS[split_name]
    cfg_args.test.begin_ith_frame = int(start)
    cfg_args.test.num_frame = int(end - start + 1)
    cfg_args.test.frame_interval = 1
    cfg_args.test.cam_ids = [int(cam_id)]
    return cfg_args


def add_render_drops(per_frame_rows: List[Dict]) -> Tuple[List[Dict], Dict[str, Dict[int, Dict]]]:
    by_method: Dict[str, Dict[int, Dict]] = {}
    for row in per_frame_rows:
        by_method.setdefault(row["method"], {})[int(row["frame_id"])] = row
    baseline = by_method.get("baseline", {})
    for row in per_frame_rows:
        base = baseline.get(int(row["frame_id"]))
        if base is None:
            row["psnr_drop_vs_baseline"] = float("nan")
            row["ssim_drop_vs_baseline"] = float("nan")
        else:
            row["psnr_drop_vs_baseline"] = float(base["psnr"]) - float(row["psnr"])
            row["ssim_drop_vs_baseline"] = float(base["ssim"]) - float(row["ssim"])
    return per_frame_rows, by_method


def summarize_render_split(split_name: str, method: str, rows: Sequence[Dict]) -> Dict:
    psnrs = [float(r["psnr"]) for r in rows]
    ssims = [float(r["ssim"]) for r in rows]
    psnr_drops = [float(r.get("psnr_drop_vs_baseline", 0.0)) for r in rows]
    ssim_drops = [float(r.get("ssim_drop_vs_baseline", 0.0)) for r in rows]
    psnr_drop_stats = summarize_values(psnr_drops)
    worst_idx = int(np.argmax(np.asarray(psnr_drops))) if psnr_drops else 0
    return {
        "split": split_name,
        "method": method,
        "frames": len(rows),
        "psnr_mean": float(np.mean(psnrs)) if psnrs else float("nan"),
        "ssim_mean": float(np.nanmean(ssims)) if ssims else float("nan"),
        "psnr_drop_vs_baseline_mean": psnr_drop_stats["mean"],
        "psnr_drop_vs_baseline_p95": psnr_drop_stats["p95"],
        "psnr_drop_vs_baseline_max": psnr_drop_stats["max"],
        "ssim_drop_vs_baseline_mean": float(np.nanmean(ssim_drops)) if ssim_drops else float("nan"),
        "worst_frame_id_by_psnr_drop": int(rows[worst_idx]["frame_id"]) if rows else -1,
        "fps": float(np.mean([float(r.get("fps", float("nan"))) for r in rows])) if rows else float("nan"),
    }


def make_side_by_side(render_root: Path, split_name: str, frame_id: int, out_path: Path) -> None:
    from PIL import Image, ImageDraw

    methods = ["baseline", "smallmlp_safe", "smallmlp_medium", "smallmlp_aggressive"]
    panels = []
    labels = []
    gt_path = render_root / "baseline" / split_name / "gt" / f"{frame_id:08d}.png"
    if gt_path.exists():
        panels.append(Image.open(gt_path).convert("RGB"))
        labels.append("GT")
    for method in methods:
        p = render_root / method / split_name / "result" / f"{frame_id:08d}.png"
        if p.exists():
            panels.append(Image.open(p).convert("RGB"))
            labels.append(method.replace("smallmlp_", ""))
    if not panels:
        return
    target_h = 320
    resized = []
    for im in panels:
        w, h = im.size
        resized.append(im.resize((max(1, int(w * target_h / h)), target_h)))
    label_h = 34
    total_w = sum(im.size[0] for im in resized)
    canvas = Image.new("RGB", (total_w, target_h + label_h), "white")
    draw = ImageDraw.Draw(canvas)
    x = 0
    for im, label in zip(resized, labels):
        canvas.paste(im, (x, label_h))
        draw.text((x + 8, 10), label, fill=(30, 30, 30))
        x += im.size[0]
    ensure_dir(out_path.parent)
    canvas.save(out_path)


def make_paper_style_figures(out_dir: Path, resource_rows: Sequence[Dict], render_rows: Sequence[Dict], coeff_rows: Sequence[Dict], temporal_rows: Sequence[Dict]) -> None:
    import matplotlib.pyplot as plt

    ensure_dir(out_dir)
    plt.rcParams.update({
        "font.family": "DejaVu Sans",
        "font.size": 9,
        "axes.linewidth": 0.8,
        "axes.spines.top": False,
        "axes.spines.right": False,
        "figure.facecolor": "white",
        "axes.facecolor": "white",
        "savefig.facecolor": "white",
    })
    colors = {
        "baseline": "#4D4D4D",
        "smallmlp_safe": "#3775BA",
        "smallmlp_medium": "#8BCF8B",
        "smallmlp_aggressive": "#B64342",
    }

    methods = ["baseline", "smallmlp_safe", "smallmlp_medium", "smallmlp_aggressive"]
    labels = ["Baseline", "Safe", "Medium", "Aggressive"]
    res_by = {r["method"]: r for r in resource_rows}
    fig, ax = plt.subplots(figsize=(5.8, 3.0))
    vals = [res_by[m]["fp16_weight_MB_per_frame"] for m in methods]
    ax.bar(labels, vals, color=[colors[m] for m in methods], edgecolor="#333333", linewidth=0.5)
    ax.set_ylabel("FP16 weight stream (MB/frame)")
    ax.set_title("MLP Weight Bandwidth Footprint")
    ax.set_yscale("log")
    for i, v in enumerate(vals):
        ax.text(i, v * 1.12, f"{v:.2f}", ha="center", va="bottom", fontsize=8)
    fig.tight_layout()
    for ext in ["png", "pdf", "svg"]:
        fig.savefig(out_dir / f"fig01_fp16_weight_stream.{ext}", dpi=300)
    plt.close(fig)

    eval_split_order = [name for name in SPLITS.keys() if name != "train_distill"]
    primary_split = "paper_test_cam00" if "paper_test_cam00" in eval_split_order else (eval_split_order[0] if eval_split_order else "")
    main_rows = [r for r in render_rows if r["split"] == primary_split]
    if main_rows:
        by = {r["method"]: r for r in main_rows}
        fig, ax = plt.subplots(figsize=(5.8, 3.0))
        vals = [by[m]["psnr_drop_vs_baseline_mean"] for m in methods if m in by]
        labs = [labels[methods.index(m)] for m in methods if m in by]
        cols = [colors[m] for m in methods if m in by]
        ax.bar(labs, vals, color=cols, edgecolor="#333333", linewidth=0.5)
        ax.axhline(0.8, color="#3775BA", linestyle="--", linewidth=1.0, label="safe target")
        ax.axhline(1.3, color="#8BCF8B", linestyle="--", linewidth=1.0, label="medium target")
        ax.set_ylabel("PSNR drop vs baseline (dB)")
        ax.set_title("Primary Render Quality")
        ax.legend(frameon=False, fontsize=8)
        fig.tight_layout()
        for ext in ["png", "pdf", "svg"]:
            fig.savefig(out_dir / f"fig02_main_psnr_drop.{ext}", dpi=300)
        plt.close(fig)

    split_order = eval_split_order
    fig, ax = plt.subplots(figsize=(7.0, 3.4))
    width = 0.22
    xs = np.arange(len(split_order))
    for offset, method in zip([-width, 0, width], ["smallmlp_safe", "smallmlp_medium", "smallmlp_aggressive"]):
        vals = []
        for split in split_order:
            match = [r for r in coeff_rows if r["split"] == split and r["method"] == method]
            vals.append(match[0]["coeff_mse_mean"] if match else float("nan"))
        ax.bar(xs + offset, vals, width=width, label=method.replace("smallmlp_", ""), color=colors[method], edgecolor="#333333", linewidth=0.4)
    ax.set_xticks(xs, [s.replace("_", "\n") for s in split_order])
    ax.set_ylabel("Coefficient MSE")
    ax.set_title("Coefficient Generalization Across Pose Splits")
    ax.set_yscale("log")
    ax.legend(frameon=False, ncol=3, fontsize=8)
    fig.tight_layout()
    for ext in ["png", "pdf", "svg"]:
        fig.savefig(out_dir / f"fig03_coeff_generalization.{ext}", dpi=300)
    plt.close(fig)

    fig, ax = plt.subplots(figsize=(7.0, 3.4))
    for offset, method in zip([-width, 0, width], ["smallmlp_safe", "smallmlp_medium", "smallmlp_aggressive"]):
        vals = []
        for split in split_order:
            match = [r for r in temporal_rows if r["split"] == split and r["method"] == method]
            vals.append(match[0]["temporal_delta_mse_p95"] if match else float("nan"))
        ax.bar(xs + offset, vals, width=width, label=method.replace("smallmlp_", ""), color=colors[method], edgecolor="#333333", linewidth=0.4)
    ax.set_xticks(xs, [s.replace("_", "\n") for s in split_order])
    ax.set_ylabel("Temporal delta MSE p95")
    ax.set_title("Temporal Stability")
    ax.set_yscale("log")
    ax.legend(frameon=False, ncol=3, fontsize=8)
    fig.tight_layout()
    for ext in ["png", "pdf", "svg"]:
        fig.savefig(out_dir / f"fig04_temporal_p95.{ext}", dpi=300)
    plt.close(fig)


def make_generalization_report(path: Path, summary: Dict) -> None:
    lines = []
    lines.append("# 实验报告-大小MLP泛化验证-v2")
    lines.append("")
    lines.append("## 1. 实验目的")
    lines.append("验证“少量部位级大 MLP + 每个 anchor 小 adapter”是否能在不读取原始 300 个大 MLP 权重的情况下，降低姿势到高斯参数阶段的理论权重带宽，并检查这种压缩在未见连续动作上的系数误差、渲染质量和时间稳定性。")
    lines.append("")
    lines.append("## 2. 数据划分")
    train_desc = summary.get("train_distill_manifest", {})
    if train_desc:
        lines.append(
            f"- `train_distill`: `{train_desc.get('description')}`，"
            f"{int(train_desc.get('num_frames', 0))} 帧，用途：小 MLP 片外蒸馏训练"
        )
    else:
        start, end = SPLITS["train_distill"]
        lines.append(f"- `train_distill`: `{start:08d}`-`{end:08d}`，{end - start + 1} 帧，用途：小 MLP 蒸馏训练")
    for name in ["train_fit_probe", "near_heldout", "main_heldout_motion", "stress_heldout_motion"]:
        start, end = SPLITS[name]
        lines.append(f"- `{name}`: `{start:08d}`-`{end:08d}`，{end - start + 1} 帧，用途：评估")
    lines.append("")
    if train_desc.get("name") == "stride3_full":
        lines.append("注意：本轮采用全序列每 3 帧取 1 帧做片外蒸馏，目的是验证已知动作序列场景下连续采样对保真度的收益；它不再是严格未见 pose 泛化实验。")
    elif train_desc.get("name") == "first2000_stride2":
        lines.append("注意：本轮只用前 2000 帧中的偶数帧做片外蒸馏；`near_heldout`、`main_heldout_motion`、`stress_heldout_motion` 均位于 2000 帧之后，用于观察时间外推质量。")
    else:
        lines.append("注意：`near_heldout`、`main_heldout_motion`、`stress_heldout_motion` 没有用于训练或调参；报告结论以 `main_heldout_motion` 为核心。")
    lines.append("")
    lines.append("## 3. 结构设置")
    lines.append("- baseline：300 个原始大 MLP，每个 anchor 一个独立 5 层 MLP，理论 FP16 权重流为 182.034 MB/frame。")
    lines.append("- safe：6 个部位 trunk `63-256-256-128`，300 个 adapter `128-64-30`。")
    lines.append("- medium：6 个部位 trunk `63-192-128`，300 个 adapter `128-32-30`。")
    lines.append("- aggressive：6 个部位 trunk `63-128`，300 个 adapter `128-16-30`。")
    lines.append("")
    lines.append("## 4. 资源与理论带宽")
    lines.append("| method | params | FP16 MB/frame | FP16 MB/s @60FPS | reduction vs baseline |")
    lines.append("|---|---:|---:|---:|---:|")
    for row in summary["resource_rows"]:
        lines.append(f"| {row['method']} | {row['param_count']} | {row['fp16_weight_MB_per_frame']:.3f} | {row['theoretical_fp16_weight_MBps_at_60fps']:.1f} | {row['theoretical_reduction_vs_baseline']:.2f}x |")
    lines.append("")
    lines.append("这里的带宽只表示 MLP 权重若按帧流式读取时的理论权重流量，不等同于完整渲染系统的端到端显存/片外带宽。")
    lines.append("")
    lines.append("## 5. 主评估段结果（main_heldout_motion）")
    main_render = [r for r in summary["render_rows"] if r["split"] == "main_heldout_motion"]
    if main_render:
        lines.append("| method | PSNR | SSIM | PSNR drop | PSNR drop p95 | worst frame |")
        lines.append("|---|---:|---:|---:|---:|---:|")
        for row in main_render:
            lines.append(f"| {row['method']} | {row['psnr_mean']:.4f} | {row['ssim_mean']:.6f} | {row['psnr_drop_vs_baseline_mean']:.4f} | {row['psnr_drop_vs_baseline_p95']:.4f} | {row['worst_frame_id_by_psnr_drop']} |")
    lines.append("")
    main_coeff = [r for r in summary["coeff_rows"] if r["split"] == "main_heldout_motion"]
    if main_coeff:
        lines.append("| method | coeff MSE mean | coeff MSE p95 | temporal p95 |")
        lines.append("|---|---:|---:|---:|")
        temporal_by = {(r["split"], r["method"]): r for r in summary["temporal_rows"]}
        for row in main_coeff:
            tr = temporal_by.get((row["split"], row["method"]), {})
            lines.append(f"| {row['method']} | {row['coeff_mse_mean']:.6g} | {row['coeff_mse_p95']:.6g} | {float(tr.get('temporal_delta_mse_p95', float('nan'))):.6g} |")
    lines.append("")
    lines.append("## 6. 结论")
    verdicts = summary.get("verdicts", [])
    for item in verdicts:
        lines.append(f"- {item}")
    lines.append("")
    lines.append("## 7. 产物位置")
    lines.append("- CSV：`results_generalization_v2/` 与 `整理结果/csv/`")
    lines.append("- 渲染图：`renders_generalization_v2/`")
    lines.append("- 论文风格图表：`整理结果/figures_paper_style/`")
    lines.append("- 实验代码备份：`代码/`")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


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


def make_paper_config_report(path: Path, summary: Dict) -> None:
    primary_split = "paper_test_cam00"
    lines = [
        "# 实验报告-大小MLP-paper配置固定相机验证",
        "",
        "## 1. 实验目的",
        "本实验验证“6 个部位级大 MLP + 300 个 anchor 小 adapter”是否能在固定相机应用场景下替代原始 300 个大 MLP 的逐帧权重读取。主模型使用服务器上已有的 white_jacket_man 12w checkpoint；蒸馏训练帧与该主模型训练帧保持一致，测试帧按该主模型配置中的固定相机测试集执行。",
        "",
        "## 2. 数据划分",
    ]
    train_desc = summary.get("train_distill_manifest", {})
    lines.append(
        f"- `train_distill`: {train_desc.get('description', 'frames 00000000-00001900')}，"
        f"{int(train_desc.get('num_frames', summary.get('distill_frames', 0)))} 帧，用途：小 MLP 片外蒸馏训练。"
    )
    for name in [n for n in SPLITS.keys() if n != "train_distill"]:
        start, end = SPLITS[name]
        lines.append(f"- `{name}`: `{start:08d}`-`{end:08d}`，{end - start + 1} 帧，cam00，用途：固定相机测试。")
    lines += [
        "",
        "注意：本轮不是严格 novel-pose 外推实验，而是对齐当前固定相机 teacher 的训练/测试配置，重点考察大小 MLP 对 teacher 行为的压缩保真度。",
        "",
        "## 3. 结构设置",
        "- baseline：300 个原始大 MLP，每个 anchor 一个独立 5 层 MLP，理论 FP16 权重流为 182.034 MB/frame。",
        "- safe：6 个部位 trunk `63-256-256-128`，300 个 adapter `128-64-30`。",
        "- medium：6 个部位 trunk `63-192-128`，300 个 adapter `128-32-30`。",
        "- aggressive：6 个部位 trunk `63-128`，300 个 adapter `128-16-30`。",
        "",
        "## 4. 资源与理论带宽",
        "| method | params | FP16 MB/frame | FP16 MB/s @60FPS | reduction vs baseline |",
        "|---|---:|---:|---:|---:|",
    ]
    for row in summary["resource_rows"]:
        lines.append(
            f"| {row['method']} | {row['param_count']} | {row['fp16_weight_MB_per_frame']:.3f} | "
            f"{row['theoretical_fp16_weight_MBps_at_60fps']:.1f} | {row['theoretical_reduction_vs_baseline']:.2f}x |"
        )
    lines += [
        "",
        "这里的带宽只表示 MLP 权重若按帧流式读取时的理论权重流量，不等同于完整渲染系统的端到端显存/片外带宽。",
        "",
        f"## 5. 主评估段结果（{primary_split}）",
    ]
    main_render = [r for r in summary["render_rows"] if r["split"] == primary_split]
    if main_render:
        lines += [
            "| method | PSNR | SSIM | PSNR drop | PSNR drop p95 | worst frame |",
            "|---|---:|---:|---:|---:|---:|",
        ]
        for row in main_render:
            lines.append(
                f"| {row['method']} | {row['psnr_mean']:.4f} | {row['ssim_mean']:.6f} | "
                f"{row['psnr_drop_vs_baseline_mean']:.4f} | {row['psnr_drop_vs_baseline_p95']:.4f} | "
                f"{row['worst_frame_id_by_psnr_drop']} |"
            )
    main_coeff = [r for r in summary["coeff_rows"] if r["split"] == primary_split]
    if main_coeff:
        lines += [
            "",
            "| method | coeff MSE mean | coeff MSE p95 | temporal p95 |",
            "|---|---:|---:|---:|",
        ]
        temporal_by = {(r["split"], r["method"]): r for r in summary["temporal_rows"]}
        for row in main_coeff:
            tr = temporal_by.get((row["split"], row["method"]), {})
            lines.append(
                f"| {row['method']} | {row['coeff_mse_mean']:.6g} | {row['coeff_mse_p95']:.6g} | "
                f"{float(tr.get('temporal_delta_mse_p95', float('nan'))):.6g} |"
            )
    lines += [
        "",
        "## 6. 结论",
    ]
    for item in summary.get("verdicts", []):
        lines.append(f"- {item}")
    lines += [
        "",
        "## 7. 产物位置",
        "- CSV：`results_generalization_v2/` 与 `整理结果/csv/`",
        "- 渲染图：`renders_generalization_v2/`",
        "- 论文风格图表：`整理结果/figures_paper_style/`",
        "- 实验代码备份：`代码/`",
    ]
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo_dir", default="/root/autodl-tmp/mmlphuman")
    parser.add_argument("--source_model_dir", default="/root/autodl-tmp/models/avrex_lbn1_full")
    parser.add_argument("--data_dir", default="/root/autodl-tmp/dataset/subject02/subject02")
    parser.add_argument("--weights_grid_dir", default="/root/autodl-tmp/avatarrex_lbn1")
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/small_mlp_generalization_v2")
    parser.add_argument("--cam_id", type=int, default=0)
    parser.add_argument("--epochs", type=int, default=350)
    parser.add_argument("--batch_size", type=int, default=64)
    parser.add_argument("--lr", type=float, default=1e-3)
    parser.add_argument("--seed", type=int, default=2026)
    parser.add_argument("--skip_render", action="store_true")
    parser.add_argument("--train_pose_mode", choices=["original_0_899", "stride3_full", "first2000_stride2", "teacher_train_0_1900"], default="teacher_train_0_1900")
    args_ns = parser.parse_args()

    torch.manual_seed(args_ns.seed)
    np.random.seed(args_ns.seed)
    repo_dir = Path(args_ns.repo_dir)
    source_model_dir = Path(args_ns.source_model_dir)
    data_dir = Path(args_ns.data_dir)
    weights_grid_dir = Path(args_ns.weights_grid_dir)
    experiment_dir = ensure_dir(Path(args_ns.experiment_dir))
    results_dir = ensure_dir(experiment_dir / "results_generalization_v2")
    render_root = ensure_dir(experiment_dir / "renders_generalization_v2")
    figures_dir = ensure_dir(experiment_dir / "figures")
    code_dir = ensure_dir(experiment_dir / "代码")
    tidy_csv_dir = ensure_dir(experiment_dir / "整理结果" / "csv")
    paper_fig_dir = ensure_dir(experiment_dir / "整理结果" / "figures_paper_style")
    student_dir = ensure_dir(results_dir / "checkpoints")
    source_copy = ensure_dir(experiment_dir / "source_model_files")
    install_dependency_stubs(repo_dir, experiment_dir)

    this_file = Path(__file__).resolve()
    code_copy = (code_dir / this_file.name).resolve()
    if this_file != code_copy:
        shutil.copy2(this_file, code_copy)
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
    cfg_args.test.cam_ids = [int(args_ns.cam_id)]
    OmegaConf.save(cfg_args, str(short_config))
    cfg_args.data_dir = str(data_dir)

    print("loading teacher model", flush=True)
    gaussians = load_model(str(source_model_dir))
    gaussians.is_test = False
    attach_weights_grid_info(gaussians, weights_grid_dir, device)
    anchor_part_id = build_anchor_part_id(gaussians, interpolate_skinningfield).to(device)
    save_json(results_dir / "anchor_part_counts.json", {
        str(pid): int((anchor_part_id == pid).sum().item()) for pid in range(NUM_PARTS)
    })
    split_manifest = {
        name: {"start": start, "end": end, "num_frames": end - start + 1}
        for name, (start, end) in SPLITS.items()
    }

    all_pose63 = load_subject_pose63(data_dir)
    train_frame_ids, train_manifest = build_train_frame_ids(args_ns.train_pose_mode, all_pose63.shape[0])
    split_manifest["train_distill_actual"] = train_manifest
    save_json(results_dir / "split_manifest.json", split_manifest)
    eval_split_names = [name for name in SPLITS.keys() if name != "train_distill"]
    required_frame_ids = sorted(set(train_frame_ids + [f for split in eval_split_names for f in split_frame_ids(split)]))
    max_required = max(required_frame_ids)
    if max_required >= all_pose63.shape[0]:
        raise ValueError(f"Dataset has {all_pose63.shape[0]} frames, but split requires {max_required}")
    poses_required = all_pose63[required_frame_ids].float()
    print(f"distill frames={len(train_frame_ids)} required frames={len(required_frame_ids)}", flush=True)

    teacher_cache = results_dir / f"teacher_coeffs_subject02_{required_frame_ids[0]}_{required_frame_ids[-1]}_{len(required_frame_ids)}.pt"
    if teacher_cache.exists():
        teacher_required = torch.load(teacher_cache, map_location="cpu")
    else:
        teacher_required = extract_teacher_coeffs(gaussians, poses_required, original_get_encoded, device)
        torch.save(teacher_required, teacher_cache)
    teacher_by_frame = {int(fid): teacher_required[i] for i, fid in enumerate(required_frame_ids)}
    train_indices = [required_frame_ids.index(fid) for fid in train_frame_ids]
    poses_train = poses_required[train_indices]
    teacher_train = teacher_required[train_indices]

    resource_rows = model_size_rows(CONFIGS, device, anchor_part_id)
    write_csv(results_dir / "resource_summary.csv", resource_rows)
    write_csv(tidy_csv_dir / "resource_summary.csv", resource_rows)

    students: Dict[str, PartTrunkAnchorAdapter] = {}
    train_rows = []
    for cfg in CONFIGS:
        student, coeff_summary = train_student(
            cfg,
            poses_train,
            teacher_train,
            anchor_part_id,
            device,
            epochs=args_ns.epochs,
            batch_size=args_ns.batch_size,
            lr=args_ns.lr,
        )
        students[cfg.name] = student
        train_rows.append({k: v for k, v in coeff_summary.items() if k != "history"})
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

    coeff_rows = []
    temporal_rows = []
    worst_frames = {}
    pred_by_method: Dict[str, Dict[int, torch.Tensor]] = {
        "baseline": {int(fid): teacher_by_frame[int(fid)] for fid in required_frame_ids}
    }
    for cfg in CONFIGS:
        pred_required = predict_student_coeffs(students[cfg.name], poses_required, anchor_part_id, device, args_ns.batch_size)
        pred_by_method[cfg.name] = {int(fid): pred_required[i] for i, fid in enumerate(required_frame_ids)}

    for split in eval_split_names:
        frame_ids = split_frame_ids(split)
        for method in ["baseline"] + [cfg.name for cfg in CONFIGS]:
            summary_row, per_frame = coeff_metrics_for_split(
                split, frame_ids, teacher_by_frame, pred_by_method[method], anchor_part_id.cpu()
            )
            summary_row["method"] = method
            coeff_rows.append(summary_row)
            write_csv(results_dir / "per_frame" / f"coeff_{split}_{method}.csv", per_frame)
            if method != "baseline":
                temp_row, temp_frame = temporal_metrics_for_split(split, frame_ids, teacher_by_frame, pred_by_method[method])
                temp_row["method"] = method
                temporal_rows.append(temp_row)
                write_csv(results_dir / "per_frame" / f"temporal_{split}_{method}.csv", temp_frame)
        if split in eval_split_names:
            for method in [cfg.name for cfg in CONFIGS]:
                _, per_frame = coeff_metrics_for_split(split, frame_ids, teacher_by_frame, pred_by_method[method], anchor_part_id.cpu())
                worst_frames[f"{split}_{method}_top5_coeff"] = sorted(per_frame, key=lambda x: x["coeff_mse"], reverse=True)[:5]
    write_csv(results_dir / "coeff_metrics_summary.csv", coeff_rows)
    write_csv(tidy_csv_dir / "coeff_metrics_summary.csv", coeff_rows)
    write_csv(results_dir / "temporal_metrics_summary.csv", temporal_rows)
    write_csv(tidy_csv_dir / "temporal_metrics_summary.csv", temporal_rows)
    save_json(results_dir / "worst_frames" / "all_eval_top5.json", worst_frames)

    render_rows = []
    if not args_ns.skip_render:
        background = torch.as_tensor(np.array(cfg_args.background)).float().to(device)
        for split in eval_split_names:
            print(f"render split={split}", flush=True)
            cfg_split = OmegaConf.create(OmegaConf.to_container(cfg_args, resolve=True))
            cfg_split.data_dir = str(data_dir)
            cfg_split = configure_split_args(cfg_split, split, args_ns.cam_id)
            split_frame_rows = []
            for method, student in [("baseline", None)] + [(cfg.name, students[cfg.name]) for cfg in CONFIGS]:
                print(f"rendering {method} {split}", flush=True)
                gaussians_render = load_model(str(source_model_dir))
                gaussians_render.is_test = False
                attach_weights_grid_info(gaussians_render, weights_grid_dir, device)
                row = render_method(
                    method,
                    gaussians_render,
                    cfg_split,
                    get_dataset_type,
                    data_to_cam,
                    render_root / method / split,
                    background,
                    student,
                    anchor_part_id,
                    device,
                )
                frame_rows = row.pop("frame_rows")
                for fr in frame_rows:
                    fr["split"] = split
                    fr["fps"] = row["fps"]
                split_frame_rows.extend(frame_rows)
                del gaussians_render
                torch.cuda.empty_cache()
            split_frame_rows, _ = add_render_drops(split_frame_rows)
            for method in ["baseline"] + [cfg.name for cfg in CONFIGS]:
                method_rows = [r for r in split_frame_rows if r["method"] == method]
                write_csv(results_dir / "per_frame" / f"render_{split}_{method}.csv", method_rows)
                render_rows.append(summarize_render_split(split, method, method_rows))
            write_csv(results_dir / "per_frame" / f"render_{split}.csv", split_frame_rows)

        write_csv(results_dir / "render_metrics_summary.csv", render_rows)
        write_csv(tidy_csv_dir / "render_metrics_summary.csv", render_rows)
        for split in eval_split_names:
            base_rows = [r for r in render_rows if r["split"] == split]
            if base_rows:
                worst = max(base_rows, key=lambda r: r.get("psnr_drop_vs_baseline_max", 0.0))
                frame_id = int(worst.get("worst_frame_id_by_psnr_drop", split_frame_ids(split)[0]))
            else:
                frame_id = split_frame_ids(split)[0]
            make_side_by_side(render_root, split, frame_id, figures_dir / f"comparison_{split}_{frame_id:08d}.png")

    summary = {
        "repo_dir": str(repo_dir),
        "source_model_dir": str(source_model_dir),
        "checkpoint": str(source_model_dir / "chkpnt120000.pth"),
        "data_dir": str(data_dir),
        "weights_grid_dir": str(weights_grid_dir),
        "splits": SPLITS,
        "train_pose_mode": args_ns.train_pose_mode,
        "train_distill_manifest": train_manifest,
        "distill_frames": len(train_frame_ids),
        "epochs": args_ns.epochs,
        "batch_size": args_ns.batch_size,
        "device": str(device),
        "resource_rows": resource_rows,
        "train_rows": train_rows,
        "coeff_rows": coeff_rows,
        "temporal_rows": temporal_rows,
        "render_rows": render_rows,
    }
    verdicts = []
    primary_split = "paper_test_cam00"
    main = {r["method"]: r for r in render_rows if r["split"] == primary_split}
    if main:
        safe_drop = main.get("smallmlp_safe", {}).get("psnr_drop_vs_baseline_mean", float("nan"))
        medium_drop = main.get("smallmlp_medium", {}).get("psnr_drop_vs_baseline_mean", float("nan"))
        verdicts.append(f"safe paper-test-cam00 PSNR drop = {safe_drop:.4f} dB; target <= 0.8 dB.")
        verdicts.append(f"medium paper-test-cam00 PSNR drop = {medium_drop:.4f} dB; target <= 1.3 dB.")
    res_by = {r["method"]: r for r in resource_rows}
    if "smallmlp_medium" in res_by:
        verdicts.append(f"medium theoretical FP16 weight reduction = {res_by['smallmlp_medium']['theoretical_reduction_vs_baseline']:.2f}x.")
    if args_ns.train_pose_mode == "stride3_full":
        verdicts.append("Student distillation used full sequence pose sampling with stride=3; this evaluates offline sequence-specific distillation, not strict unseen-pose generalization.")
    elif args_ns.train_pose_mode == "first2000_stride2":
        verdicts.append("Student distillation used frames 00000000-00001999 with stride=2; heldout splits after 00002000 evaluate temporal extrapolation beyond the sampled training range.")
    elif args_ns.train_pose_mode == "teacher_train_0_1900":
        verdicts.append("Student distillation used frames 00000000-00001900, matching the current white_jacket_man cam00 teacher training frame range.")
    else:
        verdicts.append("All student training used only frames 00000000-00000899; heldout splits were used only for evaluation.")
    verdicts.append("Bandwidth numbers are theoretical MLP-weight streaming bandwidth, not full renderer end-to-end bandwidth.")
    summary["verdicts"] = verdicts
    save_json(results_dir / "small_mlp_generalization_v2_summary.json", summary)
    make_paper_style_figures(paper_fig_dir, resource_rows, render_rows, coeff_rows, temporal_rows)
    make_paper_config_report(experiment_dir / "实验报告-大小MLP-paper配置固定相机验证.md", summary)
    print(json.dumps(summary, ensure_ascii=False, indent=2), flush=True)


if __name__ == "__main__":
    main()

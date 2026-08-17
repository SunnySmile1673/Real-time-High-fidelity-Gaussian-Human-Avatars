"""Standalone helpers for fixed mixed-precision checkpoint experiments.

The original MMLP-Human source tree is left untouched.  These helpers load a
trained checkpoint, replace selected floating tensors with quantize-dequantize
approximations, save new model folders, render them with the original test.py,
and measure PSNR/SSIM.
"""

from __future__ import annotations

import csv
import json
import math
import os
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Dict, Iterable, List, Sequence, Tuple

import numpy as np
import torch

try:
    from skimage.metrics import structural_similarity
except Exception:
    structural_similarity = None

try:
    import imageio.v3 as imageio
except Exception:
    imageio = None
    from PIL import Image


SCHEMES = {
    "conservative": {
        "smpl_pose_input": 16,
        "pose_mlp_weight": 16,
        "pose_mlp_activation": 16,
        "pose_mlp_accumulator": 32,
        "mlp_output_coeff": 16,
        "feature_interp_weight": 16,
        "feature_interp_accumulator": 32,
        "knn_neighbor_index": 16,
        "dxyz_bs": 16,
        "_xyz": 16,
        "xyz_offset": 16,
        "dxyz_vt": 16,
        "lbs_weights": 16,
        "lbs_transform_matrix": 16,
        "lbs_xyz_accumulator": 32,
        "_scaling": 16,
        "_rotation": 16,
        "_opacity": 16,
        "_sh0": 16,
        "_shN": 16,
        "scaling_bs": 16,
        "rotation_bs": 16,
        "opacity_bs": 16,
        "sh0_bs": 16,
        "shN_bs": 16,
        "basis_accumulator": 32,
        "canonical_scaling_output": 16,
        "canonical_rotation_output": 16,
        "canonical_opacity_output": 16,
        "canonical_sh_output": 16,
        "covariance_input_rotation": 16,
        "covariance_input_scaling": 16,
        "covars_output": 16,
        "renderer_means": 16,
        "renderer_covars": 16,
        "renderer_opacity": 16,
        "renderer_color": 16,
    },
    "medium": {
        "smpl_pose_input": 16,
        "pose_mlp_weight": 8,
        "pose_mlp_activation": 12,
        "pose_mlp_accumulator": 32,
        "mlp_output_coeff": 12,
        "feature_interp_weight": 12,
        "feature_interp_accumulator": 32,
        "knn_neighbor_index": 16,
        "dxyz_bs": 16,
        "_xyz": 16,
        "xyz_offset": 16,
        "dxyz_vt": 16,
        "lbs_weights": 12,
        "lbs_transform_matrix": 16,
        "lbs_xyz_accumulator": 32,
        "_scaling": 12,
        "_rotation": 12,
        "_opacity": 8,
        "_sh0": 12,
        "_shN": 8,
        "scaling_bs": 12,
        "rotation_bs": 12,
        "opacity_bs": 8,
        "sh0_bs": 12,
        "shN_bs": 8,
        "basis_accumulator": 32,
        "canonical_scaling_output": 12,
        "canonical_rotation_output": 12,
        "canonical_opacity_output": 8,
        "canonical_sh_output": 12,
        "covariance_input_rotation": 12,
        "covariance_input_scaling": 12,
        "covars_output": 16,
        "renderer_means": 16,
        "renderer_covars": 16,
        "renderer_opacity": 8,
        "renderer_color": 8,
    },
    "aggressive": {
        "smpl_pose_input": 12,
        "pose_mlp_weight": 4,
        "pose_mlp_activation": 8,
        "pose_mlp_accumulator": 24,
        "mlp_output_coeff": 8,
        "feature_interp_weight": 8,
        "feature_interp_accumulator": 24,
        "knn_neighbor_index": 16,
        "dxyz_bs": 12,
        "_xyz": 16,
        "xyz_offset": 12,
        "dxyz_vt": 12,
        "lbs_weights": 8,
        "lbs_transform_matrix": 12,
        "lbs_xyz_accumulator": 24,
        "_scaling": 8,
        "_rotation": 8,
        "_opacity": 8,
        "_sh0": 8,
        "_shN": 6,
        "scaling_bs": 8,
        "rotation_bs": 8,
        "opacity_bs": 6,
        "sh0_bs": 8,
        "shN_bs": 6,
        "basis_accumulator": 24,
        "canonical_scaling_output": 8,
        "canonical_rotation_output": 8,
        "canonical_opacity_output": 8,
        "canonical_sh_output": 8,
        "covariance_input_rotation": 8,
        "covariance_input_scaling": 8,
        "covars_output": 12,
        "renderer_means": 16,
        "renderer_covars": 12,
        "renderer_opacity": 8,
        "renderer_color": 8,
    },
}


CHECKPOINT_FIELD_TO_SPEC = {
    "_xyz": "_xyz",
    "xyz_offset": "xyz_offset",
    "dxyz_vt": "dxyz_vt",
    "_scaling": "_scaling",
    "_rotation": "_rotation",
    "_opacity": "_opacity",
    "_sh0": "_sh0",
    "_shN": "_shN",
    "dxyz_bs": "dxyz_bs",
    "sh0_bs": "sh0_bs",
    "shN_bs": "shN_bs",
    "scaling_bs": "scaling_bs",
    "rotation_bs": "rotation_bs",
    "opacity_bs": "opacity_bs",
    "_weights": "lbs_weights",
    "nbr_gs_invdist": "feature_interp_weight",
    "nbr_gsft_wght": "feature_interp_weight",
    "nbr_vtft_wght": "feature_interp_weight",
}

UINT16_INDEX_FIELDS = {"nbr_gs", "nbr_vt", "nbr_gsft", "nbr_vtft"}


def ensure_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    return path


def save_json(path: Path, data) -> None:
    ensure_dir(path.parent)
    with path.open("w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)


def write_csv(path: Path, rows: Sequence[Dict]) -> None:
    ensure_dir(path.parent)
    keys = sorted({k for row in rows for k in row.keys()})
    with path.open("w", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=keys)
        writer.writeheader()
        for row in rows:
            writer.writerow(row)


def bytes_to_mib(num_bytes: float) -> float:
    return float(num_bytes) / (1024.0 * 1024.0)


def load_checkpoint(checkpoint_path: Path, repo_dir: Path) -> Dict:
    if str(repo_dir) not in sys.path:
        sys.path.insert(0, str(repo_dir))
    return torch.load(str(checkpoint_path), map_location="cpu", weights_only=False)


def plain_tensor(value) -> torch.Tensor:
    if isinstance(value, torch.nn.Parameter):
        value = value.detach()
    return value.detach().cpu()


def tensor_dense_bits(tensor: torch.Tensor) -> int:
    return int(tensor.numel() * tensor.element_size() * 8)


def fixed_storage_bits(tensor: torch.Tensor, bits: int) -> int:
    return int(tensor.numel() * bits)


def symmetric_quant_dequant(tensor: torch.Tensor, bits: int) -> Tuple[torch.Tensor, Dict]:
    dense = plain_tensor(tensor).float()
    if dense.numel() == 0:
        return dense.to(dtype=plain_tensor(tensor).dtype), {"scale": 0.0, "mse": 0.0, "mae": 0.0, "max_abs": 0.0}
    max_abs = torch.max(torch.abs(dense)).item()
    qmax = float((1 << (bits - 1)) - 1)
    if max_abs == 0.0 or qmax <= 0:
        reconstructed = torch.zeros_like(dense)
        scale = 0.0
    else:
        scale = max_abs / qmax
        q = torch.round(dense / scale).clamp(-qmax, qmax)
        reconstructed = q * scale
    diff = reconstructed - dense
    stats = {
        "scale": float(scale),
        "mse": float(torch.mean(diff * diff).item()),
        "mae": float(torch.mean(torch.abs(diff)).item()),
        "max_abs_error": float(torch.max(torch.abs(diff)).item()),
        "source_max_abs": float(max_abs),
    }
    return reconstructed.to(dtype=plain_tensor(tensor).dtype), stats


def move_tensor_tree(value, device: str):
    if isinstance(value, torch.nn.Parameter):
        moved = value.detach().to(device)
        return torch.nn.Parameter(moved, requires_grad=value.requires_grad)
    if torch.is_tensor(value):
        return value.detach().to(device)
    if isinstance(value, dict):
        return {k: move_tensor_tree(v, device) for k, v in value.items()}
    if isinstance(value, list):
        return [move_tensor_tree(v, device) for v in value]
    if isinstance(value, tuple):
        return tuple(move_tensor_tree(v, device) for v in value)
    return value


def checkpoint_for_original_render_devices(checkpoint: Dict) -> Dict:
    if not torch.cuda.is_available():
        return checkpoint
    cpu_top_level = {"all_poses", "t_joints", "joint_parents"}
    out = {}
    for key, value in checkpoint.items():
        out[key] = move_tensor_tree(value, "cpu" if key in cpu_top_level else "cuda")
    return out


def quantize_encoder_params(params: Dict, bits: int) -> Tuple[Dict, List[Dict]]:
    out = {}
    rows = []
    for name, value in params.items():
        if torch.is_tensor(value) or isinstance(value, torch.nn.Parameter):
            reconstructed, stats = symmetric_quant_dequant(value, bits)
            out[name] = torch.nn.Parameter(reconstructed) if isinstance(value, torch.nn.Parameter) else reconstructed
            dense = plain_tensor(value)
            dense_bits = tensor_dense_bits(dense)
            stored_bits = fixed_storage_bits(dense, bits)
            rows.append(
                {
                    "tensor": f"encoder_feat_params.{name}",
                    "spec": "pose_mlp_weight",
                    "bits": bits,
                    "shape": list(dense.shape),
                    "numel": int(dense.numel()),
                    "dense_mib": bytes_to_mib(dense_bits / 8),
                    "stored_mib": bytes_to_mib(stored_bits / 8),
                    "compression_ratio": float(dense_bits) / float(max(1, stored_bits)),
                    **stats,
                }
            )
        else:
            out[name] = value
    return out, rows


def quantize_checkpoint(checkpoint: Dict, scheme_name: str) -> Tuple[Dict, List[Dict]]:
    spec = SCHEMES[scheme_name]
    new_checkpoint = dict(checkpoint)
    rows = []

    if "encoder_feat_params" in checkpoint:
        new_params, mlp_rows = quantize_encoder_params(checkpoint["encoder_feat_params"], spec["pose_mlp_weight"])
        new_checkpoint["encoder_feat_params"] = new_params
        rows.extend(mlp_rows)

    for field, spec_name in CHECKPOINT_FIELD_TO_SPEC.items():
        if field not in checkpoint:
            continue
        bits = int(spec[spec_name])
        value = checkpoint[field]
        reconstructed, stats = symmetric_quant_dequant(value, bits)
        new_checkpoint[field] = torch.nn.Parameter(reconstructed) if isinstance(value, torch.nn.Parameter) else reconstructed
        dense = plain_tensor(value)
        dense_bits = tensor_dense_bits(dense)
        stored_bits = fixed_storage_bits(dense, bits)
        rows.append(
            {
                "tensor": field,
                "spec": spec_name,
                "bits": bits,
                "shape": list(dense.shape),
                "numel": int(dense.numel()),
                "dense_mib": bytes_to_mib(dense_bits / 8),
                "stored_mib": bytes_to_mib(stored_bits / 8),
                "compression_ratio": float(dense_bits) / float(max(1, stored_bits)),
                **stats,
            }
        )

    for field in UINT16_INDEX_FIELDS:
        if field in checkpoint:
            dense = plain_tensor(checkpoint[field])
            dense_bits = tensor_dense_bits(dense)
            stored_bits = fixed_storage_bits(dense, 16)
            rows.append(
                {
                    "tensor": field,
                    "spec": "knn_neighbor_index",
                    "bits": 16,
                    "shape": list(dense.shape),
                    "numel": int(dense.numel()),
                    "dense_mib": bytes_to_mib(dense_bits / 8),
                    "stored_mib": bytes_to_mib(stored_bits / 8),
                    "compression_ratio": float(dense_bits) / float(max(1, stored_bits)),
                    "scale": "",
                    "mse": 0.0,
                    "mae": 0.0,
                    "max_abs_error": 0.0,
                    "source_max_abs": "",
                }
            )
    return new_checkpoint, rows


def make_model_dir(source_model_dir: Path, out_model_dir: Path, checkpoint_name: str, checkpoint: Dict) -> None:
    ensure_dir(out_model_dir)
    for filename in ["config.yaml", "cameras.json", "poses.json"]:
        src = source_model_dir / filename
        if src.exists():
            shutil.copy2(src, out_model_dir / filename)
    torch.save(checkpoint_for_original_render_devices(checkpoint), str(out_model_dir / checkpoint_name))


def copy_source_files(source_model_dir: Path, experiment_dir: Path) -> None:
    source_copy_dir = ensure_dir(experiment_dir / "source_model_files")
    for name in ["config.yaml", "cameras.json", "poses.json"]:
        src = source_model_dir / name
        if src.exists():
            shutil.copy2(src, source_copy_dir / name)


def make_short_test_config(source_config: Path, out_config: Path, num_frames: int) -> None:
    text = source_config.read_text(encoding="utf-8")
    lines = text.splitlines()
    out_lines = []
    in_test_block = False
    replaced_num_frame = False
    for line in lines:
        stripped = line.strip()
        if stripped == "test:":
            in_test_block = True
            out_lines.append(line)
            continue
        if in_test_block and line and not line.startswith(" ") and not line.startswith("\t"):
            in_test_block = False
        if in_test_block and stripped.startswith("num_frame:"):
            out_lines.append(f"  num_frame: {num_frames}")
            replaced_num_frame = True
        else:
            out_lines.append(line)
    if not replaced_num_frame:
        out_lines.extend(["", "test:", f"  num_frame: {num_frames}"])
    out_config.write_text("\n".join(out_lines) + "\n", encoding="utf-8")


def run_command(cmd: Sequence[str], cwd: Path, log_path: Path) -> int:
    ensure_dir(log_path.parent)
    with log_path.open("w", encoding="utf-8") as log:
        log.write("$ " + " ".join(cmd) + "\n\n")
        log.flush()
        proc = subprocess.run(cmd, cwd=str(cwd), stdout=log, stderr=subprocess.STDOUT)
    return int(proc.returncode)


def read_image(path: Path) -> np.ndarray:
    if imageio is not None:
        return imageio.imread(path)
    return np.asarray(Image.open(path))


def psnr(pred: np.ndarray, gt: np.ndarray) -> float:
    pred_f = pred.astype(np.float32) / 255.0
    gt_f = gt.astype(np.float32) / 255.0
    mse = float(np.mean((pred_f - gt_f) ** 2))
    if mse <= 0:
        return float("inf")
    return -10.0 * math.log10(mse)


def ssim(pred: np.ndarray, gt: np.ndarray) -> float:
    if structural_similarity is None:
        return float("nan")
    return float(structural_similarity(gt, pred, channel_axis=-1, data_range=255))


def smaller_for_fast_ssim(pred: np.ndarray, gt: np.ndarray, max_pixels: int = 512 * 512) -> Tuple[np.ndarray, np.ndarray]:
    pixels = pred.shape[0] * pred.shape[1]
    if pixels <= max_pixels:
        return pred, gt
    step = int(math.ceil(math.sqrt(float(pixels) / float(max_pixels))))
    return pred[::step, ::step], gt[::step, ::step]


def image_metric_rows(render_dir: Path) -> List[Dict]:
    result_dir = render_dir / "result"
    gt_dir = render_dir / "gt"
    rows = []
    for name in sorted(set(os.listdir(result_dir)).intersection(os.listdir(gt_dir))):
        pred = read_image(result_dir / name)
        gt = read_image(gt_dir / name)
        if pred.ndim == 4:
            pred = pred[0]
        if gt.ndim == 4:
            gt = gt[0]
        pred_small, gt_small = smaller_for_fast_ssim(pred, gt)
        rows.append({"image": name, "psnr": psnr(pred, gt), "ssim": ssim(pred_small, gt_small)})
    return rows


def summarize_metric_rows(rows: Sequence[Dict]) -> Dict:
    if not rows:
        return {"num_images": 0, "psnr": float("nan"), "ssim": float("nan"), "lpips": float("nan")}
    return {
        "num_images": len(rows),
        "psnr": float(np.mean([r["psnr"] for r in rows])),
        "ssim": float(np.nanmean([r["ssim"] for r in rows])),
        "lpips": float("nan"),
    }


def aggregate_storage(rows: Sequence[Dict]) -> Dict:
    dense = sum(float(r["dense_mib"]) for r in rows)
    stored = sum(float(r["stored_mib"]) for r in rows)
    return {
        "dense_mib": dense,
        "stored_mib": stored,
        "compression_ratio": dense / max(1e-12, stored),
        "space_saved_percent": 100.0 * (1.0 - stored / max(1e-12, dense)),
    }

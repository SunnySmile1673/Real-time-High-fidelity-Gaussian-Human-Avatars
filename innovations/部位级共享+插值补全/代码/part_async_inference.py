"""Utilities for the part-level async interpolation experiment.

The module is intentionally standalone.  It does not patch or edit the
MMLP-Human source tree; runners import these helpers from the experiment copy.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Iterable, List, Tuple

import numpy as np
import torch


PART_NAMES = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]

PHASE = {
    "torso": 0,
    "head_neck": 1,
    "left_arm": 0,
    "right_arm": 1,
    "left_leg": 2,
    "right_leg": 3,
}

PART_WEIGHT_MB = {
    "torso": 27.636752,
    "head_neck": 7.938216,
    "left_arm": 8.526232,
    "right_arm": 9.114248,
    "left_leg": 17.640480,
    "right_leg": 17.346472,
}

BASELINE_WEIGHT_MB = 88.202400
INTERP_IO_MB_FULL = 3.840000


@dataclass(frozen=True)
class Variant:
    name: str
    intervals: Dict[str, int]
    prefetch_window: int = 1


VARIANTS: List[Variant] = [
    Variant("baseline", {name: 1 for name in PART_NAMES}, 1),
    Variant(
        "async_interp_safe",
        {"torso": 4, "head_neck": 2, "left_arm": 2, "right_arm": 2, "left_leg": 3, "right_leg": 3},
        1,
    ),
    Variant(
        "async_interp_medium",
        {"torso": 8, "head_neck": 3, "left_arm": 3, "right_arm": 3, "left_leg": 5, "right_leg": 5},
        1,
    ),
    Variant(
        "async_interp_aggressive",
        {"torso": 12, "head_neck": 4, "left_arm": 4, "right_arm": 4, "left_leg": 8, "right_leg": 8},
        1,
    ),
    Variant(
        "async_prefetch_safe",
        {"torso": 4, "head_neck": 2, "left_arm": 2, "right_arm": 2, "left_leg": 3, "right_leg": 3},
        2,
    ),
    Variant(
        "async_prefetch_medium",
        {"torso": 8, "head_neck": 3, "left_arm": 3, "right_arm": 3, "left_leg": 5, "right_leg": 5},
        4,
    ),
    Variant(
        "async_prefetch_aggressive",
        {"torso": 12, "head_neck": 4, "left_arm": 4, "right_arm": 4, "left_leg": 8, "right_leg": 8},
        6,
    ),
]


def selected_variants(names: str) -> List[Variant]:
    if names.strip().lower() in {"", "all"}:
        return VARIANTS
    wanted = {item.strip() for item in names.split(",") if item.strip()}
    found = [variant for variant in VARIANTS if variant.name in wanted]
    missing = sorted(wanted - {variant.name for variant in found})
    if missing:
        raise ValueError(f"Unknown variants: {missing}")
    return found


def is_keyframe(frame_index: int, part_name: str, interval: int) -> bool:
    if frame_index == 0:
        return True
    return (frame_index - PHASE[part_name]) % int(interval) == 0


def variant_keyframes(num_frames: int, variant: Variant) -> Dict[str, List[int]]:
    schedule: Dict[str, List[int]] = {}
    for part_name in PART_NAMES:
        keys = [i for i in range(num_frames) if is_keyframe(i, part_name, variant.intervals[part_name])]
        if keys[-1] != num_frames - 1:
            keys.append(num_frames - 1)
        schedule[part_name] = sorted(set(keys))
    return schedule


def surrounding_keyframes(keys: List[int], frame_index: int) -> Tuple[int, int]:
    prev_k = keys[0]
    next_k = keys[-1]
    for key in keys:
        if key <= frame_index:
            prev_k = key
        if key >= frame_index:
            next_k = key
            break
    return prev_k, next_k


def build_bandwidth_rows(num_frames: int, variant: Variant) -> List[Dict]:
    schedule = variant_keyframes(num_frames, variant)
    rows: List[Dict] = []
    prefetch_window = max(int(variant.prefetch_window), 1)
    for frame_index in range(num_frames):
        updated = [part for part in PART_NAMES if frame_index in schedule[part]]
        interpolated = [part for part in PART_NAMES if part not in updated]
        raw_weight = BASELINE_WEIGHT_MB if variant.name == "baseline" else sum(PART_WEIGHT_MB[p] for p in updated)
        prefetch_weight = raw_weight
        if variant.name != "baseline" and prefetch_window > 1:
            prefetch_weight = 0.0
            for part in PART_NAMES:
                for key in schedule[part]:
                    if key - prefetch_window + 1 <= frame_index <= key:
                        prefetch_weight += PART_WEIGHT_MB[part] / prefetch_window
        interp_io = 0.0 if variant.name == "baseline" else INTERP_IO_MB_FULL
        weight_for_total = prefetch_weight if prefetch_window > 1 else raw_weight
        rows.append(
            {
                "variant": variant.name,
                "frame_index": frame_index,
                "updated_parts": "|".join(updated),
                "interpolated_parts": "|".join(interpolated),
                "weight_read_mb": raw_weight,
                "prefetch_weight_read_mb": prefetch_weight,
                "interp_io_mb": interp_io,
                "total_model_mb": weight_for_total + interp_io,
            }
        )
    return rows


def summarize_bandwidth(rows: List[Dict]) -> Dict:
    values = np.array([float(r["prefetch_weight_read_mb"]) for r in rows], dtype=np.float64)
    if len(values) == 0:
        return {}
    peak = float(np.max(values))
    avg = float(np.mean(values))
    p95 = float(np.percentile(values, 95))
    return {
        "peak_weight_mb_per_frame": peak,
        "avg_weight_mb_per_frame": avg,
        "p95_weight_mb_per_frame": p95,
        "peak_MBps_60": peak * 60.0,
        "avg_MBps_60": avg * 60.0,
        "reduction_peak_vs_baseline": BASELINE_WEIGHT_MB / max(peak, 1e-9),
        "reduction_avg_vs_baseline": BASELINE_WEIGHT_MB / max(avg, 1e-9),
    }


def load_weights_grid_info(data_dir: Path, device: torch.device) -> Dict:
    grid_path = data_dir / "gaussian" / "lbs_weights_grid.npz"
    if not grid_path.exists():
        raise FileNotFoundError(f"LBS weights grid not found: {grid_path}")
    grid_info = dict(np.load(grid_path, allow_pickle=True))
    for key in ["grid", "bbox_min", "bbox_max", "grid_dims"]:
        grid_info[key] = torch.as_tensor(grid_info[key], device=device)
    return grid_info


def joint_to_part_tensor(num_joints: int, device: torch.device) -> torch.Tensor:
    mapping = [
        0, 4, 5, 0, 4, 5, 0, 4,
        5, 0, 4, 5, 1, 2, 3, 1,
        2, 3, 2, 3, 2, 3, 1, 1,
    ]
    for jid in range(len(mapping), num_joints):
        if jid == 24:
            mapping.append(1)
        elif 25 <= jid <= 39:
            mapping.append(2)
        elif 40 <= jid <= 54:
            mapping.append(3)
        else:
            mapping.append(0)
    return torch.tensor(mapping[:num_joints], dtype=torch.long, device=device)


@torch.no_grad()
def build_gaussian_part_id(gaussians, data_dir: Path) -> torch.Tensor:
    from utils.smpl_utils import interpolate_skinningfield

    device = gaussians._xyz.device
    weights_grid_info = getattr(gaussians, "weights_grid_info", None)
    if weights_grid_info is not None:
        lbs = interpolate_skinningfield(weights_grid_info, gaussians._xyz)
        joint_id = torch.argmax(lbs, dim=-1)
    else:
        grid_path = data_dir / "gaussian" / "lbs_weights_grid.npz"
        if grid_path.exists():
            weights_grid_info = load_weights_grid_info(data_dir, device)
            gaussians.weights_grid_info = weights_grid_info
            lbs = interpolate_skinningfield(weights_grid_info, gaussians._xyz)
            joint_id = torch.argmax(lbs, dim=-1)
        elif hasattr(gaussians, "get_weights"):
            lbs = gaussians.get_weights
            joint_id = torch.argmax(lbs, dim=-1)
        elif hasattr(gaussians, "_weights"):
            lbs = gaussians._weights
            joint_id = torch.argmax(lbs, dim=-1)
        else:
            raise FileNotFoundError(f"LBS weights grid not found and checkpoint has no Gaussian weights: {grid_path}")
    return joint_to_part_tensor(int(lbs.shape[-1]), device)[joint_id]


def part_counts(part_id: torch.Tensor) -> Dict[str, int]:
    counts = torch.bincount(part_id.detach().cpu(), minlength=len(PART_NAMES)).tolist()
    return {PART_NAMES[i]: int(counts[i]) for i in range(len(PART_NAMES))}


@torch.no_grad()
def compute_full_gaussian_params(gaussians, cam: Dict) -> Dict[str, torch.Tensor]:
    gaussians.cache_dict = {}
    covars = gaussians.get_covariance(1.0).detach()
    cam_pos = torch.linalg.inv_ex(cam["w2c"])[0][:3, 3]
    colors = gaussians.get_color(cam_pos).detach()
    return {
        "means": gaussians.get_xyz.detach(),
        "covars": covars,
        "opacities": gaussians.get_opacity.detach(),
        "colors": colors,
    }


def clone_params(params: Dict[str, torch.Tensor]) -> Dict[str, torch.Tensor]:
    return {key: value.detach().clone() for key, value in params.items()}


def lerp_tensor(a: torch.Tensor, b: torch.Tensor, alpha: float) -> torch.Tensor:
    return a * (1.0 - alpha) + b * alpha


def compose_async_params(
    exact_params: List[Dict[str, torch.Tensor]],
    frame_index: int,
    part_id: torch.Tensor,
    variant: Variant,
    schedule: Dict[str, List[int]],
) -> Tuple[Dict[str, torch.Tensor], List[str], List[str]]:
    if variant.name == "baseline":
        return clone_params(exact_params[frame_index]), PART_NAMES[:], []

    out = {key: torch.empty_like(value) for key, value in exact_params[frame_index].items()}
    updated: List[str] = []
    interpolated: List[str] = []
    for pid, part_name in enumerate(PART_NAMES):
        mask = part_id == pid
        if not bool(mask.any()):
            continue
        prev_k, next_k = surrounding_keyframes(schedule[part_name], frame_index)
        denom = max(next_k - prev_k, 1)
        alpha = float(frame_index - prev_k) / float(denom)
        if frame_index == prev_k == next_k or frame_index in schedule[part_name]:
            updated.append(part_name)
        else:
            interpolated.append(part_name)
        for key in out:
            value = lerp_tensor(exact_params[prev_k][key][mask], exact_params[next_k][key][mask], alpha)
            if key == "covars":
                value = 0.5 * (value + value.transpose(-1, -2))
            out[key][mask] = value
    return out, updated, interpolated


@torch.no_grad()
def render_from_params(project: Dict, params: Dict[str, torch.Tensor], cam: Dict, background: torch.Tensor) -> torch.Tensor:
    image, _, _ = project["rasterization"](
        means=params["means"],
        quats=None,
        scales=None,
        opacities=params["opacities"],
        colors=params["colors"],
        viewmats=cam["w2c"][None],
        Ks=cam["K"][None],
        width=cam["width"],
        height=cam["height"],
        packed=False,
        near_plane=0.1,
        backgrounds=background[None],
        covars=params["covars"],
    )
    return image[0]


def save_schedule(path: Path, num_frames: int, variants: Iterable[Variant]) -> None:
    payload = {variant.name: variant_keyframes(num_frames, variant) for variant in variants}
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")

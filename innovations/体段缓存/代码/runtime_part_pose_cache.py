from __future__ import annotations

import json
import math
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, List, Optional

import torch

from utils.smpl_utils import interpolate_skinningfield


PART_NAMES = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]

PART_STATS = {
    "torso": {"anchor_count": 94, "l4_l5_weight_mb": 27.636752},
    "head_neck": {"anchor_count": 27, "l4_l5_weight_mb": 7.938216},
    "left_arm": {"anchor_count": 29, "l4_l5_weight_mb": 8.526232},
    "right_arm": {"anchor_count": 31, "l4_l5_weight_mb": 9.114248},
    "left_leg": {"anchor_count": 60, "l4_l5_weight_mb": 17.640480},
    "right_leg": {"anchor_count": 59, "l4_l5_weight_mb": 17.346472},
}
BASELINE_L4_L5_WEIGHT_MB = 88.202400


PRESETS = {
    "baseline": {
        "cached_parts": [],
        "entries_per_part": {},
        "knn_k": 1,
        "use_interpolation": False,
        "distance_threshold": 0.0,
        "velocity_threshold": 0.0,
        "force_refresh_interval": 1,
        "estimated_sram_kb": 0.0,
    },
    "cache_safe": {
        "cached_parts": ["torso"],
        "entries_per_part": {"torso": 8},
        "knn_k": 1,
        "use_interpolation": False,
        "distance_threshold": 0.08,
        "velocity_threshold": 0.12,
        "force_refresh_interval": 6,
    },
    "cache_medium": {
        "cached_parts": ["torso", "left_leg", "right_leg"],
        "entries_per_part": {"torso": 16, "left_leg": 12, "right_leg": 12},
        "knn_k": 3,
        "use_interpolation": True,
        "distance_threshold": 0.18,
        "velocity_threshold": 0.32,
        "force_refresh_interval": 12,
    },
    "cache_aggressive": {
        "cached_parts": ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"],
        "entries_per_part": {
            "torso": 32,
            "head_neck": 12,
            "left_arm": 8,
            "right_arm": 8,
            "left_leg": 24,
            "right_leg": 24,
        },
        "knn_k": 4,
        "use_interpolation": True,
        "distance_threshold": 0.35,
        "velocity_threshold": 0.60,
        "force_refresh_interval": 20,
    },
}


# get_joint_features is smpl_poses_cuda[3:3*22], so feature joint index 0 is SMPL joint 1.
PART_FEATURE_JOINTS = {
    "torso": [2, 5, 8, 11],          # spine1, spine2, spine3, neck
    "head_neck": [11, 14],           # neck, head
    "left_arm": [12, 15, 17, 19],    # collar/shoulder/elbow/wrist side chain
    "right_arm": [13, 16, 18, 20],
    "left_leg": [0, 3, 6, 9],        # hip, knee, ankle, foot
    "right_leg": [1, 4, 7, 10],
}


def linear(weight: torch.Tensor, bias: torch.Tensor, x: torch.Tensor) -> torch.Tensor:
    return torch.einsum("kdc,kc->kd", weight, x) + bias


def exact_vmap_mlp(params: Dict[str, torch.Tensor], pose: torch.Tensor) -> torch.Tensor:
    n_anchor = int(params["layers.0.weight"].shape[0])
    x = pose[None].tile([n_anchor, 1])
    i = 0
    while f"layers.{i}.weight" in params:
        x = linear(params[f"layers.{i}.weight"], params[f"layers.{i}.bias"], x)
        if f"layers.{i+2}.weight" in params:
            x = torch.relu(x)
        i += 2
    return x


def load_weights_grid_info(data_dir: str, device: torch.device) -> Dict[str, torch.Tensor]:
    weights_grid_path = os.path.join(data_dir, "gaussian", "lbs_weights_grid.npz")
    if not os.path.exists(weights_grid_path):
        raise FileNotFoundError(weights_grid_path)
    import numpy as np

    grid_info = dict(np.load(weights_grid_path, allow_pickle=True))
    for key in ["grid", "bbox_min", "bbox_max", "grid_dims"]:
        grid_info[key] = torch.as_tensor(grid_info[key], device=device)
    return grid_info


def build_anchor_part_id(weights_grid_info: Dict[str, torch.Tensor], xyz_ft: torch.Tensor) -> torch.Tensor:
    anchor_lbs = interpolate_skinningfield(weights_grid_info, xyz_ft)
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
    joint_to_part = torch.tensor(base_joint_to_part[:num_joints], device=xyz_ft.device)
    return joint_to_part[anchor_joint_id]


def part_pose_key(joint_features: torch.Tensor, part_name: str) -> torch.Tensor:
    pose = joint_features.reshape(21, 3)
    ids = torch.tensor(PART_FEATURE_JOINTS[part_name], device=pose.device, dtype=torch.long)
    return pose.index_select(0, ids).reshape(-1).detach()


@dataclass
class CacheEntry:
    pose_key: torch.Tensor
    coeff: torch.Tensor
    frame_id: int
    last_used: int
    hit_count: int = 0


class RuntimePartPoseCache:
    def __init__(self, preset_name: str, anchor_part_id: torch.Tensor, part_anchor_indices: Dict[str, torch.Tensor]):
        self.name = preset_name
        self.config = dict(PRESETS[preset_name])
        self.anchor_part_id = anchor_part_id
        self.part_anchor_indices = part_anchor_indices
        self.cached_parts = list(self.config["cached_parts"])
        self.exact_parts = [p for p in PART_NAMES if p not in self.cached_parts]
        self.entries: Dict[str, List[CacheEntry]] = {p: [] for p in self.cached_parts}
        self.prev_pose_key: Dict[str, torch.Tensor] = {}
        self.last_exact_frame: Dict[str, int] = {p: -10**9 for p in PART_NAMES}
        self.frame_id = 0
        self.trace_rows: List[Dict] = []
        self.current_parts: Dict[str, Dict] = {}

    def set_frame(self, frame_id: int) -> None:
        self.frame_id = int(frame_id)
        self.current_parts = {}

    def estimated_sram_kb(self) -> float:
        total = 0
        for part, entries in self.config.get("entries_per_part", {}).items():
            anchors = int(PART_STATS[part]["anchor_count"])
            # coeff FP16 plus a small pose key/tag allowance.
            total += entries * (anchors * 30 * 2 + 256)
        return total / 1024.0

    def _is_forced_miss(self, part: str, key: torch.Tensor) -> bool:
        interval = int(self.config["force_refresh_interval"])
        if self.frame_id - self.last_exact_frame.get(part, -10**9) >= interval:
            return True
        prev = self.prev_pose_key.get(part)
        if prev is not None:
            velocity = torch.linalg.norm(key - prev).item() / math.sqrt(max(1, key.numel()))
            if velocity > float(self.config["velocity_threshold"]):
                return True
        return False

    def _nearest_entries(self, part: str, key: torch.Tensor) -> List[tuple]:
        rows = []
        for entry in self.entries[part]:
            dist = torch.linalg.norm(key - entry.pose_key).item() / math.sqrt(max(1, key.numel()))
            rows.append((dist, entry))
        rows.sort(key=lambda x: x[0])
        return rows[: int(self.config["knn_k"])]

    def _insert_entry(self, part: str, key: torch.Tensor, coeff: torch.Tensor) -> None:
        max_entries = int(self.config["entries_per_part"].get(part, 0))
        if max_entries <= 0:
            return
        rows = self.entries[part]
        if len(rows) >= max_entries:
            rows.sort(key=lambda e: e.last_used)
            rows.pop(0)
        rows.append(CacheEntry(
            pose_key=key.detach().clone(),
            coeff=coeff.detach().clone(),
            frame_id=self.frame_id,
            last_used=self.frame_id,
        ))

    def process(self, exact_feature: torch.Tensor, joint_features: torch.Tensor) -> torch.Tensor:
        if self.name == "baseline":
            self.trace_rows.append({
                "frame_id": self.frame_id,
                "method": self.name,
                "weight_mb": BASELINE_L4_L5_WEIGHT_MB,
                "cache_hit": 0,
                "cache_miss": 0,
                "hit_rate": 0.0,
            })
            return exact_feature

        out = exact_feature.clone()
        total_hits = 0
        total_misses = 0
        weight_mb = 0.0
        for part in PART_NAMES:
            ids = self.part_anchor_indices[part]
            if part not in self.cached_parts:
                weight_mb += PART_STATS[part]["l4_l5_weight_mb"]
                self.current_parts[part] = {"hit": False, "reason": "exact_part", "distance": None}
                continue

            key = part_pose_key(joint_features, part)
            forced = self._is_forced_miss(part, key)
            nearest = self._nearest_entries(part, key)
            threshold = float(self.config["distance_threshold"])
            hit = bool(nearest) and (not forced) and nearest[0][0] <= threshold

            if hit:
                total_hits += 1
                if self.config["use_interpolation"] and len(nearest) > 1:
                    weights = []
                    coeffs = []
                    for dist, entry in nearest:
                        if dist <= threshold:
                            weights.append(1.0 / max(dist, 1e-6))
                            coeffs.append(entry.coeff)
                            entry.hit_count += 1
                            entry.last_used = self.frame_id
                    w = torch.tensor(weights, device=exact_feature.device, dtype=exact_feature.dtype)
                    w = w / torch.sum(w)
                    stacked = torch.stack(coeffs, dim=0).to(exact_feature.device, exact_feature.dtype)
                    out[ids] = torch.sum(stacked * w[:, None, None], dim=0)
                else:
                    nearest[0][1].hit_count += 1
                    nearest[0][1].last_used = self.frame_id
                    out[ids] = nearest[0][1].coeff.to(exact_feature.device, exact_feature.dtype)
                reason = "cache_hit"
                dist_value = nearest[0][0]
            else:
                total_misses += 1
                weight_mb += PART_STATS[part]["l4_l5_weight_mb"]
                self._insert_entry(part, key, exact_feature[ids])
                self.last_exact_frame[part] = self.frame_id
                reason = "forced_miss" if forced else "cache_miss"
                dist_value = nearest[0][0] if nearest else None

            self.prev_pose_key[part] = key.detach().clone()
            self.current_parts[part] = {"hit": hit, "reason": reason, "distance": dist_value}

        denom = max(1, total_hits + total_misses)
        row = {
            "frame_id": self.frame_id,
            "method": self.name,
            "weight_mb": weight_mb,
            "cache_hit": total_hits,
            "cache_miss": total_misses,
            "hit_rate": total_hits / denom,
        }
        for part in PART_NAMES:
            info = self.current_parts.get(part, {})
            row[f"{part}_hit"] = int(bool(info.get("hit", False)))
            row[f"{part}_reason"] = info.get("reason", "")
            row[f"{part}_distance"] = info.get("distance", "")
        self.trace_rows.append(row)
        return out


def attach_runtime_part_pose_cache(gaussians, data_dir: str, preset_name: str, metadata_path: Optional[str] = None):
    device = gaussians.xyz_ft.device
    weights_grid_info = getattr(gaussians, "weights_grid_info", None)
    if weights_grid_info is None:
        weights_grid_info = load_weights_grid_info(data_dir, device)
        gaussians.weights_grid_info = weights_grid_info

    anchor_part_id = build_anchor_part_id(weights_grid_info, gaussians.xyz_ft)
    part_anchor_indices = {}
    for pid, part in enumerate(PART_NAMES):
        part_anchor_indices[part] = torch.nonzero(anchor_part_id == pid, as_tuple=False).reshape(-1)

    cache = RuntimePartPoseCache(preset_name, anchor_part_id, part_anchor_indices)
    gaussians.runtime_part_pose_cache = cache
    gaussians.anchor_part_id = anchor_part_id
    gaussians.part_anchor_indices = part_anchor_indices

    def cached_get_encoded_feature(self):
        if "get_encoded_feature" in self.cache_dict:
            return self.cache_dict["get_encoded_feature"]
        exact = exact_vmap_mlp(self.encoder_feat_params, self.get_joint_features)
        features = self.runtime_part_pose_cache.process(exact, self.get_joint_features)
        self.cache_dict["get_encoded_feature"] = features
        return features

    gaussians.__class__.get_encoded_feature = property(cached_get_encoded_feature)

    if metadata_path is not None:
        Path(metadata_path).parent.mkdir(parents=True, exist_ok=True)
        part_counts = {p: int(part_anchor_indices[p].numel()) for p in PART_NAMES}
        metadata = {
            "preset": preset_name,
            "part_counts": part_counts,
            "cached_parts": cache.cached_parts,
            "exact_parts": cache.exact_parts,
            "estimated_sram_kb": cache.estimated_sram_kb(),
        }
        with open(metadata_path, "w", encoding="utf-8") as f:
            json.dump(metadata, f, ensure_ascii=False, indent=2)
    return gaussians

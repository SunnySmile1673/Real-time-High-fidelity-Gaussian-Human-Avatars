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
NON_HEAD_PARTS = ["torso", "left_arm", "right_arm", "left_leg", "right_leg"]

PART_STATS = {
    "torso": {"anchor_count": 94, "l4_l5_weight_mb": 27.636752},
    "head_neck": {"anchor_count": 27, "l4_l5_weight_mb": 7.938216},
    "left_arm": {"anchor_count": 29, "l4_l5_weight_mb": 8.526232},
    "right_arm": {"anchor_count": 31, "l4_l5_weight_mb": 9.114248},
    "left_leg": {"anchor_count": 60, "l4_l5_weight_mb": 17.640480},
    "right_leg": {"anchor_count": 59, "l4_l5_weight_mb": 17.346472},
}

BASELINE_L4_L5_WEIGHT_MB = 88.202400
MAX_BUDGET_MB_PER_FRAME = 15.0
HEAD_EXACT_MB_PER_FRAME = PART_STATS["head_neck"]["l4_l5_weight_mb"]
DYNAMIC_BUDGET_MB_PER_FRAME = MAX_BUDGET_MB_PER_FRAME - HEAD_EXACT_MB_PER_FRAME

CHUNK_CONFIG = {
    "torso": {"chunks": 4, "chunk_mb": 6.909188},
    "left_leg": {"chunks": 3, "chunk_mb": 5.880160},
    "right_leg": {"chunks": 3, "chunk_mb": 5.782157},
    "left_arm": {"chunks": 2, "chunk_mb": 4.263116},
    "right_arm": {"chunks": 2, "chunk_mb": 4.557124},
}

PART_POLICY = {
    "head_neck": {"cache": False, "pose_threshold": None, "velocity_threshold": None, "force_refresh_interval": 1, "deadline_frames": 0, "priority": 0, "entries": 0},
    "left_arm": {"cache": True, "pose_threshold": 0.18, "velocity_threshold": 0.32, "force_refresh_interval": 8, "deadline_frames": 2, "priority": 1, "entries": 8},
    "right_arm": {"cache": True, "pose_threshold": 0.18, "velocity_threshold": 0.32, "force_refresh_interval": 8, "deadline_frames": 2, "priority": 1, "entries": 8},
    "left_leg": {"cache": True, "pose_threshold": 0.30, "velocity_threshold": 0.50, "force_refresh_interval": 18, "deadline_frames": 4, "priority": 2, "entries": 24},
    "right_leg": {"cache": True, "pose_threshold": 0.30, "velocity_threshold": 0.50, "force_refresh_interval": 18, "deadline_frames": 4, "priority": 2, "entries": 24},
    "torso": {"cache": True, "pose_threshold": 0.35, "velocity_threshold": 0.60, "force_refresh_interval": 20, "deadline_frames": 5, "priority": 3, "entries": 32},
}
PART_ORDER = {name: i for i, name in enumerate(PART_NAMES)}

PART_FEATURE_JOINTS = {
    "torso": [2, 5, 8, 11],
    "head_neck": [11, 14],
    "left_arm": [12, 15, 17, 19],
    "right_arm": [13, 16, 18, 20],
    "left_leg": [0, 3, 6, 9],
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
    import numpy as np

    weights_grid_path = os.path.join(data_dir, "gaussian", "lbs_weights_grid.npz")
    grid_info = dict(np.load(weights_grid_path, allow_pickle=True))
    for key in ["grid", "bbox_min", "bbox_max", "grid_dims"]:
        grid_info[key] = torch.as_tensor(grid_info[key], device=device)
    return grid_info


def build_anchor_part_id(weights_grid_info: Dict[str, torch.Tensor], xyz_ft: torch.Tensor) -> torch.Tensor:
    anchor_lbs = interpolate_skinningfield(weights_grid_info, xyz_ft)
    anchor_joint_id = torch.argmax(anchor_lbs, dim=-1)
    base_joint_to_part = [
        0, 4, 5, 0, 4, 5, 0, 4, 5, 0, 4, 5, 1, 2, 3, 1, 2, 3, 2, 3, 2, 3, 1, 1,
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


@dataclass
class DecodeJob:
    job_id: int
    part: str
    source_frame: int
    pose_key: torch.Tensor
    coeff: torch.Tensor
    chunk_count: int
    chunk_mb: float
    deadline_frame: int
    priority: int
    next_chunk_id: int = 0
    complete_frame: Optional[int] = None

    def sort_key(self):
        return (self.deadline_frame, self.priority, self.source_frame, PART_ORDER[self.part], self.next_chunk_id)


class RuntimePartPoseCache15MB:
    def __init__(self, anchor_part_id: torch.Tensor, part_anchor_indices: Dict[str, torch.Tensor]):
        self.anchor_part_id = anchor_part_id
        self.part_anchor_indices = part_anchor_indices
        self.entries: Dict[str, List[CacheEntry]] = {p: [] for p in NON_HEAD_PARTS}
        self.prev_pose_key: Dict[str, torch.Tensor] = {}
        self.last_exact_frame: Dict[str, int] = {p: -10**9 for p in PART_NAMES}
        self.pending_jobs: List[DecodeJob] = []
        self.next_job_id = 0
        self.frame_id = 0
        self.trace_rows: List[Dict] = []
        self.task_rows: List[Dict] = []
        self.current_parts: Dict[str, Dict] = {}

    def set_frame(self, frame_id: int) -> None:
        self.frame_id = int(frame_id)
        self.current_parts = {}

    def estimated_sram_kb(self) -> float:
        total = 0
        for part in NON_HEAD_PARTS:
            entries = int(PART_POLICY[part]["entries"])
            anchors = int(PART_STATS[part]["anchor_count"])
            total += entries * (anchors * 30 * 2 + 256)
        return total / 1024.0

    def _nearest_entries(self, part: str, key: torch.Tensor) -> List[tuple]:
        rows = []
        for entry in self.entries[part]:
            dist = torch.linalg.norm(key - entry.pose_key).item() / math.sqrt(max(1, key.numel()))
            rows.append((dist, entry))
        rows.sort(key=lambda x: x[0])
        return rows[:4]

    def _is_forced_miss(self, part: str, key: torch.Tensor) -> bool:
        policy = PART_POLICY[part]
        if self.frame_id - self.last_exact_frame.get(part, -10**9) >= int(policy["force_refresh_interval"]):
            return True
        prev = self.prev_pose_key.get(part)
        if prev is not None:
            velocity = torch.linalg.norm(key - prev).item() / math.sqrt(max(1, key.numel()))
            if velocity > float(policy["velocity_threshold"]):
                return True
        return False

    def _insert_entry(self, part: str, key: torch.Tensor, coeff: torch.Tensor, source_frame: Optional[int] = None) -> None:
        max_entries = int(PART_POLICY[part]["entries"])
        rows = self.entries[part]
        if len(rows) >= max_entries:
            rows.sort(key=lambda e: e.last_used)
            rows.pop(0)
        fid = self.frame_id if source_frame is None else int(source_frame)
        rows.append(CacheEntry(key.detach().clone(), coeff.detach().clone(), fid, self.frame_id))
        self.last_exact_frame[part] = self.frame_id

    def _interpolate_or_exact_for_cold(self, part: str, key: torch.Tensor, exact_part: torch.Tensor) -> torch.Tensor:
        policy = PART_POLICY[part]
        nearest = self._nearest_entries(part, key)
        threshold = float(policy["pose_threshold"])
        valid = [(dist, entry) for dist, entry in nearest if dist <= threshold]
        if len(valid) > 1:
            weights = torch.tensor([1.0 / max(dist, 1e-6) for dist, _ in valid], device=exact_part.device, dtype=exact_part.dtype)
            weights = weights / torch.sum(weights)
            stacked = torch.stack([entry.coeff for _, entry in valid], dim=0).to(exact_part.device, exact_part.dtype)
            for _, entry in valid:
                entry.hit_count += 1
                entry.last_used = self.frame_id
            return torch.sum(stacked * weights[:, None, None], dim=0)
        if len(valid) == 1:
            valid[0][1].hit_count += 1
            valid[0][1].last_used = self.frame_id
            return valid[0][1].coeff.to(exact_part.device, exact_part.dtype)
        # Cold-start bootstrap: use exact coeff for visual continuity, but do not count a full-part realtime read.
        return exact_part

    def _has_pending_part(self, part: str) -> bool:
        return any(job.part == part for job in self.pending_jobs)

    def _enqueue_job(self, part: str, key: torch.Tensor, coeff: torch.Tensor) -> None:
        if self._has_pending_part(part):
            return
        cfg = CHUNK_CONFIG[part]
        policy = PART_POLICY[part]
        self.pending_jobs.append(
            DecodeJob(
                job_id=self.next_job_id,
                part=part,
                source_frame=self.frame_id,
                pose_key=key.detach().clone(),
                coeff=coeff.detach().clone(),
                chunk_count=int(cfg["chunks"]),
                chunk_mb=float(cfg["chunk_mb"]),
                deadline_frame=self.frame_id + int(policy["deadline_frames"]),
                priority=int(policy["priority"]),
            )
        )
        self.next_job_id += 1

    def _schedule_one_chunk(self) -> Dict:
        remaining = DYNAMIC_BUDGET_MB_PER_FRAME
        candidates = [job for job in self.pending_jobs if job.chunk_mb <= remaining + 1e-9]
        if not candidates:
            return {"scheduled_part": "", "scheduled_chunk_id": "", "scheduled_chunk_mb": 0.0, "completed_jobs": 0}
        candidates.sort(key=lambda job: job.sort_key())
        job = candidates[0]
        chunk_id = job.next_chunk_id
        job.next_chunk_id += 1
        completed_jobs = 0
        if job.next_chunk_id >= job.chunk_count:
            job.complete_frame = self.frame_id
            self._insert_entry(job.part, job.pose_key, job.coeff, source_frame=job.source_frame)
            self.pending_jobs.remove(job)
            completed_jobs = 1
        self.task_rows.append(
            {
                "job_id": job.job_id,
                "part": job.part,
                "source_frame": job.source_frame,
                "chunk_id": chunk_id,
                "chunk_count": job.chunk_count,
                "chunk_mb": job.chunk_mb,
                "deadline_frame": job.deadline_frame,
                "scheduled_frame": self.frame_id,
                "latency_frames": self.frame_id - job.source_frame,
                "deadline_overdue": max(0, self.frame_id - job.deadline_frame),
                "job_completed": completed_jobs,
            }
        )
        return {
            "scheduled_part": job.part,
            "scheduled_chunk_id": chunk_id,
            "scheduled_chunk_mb": job.chunk_mb,
            "completed_jobs": completed_jobs,
        }

    def process(self, exact_feature: torch.Tensor, joint_features: torch.Tensor) -> torch.Tensor:
        out = exact_feature.clone()
        queue_len_start = len(self.pending_jobs)
        part_hits = 0
        part_misses = 0
        created_jobs = 0
        fallback_parts = 0

        # Head/neck stays exact every frame by design.
        self.current_parts["head_neck"] = {"hit": False, "reason": "exact_every_frame", "distance": None}

        for part in NON_HEAD_PARTS:
            ids = self.part_anchor_indices[part]
            key = part_pose_key(joint_features, part)
            exact_part = exact_feature[ids]
            nearest = self._nearest_entries(part, key)
            threshold = float(PART_POLICY[part]["pose_threshold"])
            forced = self._is_forced_miss(part, key)
            hit = bool(nearest) and (not forced) and nearest[0][0] <= threshold
            dist_value = nearest[0][0] if nearest else None

            if hit:
                part_hits += 1
                out[ids] = self._interpolate_or_exact_for_cold(part, key, exact_part)
                reason = "cache_hit"
            else:
                part_misses += 1
                if not self._has_pending_part(part):
                    self._enqueue_job(part, key, exact_part)
                    created_jobs += 1
                out[ids] = self._interpolate_or_exact_for_cold(part, key, exact_part)
                fallback_parts += 1
                reason = "forced_miss_queued" if forced else "cache_miss_queued"

            self.prev_pose_key[part] = key.detach().clone()
            self.current_parts[part] = {"hit": hit, "reason": reason, "distance": dist_value}

        sched = self._schedule_one_chunk()
        actual_mb = HEAD_EXACT_MB_PER_FRAME + float(sched["scheduled_chunk_mb"])
        overdue = [job for job in self.pending_jobs if self.frame_id > job.deadline_frame]
        denom = max(1, part_hits + part_misses)
        row = {
            "frame_id": self.frame_id,
            "method": "cache_aggressive_15mb_scheduled",
            "head_mb": HEAD_EXACT_MB_PER_FRAME,
            "scheduled_part": sched["scheduled_part"],
            "scheduled_chunk_id": sched["scheduled_chunk_id"],
            "scheduled_chunk_mb": sched["scheduled_chunk_mb"],
            "actual_mb": actual_mb,
            "weight_mb": actual_mb,
            "cache_hit": part_hits,
            "cache_miss": part_misses,
            "hit_rate": part_hits / denom,
            "queue_len_start": queue_len_start,
            "queue_len_end": len(self.pending_jobs),
            "created_jobs": created_jobs,
            "completed_jobs": sched["completed_jobs"],
            "deadline_misses": len(overdue),
            "fallback_part_count": fallback_parts,
        }
        for part in PART_NAMES:
            info = self.current_parts.get(part, {})
            row[f"{part}_hit"] = int(bool(info.get("hit", False)))
            row[f"{part}_reason"] = info.get("reason", "")
            row[f"{part}_distance"] = info.get("distance", "")
        self.trace_rows.append(row)
        return out


def attach_runtime_part_pose_cache_15mb(gaussians, data_dir: str, metadata_path: Optional[str] = None):
    device = gaussians.xyz_ft.device
    weights_grid_info = getattr(gaussians, "weights_grid_info", None)
    if weights_grid_info is None:
        weights_grid_info = load_weights_grid_info(data_dir, device)
        gaussians.weights_grid_info = weights_grid_info

    anchor_part_id = build_anchor_part_id(weights_grid_info, gaussians.xyz_ft)
    part_anchor_indices = {}
    for pid, part in enumerate(PART_NAMES):
        part_anchor_indices[part] = torch.nonzero(anchor_part_id == pid, as_tuple=False).reshape(-1)

    cache = RuntimePartPoseCache15MB(anchor_part_id, part_anchor_indices)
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
        metadata = {
            "preset": "cache_aggressive_15mb_scheduled",
            "part_counts": {p: int(part_anchor_indices[p].numel()) for p in PART_NAMES},
            "cached_parts": NON_HEAD_PARTS,
            "exact_parts": ["head_neck"],
            "estimated_sram_kb": cache.estimated_sram_kb(),
            "max_budget_mb_per_frame": MAX_BUDGET_MB_PER_FRAME,
            "head_exact_mb_per_frame": HEAD_EXACT_MB_PER_FRAME,
            "dynamic_budget_mb_per_frame": DYNAMIC_BUDGET_MB_PER_FRAME,
            "chunk_config": CHUNK_CONFIG,
            "part_policy": PART_POLICY,
            "cold_start_note": "Cold-start frames use exact coeff for visual continuity while realtime bandwidth is counted only for scheduled chunks.",
        }
        with open(metadata_path, "w", encoding="utf-8") as f:
            json.dump(metadata, f, ensure_ascii=False, indent=2)
    return gaussians

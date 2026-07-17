import json
import os
from os import path

import numpy as np
import torch

from utils.smpl_utils import interpolate_skinningfield


PART_NAMES = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]


def linear(weight, bias, x):
    return torch.einsum("dc,c->d", weight, x) + bias


def batched_linear(weight, bias, x):
    return torch.einsum("kdc,kc->kd", weight, x) + bias


def representative_vmap_mlp(params, pose, anchor_part_id, global_rep_id, part_rep_ids, share_mode):
    n_anchor = params["layers.0.weight"].shape[0]

    if share_mode == "baseline":
        x = pose[None].tile([n_anchor, 1])
        i = 0
        while f"layers.{i}.weight" in params:
            x = batched_linear(params[f"layers.{i}.weight"], params[f"layers.{i}.bias"], x)
            if f"layers.{i+2}.weight" in params:
                x = torch.relu(x)
            i += 2
        return x

    if share_mode == "medium":
        x = linear(params["layers.0.weight"][global_rep_id], params["layers.0.bias"][global_rep_id], pose)
        x = torch.relu(x)
        x = linear(params["layers.2.weight"][global_rep_id], params["layers.2.bias"][global_rep_id], x)
        x = torch.relu(x)

        part_x = []
        for pid in range(len(part_rep_ids)):
            rid = int(part_rep_ids[pid])
            y = linear(params["layers.4.weight"][rid], params["layers.4.bias"][rid], x)
            y = torch.relu(y)
            part_x.append(y)
        x = torch.stack(part_x, dim=0)[anchor_part_id]

        x = batched_linear(params["layers.6.weight"], params["layers.6.bias"], x)
        x = torch.relu(x)
        x = batched_linear(params["layers.8.weight"], params["layers.8.bias"], x)
        return x

    if share_mode == "aggressive":
        x = linear(params["layers.0.weight"][global_rep_id], params["layers.0.bias"][global_rep_id], pose)
        x = torch.relu(x)
        x = linear(params["layers.2.weight"][global_rep_id], params["layers.2.bias"][global_rep_id], x)
        x = torch.relu(x)
        x = linear(params["layers.4.weight"][global_rep_id], params["layers.4.bias"][global_rep_id], x)
        x = torch.relu(x)

        part_x = []
        for pid in range(len(part_rep_ids)):
            rid = int(part_rep_ids[pid])
            y = linear(params["layers.6.weight"][rid], params["layers.6.bias"][rid], x)
            y = torch.relu(y)
            part_x.append(y)
        x = torch.stack(part_x, dim=0)[anchor_part_id]

        x = batched_linear(params["layers.8.weight"], params["layers.8.bias"], x)
        return x

    raise ValueError(f"Unknown share_mode: {share_mode}")


def load_weights_grid_info(data_dir, device):
    weights_grid_path = path.join(data_dir, "gaussian", "lbs_weights_grid.npz")
    if not path.exists(weights_grid_path):
        raise FileNotFoundError(f"LBS weights grid not found: {weights_grid_path}")
    grid_info = dict(np.load(weights_grid_path, allow_pickle=True))
    for key in ["grid", "bbox_min", "bbox_max", "grid_dims"]:
        grid_info[key] = torch.as_tensor(grid_info[key], device=device)
    return grid_info


def build_anchor_part_id(weights_grid_info, xyz_ft):
    anchor_lbs = interpolate_skinningfield(weights_grid_info, xyz_ft)
    anchor_joint_id = torch.argmax(anchor_lbs, dim=-1)

    base_joint_to_part = [
        0, 4, 5, 0, 4, 5, 0, 4,
        5, 0, 4, 5, 1, 2, 3, 1,
        2, 3, 2, 3, 2, 3, 1, 1,
    ]
    num_joints = int(anchor_lbs.shape[-1])
    if num_joints > len(base_joint_to_part):
        extra = []
        for jid in range(len(base_joint_to_part), num_joints):
            if jid == 24:
                extra.append(1)
            elif 25 <= jid <= 39:
                extra.append(2)
            elif 40 <= jid <= 54:
                extra.append(3)
            else:
                extra.append(0)
        base_joint_to_part.extend(extra)
    joint_to_part = torch.tensor(base_joint_to_part[:num_joints], device=xyz_ft.device)

    return joint_to_part[anchor_joint_id]


def choose_representative_ids(xyz_ft, anchor_part_id, num_parts=6):
    global_centroid = xyz_ft.mean(dim=0)
    global_rep_id = torch.argmin(torch.norm(xyz_ft - global_centroid, dim=-1)).item()

    part_rep_ids = []
    for pid in range(num_parts):
        ids = torch.nonzero(anchor_part_id == pid, as_tuple=False).reshape(-1)
        if len(ids) == 0:
            part_rep_ids.append(global_rep_id)
            continue
        pts = xyz_ft[ids]
        centroid = pts.mean(dim=0)
        local = torch.argmin(torch.norm(pts - centroid, dim=-1))
        part_rep_ids.append(ids[local].item())
    return global_rep_id, torch.tensor(part_rep_ids, device=xyz_ft.device)


def representative_get_encoded_feature(self):
    if "get_encoded_feature" in self.cache_dict:
        return self.cache_dict["get_encoded_feature"]
    features = representative_vmap_mlp(
        self.encoder_feat_params,
        self.get_joint_features,
        self.anchor_part_id,
        self.global_rep_id,
        self.part_rep_ids,
        self.share_mode,
    )
    self.cache_dict["get_encoded_feature"] = features
    return features


def attach_representative_inference(gaussians, data_dir, share_mode, metadata_path=None):
    if share_mode not in {"baseline", "medium", "aggressive"}:
        raise ValueError(f"Unknown share_mode: {share_mode}")

    device = gaussians.xyz_ft.device
    weights_grid_info = getattr(gaussians, "weights_grid_info", None)
    if weights_grid_info is None:
        weights_grid_info = load_weights_grid_info(data_dir, device)
        gaussians.weights_grid_info = weights_grid_info

    anchor_part_id = build_anchor_part_id(weights_grid_info, gaussians.xyz_ft)
    global_rep_id, part_rep_ids = choose_representative_ids(gaussians.xyz_ft, anchor_part_id)

    gaussians.anchor_part_id = anchor_part_id
    gaussians.global_rep_id = int(global_rep_id)
    gaussians.part_rep_ids = part_rep_ids
    gaussians.share_mode = share_mode
    gaussians.__class__.get_encoded_feature = property(representative_get_encoded_feature)

    if metadata_path is not None:
        os.makedirs(path.dirname(metadata_path), exist_ok=True)
        part_counts = torch.bincount(anchor_part_id.detach().cpu(), minlength=len(PART_NAMES)).tolist()
        metadata = {
            "share_mode": share_mode,
            "global_rep_id": int(global_rep_id),
            "part_rep_ids": {name: int(part_rep_ids[i]) for i, name in enumerate(PART_NAMES)},
            "part_counts": {name: int(part_counts[i]) for i, name in enumerate(PART_NAMES)},
        }
        with open(metadata_path, "w", encoding="utf-8") as f:
            json.dump(metadata, f, ensure_ascii=False, indent=2)
    return gaussians

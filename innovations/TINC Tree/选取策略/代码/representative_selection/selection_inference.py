import json
import os
from os import path

import numpy as np
import torch

from utils.smpl_utils import interpolate_skinningfield


PART_NAMES = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]
LAYER_IDS = [0, 2, 4, 6, 8]


def linear(weight, bias, x):
    return torch.einsum("dc,c->d", weight, x) + bias


def batched_linear(weight, bias, x):
    return torch.einsum("kdc,kc->kd", weight, x) + bias


def baseline_vmap_mlp(params, pose):
    n_anchor = params["layers.0.weight"].shape[0]
    x = pose[None].tile([n_anchor, 1])
    for lid in LAYER_IDS:
        x = batched_linear(params[f"layers.{lid}.weight"], params[f"layers.{lid}.bias"], x)
        if lid != LAYER_IDS[-1]:
            x = torch.relu(x)
    return x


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

    joint_to_part = [
        0, 4, 5, 0, 4, 5, 0, 4,
        5, 0, 4, 5, 1, 2, 3, 1,
        2, 3, 2, 3, 2, 3, 1, 1,
    ]
    num_joints = int(anchor_lbs.shape[-1])
    if num_joints > len(joint_to_part):
        for jid in range(len(joint_to_part), num_joints):
            if jid == 24:
                joint_to_part.append(1)
            elif 25 <= jid <= 39:
                joint_to_part.append(2)
            elif 40 <= jid <= 54:
                joint_to_part.append(3)
            else:
                joint_to_part.append(0)
    joint_to_part = torch.tensor(joint_to_part[:num_joints], device=xyz_ft.device)
    return joint_to_part[anchor_joint_id]


def anchor_ids_for_part(anchor_part_id, pid):
    return torch.nonzero(anchor_part_id == pid, as_tuple=False).reshape(-1)


def choose_spatial_ids(xyz_ft, anchor_part_id, num_parts=6):
    global_centroid = xyz_ft.mean(dim=0)
    global_rep_id = torch.argmin(torch.norm(xyz_ft - global_centroid, dim=-1)).item()

    part_rep_ids = []
    for pid in range(num_parts):
        ids = anchor_ids_for_part(anchor_part_id, pid)
        if len(ids) == 0:
            part_rep_ids.append(global_rep_id)
            continue
        pts = xyz_ft[ids]
        centroid = pts.mean(dim=0)
        local = torch.argmin(torch.norm(pts - centroid, dim=-1))
        part_rep_ids.append(ids[local].item())
    return int(global_rep_id), torch.tensor(part_rep_ids, device=xyz_ft.device)


def flatten_layers(params, anchor_ids, layer_ids):
    chunks = []
    for aid in anchor_ids.tolist():
        per_anchor = []
        for lid in layer_ids:
            per_anchor.append(params[f"layers.{lid}.weight"][aid].reshape(-1).float())
            per_anchor.append(params[f"layers.{lid}.bias"][aid].reshape(-1).float())
        chunks.append(torch.cat(per_anchor))
    return torch.stack(chunks, dim=0)


def choose_medoid(params, anchor_ids, layer_ids):
    vecs = flatten_layers(params, anchor_ids, layer_ids)
    dists = torch.cdist(vecs, vecs)
    local_idx = torch.argmin(dists.mean(dim=1))
    return int(anchor_ids[local_idx].item())


def choose_medoid_ids(params, anchor_part_id, root_layer_ids, part_layer_ids, num_parts=6):
    device = anchor_part_id.device
    all_ids = torch.arange(params["layers.0.weight"].shape[0], device=device)
    global_rep_id = choose_medoid(params, all_ids, root_layer_ids)
    part_rep_ids = []
    for pid in range(num_parts):
        ids = anchor_ids_for_part(anchor_part_id, pid)
        if len(ids) == 0:
            part_rep_ids.append(global_rep_id)
        else:
            part_rep_ids.append(choose_medoid(params, ids, part_layer_ids))
    return int(global_rep_id), torch.tensor(part_rep_ids, device=device)


def layer_from_rep(params, lid, rep_id):
    return {
        "weight": params[f"layers.{lid}.weight"][int(rep_id)],
        "bias": params[f"layers.{lid}.bias"][int(rep_id)],
    }


def layer_mean(params, lid, anchor_ids):
    return {
        "weight": params[f"layers.{lid}.weight"][anchor_ids].mean(dim=0),
        "bias": params[f"layers.{lid}.bias"][anchor_ids].mean(dim=0),
    }


def build_shared_layers(params, xyz_ft, anchor_part_id, selection, share_mode):
    if share_mode == "medium":
        root_layer_ids = [0, 2]
        part_layer_ids = [4]
    elif share_mode == "aggressive":
        root_layer_ids = [0, 2, 4]
        part_layer_ids = [6]
    else:
        raise ValueError(f"Unknown share_mode: {share_mode}")

    all_ids = torch.arange(params["layers.0.weight"].shape[0], device=xyz_ft.device)
    shared = {"root": {}, "part": {}, "metadata": {}}

    if selection == "spatial":
        global_rep_id, part_rep_ids = choose_spatial_ids(xyz_ft, anchor_part_id)
        for lid in root_layer_ids:
            shared["root"][lid] = layer_from_rep(params, lid, global_rep_id)
        for lid in part_layer_ids:
            shared["part"][lid] = [layer_from_rep(params, lid, rid) for rid in part_rep_ids.tolist()]
        shared["metadata"].update(global_rep_id=global_rep_id, part_rep_ids=part_rep_ids.tolist())
    elif selection == "mean":
        for lid in root_layer_ids:
            shared["root"][lid] = layer_mean(params, lid, all_ids)
        part_rep_ids = []
        for lid in part_layer_ids:
            layers = []
            for pid in range(len(PART_NAMES)):
                ids = anchor_ids_for_part(anchor_part_id, pid)
                if len(ids) == 0:
                    ids = all_ids
                layers.append(layer_mean(params, lid, ids))
                part_rep_ids.append(None)
            shared["part"][lid] = layers
        shared["metadata"].update(global_rep_id=None, part_rep_ids=part_rep_ids[: len(PART_NAMES)])
    elif selection == "medoid":
        global_rep_id, part_rep_ids = choose_medoid_ids(params, anchor_part_id, root_layer_ids, part_layer_ids)
        for lid in root_layer_ids:
            shared["root"][lid] = layer_from_rep(params, lid, global_rep_id)
        for lid in part_layer_ids:
            shared["part"][lid] = [layer_from_rep(params, lid, rid) for rid in part_rep_ids.tolist()]
        shared["metadata"].update(global_rep_id=global_rep_id, part_rep_ids=part_rep_ids.tolist())
    else:
        raise ValueError(f"Unknown selection: {selection}")

    shared["metadata"].update(selection=selection, share_mode=share_mode)
    return shared


def selection_vmap_mlp(params, pose, anchor_part_id, shared, share_mode):
    if share_mode == "baseline":
        return baseline_vmap_mlp(params, pose)

    if share_mode == "medium":
        x = linear(shared["root"][0]["weight"], shared["root"][0]["bias"], pose)
        x = torch.relu(x)
        x = linear(shared["root"][2]["weight"], shared["root"][2]["bias"], x)
        x = torch.relu(x)

        part_x = []
        for pid in range(len(PART_NAMES)):
            layer = shared["part"][4][pid]
            y = linear(layer["weight"], layer["bias"], x)
            y = torch.relu(y)
            part_x.append(y)
        x = torch.stack(part_x, dim=0)[anchor_part_id]

        x = batched_linear(params["layers.6.weight"], params["layers.6.bias"], x)
        x = torch.relu(x)
        x = batched_linear(params["layers.8.weight"], params["layers.8.bias"], x)
        return x

    if share_mode == "aggressive":
        x = linear(shared["root"][0]["weight"], shared["root"][0]["bias"], pose)
        x = torch.relu(x)
        x = linear(shared["root"][2]["weight"], shared["root"][2]["bias"], x)
        x = torch.relu(x)
        x = linear(shared["root"][4]["weight"], shared["root"][4]["bias"], x)
        x = torch.relu(x)

        part_x = []
        for pid in range(len(PART_NAMES)):
            layer = shared["part"][6][pid]
            y = linear(layer["weight"], layer["bias"], x)
            y = torch.relu(y)
            part_x.append(y)
        x = torch.stack(part_x, dim=0)[anchor_part_id]

        x = batched_linear(params["layers.8.weight"], params["layers.8.bias"], x)
        return x

    raise ValueError(f"Unknown share_mode: {share_mode}")


def selection_get_encoded_feature(self):
    if "get_encoded_feature" in self.cache_dict:
        return self.cache_dict["get_encoded_feature"]
    features = selection_vmap_mlp(
        self.encoder_feat_params,
        self.get_joint_features,
        self.selection_anchor_part_id,
        self.selection_shared_layers,
        self.selection_share_mode,
    )
    self.cache_dict["get_encoded_feature"] = features
    return features


def attach_selection_inference(gaussians, data_dir, selection, share_mode, metadata_path=None):
    if selection == "baseline" or share_mode == "baseline":
        selection = "baseline"
        share_mode = "baseline"

    if selection != "baseline" and selection not in {"spatial", "mean", "medoid"}:
        raise ValueError(f"Unknown selection: {selection}")
    if share_mode not in {"baseline", "medium", "aggressive"}:
        raise ValueError(f"Unknown share_mode: {share_mode}")

    device = gaussians.xyz_ft.device
    weights_grid_info = getattr(gaussians, "weights_grid_info", None)
    if weights_grid_info is None:
        weights_grid_info = load_weights_grid_info(data_dir, device)
        gaussians.weights_grid_info = weights_grid_info
    anchor_part_id = build_anchor_part_id(weights_grid_info, gaussians.xyz_ft)

    if share_mode == "baseline":
        shared = {"metadata": {"selection": "baseline", "share_mode": "baseline"}}
    else:
        shared = build_shared_layers(gaussians.encoder_feat_params, gaussians.xyz_ft, anchor_part_id, selection, share_mode)

    gaussians.selection_anchor_part_id = anchor_part_id
    gaussians.selection_shared_layers = shared
    gaussians.selection_selection = selection
    gaussians.selection_share_mode = share_mode
    gaussians.__class__.get_encoded_feature = property(selection_get_encoded_feature)

    if metadata_path is not None:
        os.makedirs(path.dirname(metadata_path), exist_ok=True)
        part_counts = torch.bincount(anchor_part_id.detach().cpu(), minlength=len(PART_NAMES)).tolist()
        metadata = {
            "selection": selection,
            "share_mode": share_mode,
            "part_counts": {name: int(part_counts[i]) for i, name in enumerate(PART_NAMES)},
        }
        metadata.update(shared["metadata"])
        if metadata.get("part_rep_ids") is not None:
            metadata["part_rep_ids"] = {
                name: (None if metadata["part_rep_ids"][i] is None else int(metadata["part_rep_ids"][i]))
                for i, name in enumerate(PART_NAMES)
            }
        with open(metadata_path, "w", encoding="utf-8") as f:
            json.dump(metadata, f, ensure_ascii=False, indent=2)
    return gaussians

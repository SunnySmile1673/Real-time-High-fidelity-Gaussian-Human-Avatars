import csv
import json
from pathlib import Path

import torch
import torch.nn.functional as F


PART_NAMES = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]


def linear(x, weight, bias):
    return x @ weight.t() + bias


def run_trunk(pose, state_dict, part_id):
    x = linear(pose, state_dict[f"trunks.{part_id}.0.weight"], state_dict[f"trunks.{part_id}.0.bias"])
    x = F.relu(x)
    x = linear(x, state_dict[f"trunks.{part_id}.2.weight"], state_dict[f"trunks.{part_id}.2.bias"])
    return x


def greedy_group_from_distance(dist, tau):
    reps = []
    rep_indices = []
    for i in range(dist.shape[0]):
        if not reps:
            reps.append(i)
            rep_indices.append(i)
            continue
        d = dist[i, torch.tensor(reps, dtype=torch.long)]
        best_pos = int(torch.argmin(d).item())
        if float(d[best_pos].item()) <= tau:
            rep_indices.append(reps[best_pos])
        else:
            reps.append(i)
            rep_indices.append(i)
    return torch.tensor(rep_indices, dtype=torch.long)


def evaluate(checkpoint_path, poses_path, out_dir, max_frames=1000):
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    ckpt = torch.load(checkpoint_path, map_location="cpu")
    sd = ckpt["state_dict"]
    anchor_part_id = ckpt["anchor_part_id"].long()
    w1 = sd["adapter_w1"].float()
    b1 = sd["adapter_b1"].float()
    w2 = sd["adapter_w2"].float()
    b2 = sd["adapter_b2"].float()

    poses_raw = json.load(open(poses_path, "r", encoding="utf-8"))
    poses_full = torch.tensor([x["pose"] for x in poses_raw[:max_frames]], dtype=torch.float32)
    poses = poses_full[:, 3 : 22 * 3]
    frame_count = int(poses.shape[0])

    part_features = torch.stack([run_trunk(poses, sd, pid) for pid in range(6)], dim=1)
    selected = part_features[:, anchor_part_id, :]
    hidden = F.relu(torch.einsum("ahf,baf->bah", w1, selected) + b1[None])
    delta = torch.einsum("aoh,bah->bao", w2, hidden) + b2[None]
    delta_mean_abs = float(delta.abs().mean().item())

    taus = [0.02, 0.05, 0.10, 0.15, 0.20, 0.30, 0.50]
    rows = []
    part_rows = []
    total_rows = int(w1.shape[0] * w1.shape[1])
    original_w1_bytes = total_rows * int(w1.shape[2])
    original_adapter_mac = int(w1.numel() + w2.numel())
    total_mlp_mac = 1_759_872

    part_cache = []
    for part_id in range(6):
        anchors = torch.nonzero(anchor_part_id == part_id, as_tuple=False).flatten()
        local_pairs = []
        local_rows = []
        for a in anchors.tolist():
            for h in range(w1.shape[1]):
                local_pairs.append((a, h))
                local_rows.append(torch.cat([w1[a, h], b1[a, h].view(1)], dim=0))
        local_rows = torch.stack(local_rows, dim=0)
        denom = local_rows.abs().mean(dim=1).clamp_min(1e-8)
        dist = torch.cdist(local_rows, local_rows, p=1) / local_rows.shape[1]
        dist = dist / denom[:, None]
        part_cache.append((part_id, anchors, local_pairs, dist))

    for tau in taus:
        approx_hidden = hidden.clone()
        representative_rows = 0
        reused_rows = 0
        map_storage_bytes = total_rows * 2

        for part_id, anchors, local_pairs, dist in part_cache:
            rep_map = greedy_group_from_distance(dist, tau)
            local_reps = int(torch.unique(rep_map).numel())
            local_reused = int((rep_map != torch.arange(rep_map.numel())).sum().item())
            representative_rows += local_reps
            reused_rows += local_reused

            for idx, rep_idx in enumerate(rep_map.tolist()):
                if rep_idx == idx:
                    continue
                a, h = local_pairs[idx]
                ra, rh = local_pairs[rep_idx]
                approx_hidden[:, a, h] = F.relu(
                    (part_features[:, part_id, :] * w1[ra, rh]).sum(dim=1) + b1[ra, rh]
                )

            part_rows.append(
                {
                    "tau": tau,
                    "part_id": part_id,
                    "part_name": PART_NAMES[part_id],
                    "anchors": int(anchors.numel()),
                    "rows": int(len(local_pairs)),
                    "representative_rows": local_reps,
                    "reused_rows": local_reused,
                    "row_reuse_rate": local_reused / max(len(local_pairs), 1),
                }
            )

        approx_delta = torch.einsum("aoh,bah->bao", w2, approx_hidden) + b2[None]
        err = approx_delta - delta
        mae = float(err.abs().mean().item())
        rmse = float(torch.sqrt((err * err).mean()).item())
        p95 = float(torch.quantile(err.abs().flatten(), 0.95).item())
        max_abs = float(err.abs().max().item())

        rep_w1_bytes = representative_rows * int(w1.shape[2])
        estimated_w1_storage_bytes = rep_w1_bytes + map_storage_bytes
        rows.append(
            {
                "tau": tau,
                "frame_count": frame_count,
                "total_w1_rows": total_rows,
                "representative_rows": representative_rows,
                "reused_rows": reused_rows,
                "row_reuse_rate": reused_rows / total_rows,
                "w1_mac_saved": reused_rows * int(w1.shape[2]),
                "w1_mac_saved_rate": reused_rows / total_rows,
                "adapter_mac_saved_rate": (reused_rows * int(w1.shape[2])) / original_adapter_mac,
                "total_mlp_mac_saved_rate": (reused_rows * int(w1.shape[2])) / total_mlp_mac,
                "original_w1_storage_bytes": original_w1_bytes,
                "estimated_w1_storage_bytes": estimated_w1_storage_bytes,
                "w1_storage_saved_rate": 1.0 - estimated_w1_storage_bytes / original_w1_bytes,
                "delta_mean_abs": delta_mean_abs,
                "delta_mae": mae,
                "delta_rmse": rmse,
                "delta_mae_over_mean_abs": mae / max(delta_mean_abs, 1e-8),
                "delta_p95_abs": p95,
                "delta_max_abs": max_abs,
            }
        )

    with open(out_dir / "w1_reuse_summary.csv", "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)
    with open(out_dir / "w1_reuse_by_part.csv", "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=list(part_rows[0].keys()))
        writer.writeheader()
        writer.writerows(part_rows)
    with open(out_dir / "w1_reuse_summary.json", "w", encoding="utf-8") as f:
        json.dump({"summary": rows, "by_part": part_rows}, f, indent=2)

    for row in rows:
        print(row)


if __name__ == "__main__":
    evaluate(
        "/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/results_generalization_v2/checkpoints/smallmlp_medium.pth",
        "/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/source_model_files/poses.json",
        "/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/results_generalization_v2/w1_reuse_analysis",
    )

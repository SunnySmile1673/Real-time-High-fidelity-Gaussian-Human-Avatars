import csv
import json
from pathlib import Path

import torch
import torch.nn.functional as F


PART_NAMES = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]
ROOT = Path("/root/autodl-tmp/mmlphuman/small_mlp_first2000_stride2_white_jacket_fullgt")
CKPT = ROOT / "results_generalization_v2/checkpoints/smallmlp_medium.pth"
POSES = ROOT / "source_model_files/poses.json"
OUT = ROOT / "results_generalization_v2/morton_reuse_analysis"


def linear(x, w, b):
    return x @ w.t() + b


def run_trunk(pose, sd, pid):
    x = F.relu(linear(pose, sd[f"trunks.{pid}.0.weight"].float(), sd[f"trunks.{pid}.0.bias"].float()))
    return linear(x, sd[f"trunks.{pid}.2.weight"].float(), sd[f"trunks.{pid}.2.bias"].float())


def write_csv(path, rows):
    if not rows:
        return
    keys = []
    for row in rows:
        for key in row:
            if key not in keys:
                keys.append(key)
    with open(path, "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=keys)
        writer.writeheader()
        writer.writerows(rows)


def morton_codes(coords, bits=10):
    coords = coords.float()
    lo = coords.amin(dim=0, keepdim=True)
    hi = coords.amax(dim=0, keepdim=True)
    q = torch.round((coords - lo) / (hi - lo).clamp_min(1e-8) * ((1 << bits) - 1)).long()
    codes = torch.zeros(q.shape[0], dtype=torch.long)
    dims = q.shape[1]
    for bit in range(bits):
        for dim in range(dims):
            codes |= ((q[:, dim] >> bit) & 1) << (bit * dims + dim)
    return codes


def pca_coords(vecs, dims=4):
    x = vecs.float()
    x = x - x.mean(dim=0, keepdim=True)
    _, _, vh = torch.linalg.svd(x, full_matrices=False)
    return x @ vh[:dims].t()


def make_rows(w1, b1, anchor_part_id, anchors=None):
    pairs = []
    vecs = []
    if anchors is None:
        anchors = list(range(w1.shape[0]))
    for anchor in anchors:
        for hidden_id in range(w1.shape[1]):
            pairs.append((int(anchor), int(hidden_id), int(anchor_part_id[anchor].item())))
            vecs.append(torch.cat([w1[anchor, hidden_id].float(), b1[anchor, hidden_id].float().view(1)]))
    return pairs, torch.stack(vecs)


def eval_weight_order(name, pairs, vecs, thresholds):
    coords = pca_coords(vecs, dims=4)
    codes = morton_codes(coords, bits=10)
    order = torch.argsort(codes, stable=True)
    rows = []
    prev_idx = order[:-1]
    cur_idx = order[1:]
    cur = vecs[cur_idx]
    prev = vecs[prev_idx]
    dist = (cur - prev).abs().mean(dim=1) / cur.abs().mean(dim=1).clamp_min(1e-8)
    same_part = torch.tensor([pairs[int(a)][2] == pairs[int(b)][2] for a, b in zip(cur_idx, prev_idx)], dtype=torch.bool)
    for th in thresholds:
        mask = dist <= th
        rows.append(
            {
                "criterion": "weight_prev_morton",
                "order_scope": name,
                "threshold": th,
                "candidate_edges": int(dist.numel()),
                "hit_edges": int(mask.sum()),
                "hit_rate": float(mask.float().mean()),
                "same_part_hit_rate": float((mask & same_part).float().mean()),
                "cross_part_hit_rate": float((mask & ~same_part).float().mean()),
                "mean_hit_distance": float(dist[mask].mean()) if mask.any() else None,
            }
        )
    return rows, order


def eval_hidden_order(name, ordered_pairs, hidden, delta, thresholds):
    rows = []
    # Only compare adjacent rows whose hidden_id is the same, otherwise the hidden scalar slot is unrelated.
    edges = []
    for i in range(1, len(ordered_pairs)):
        prev_anchor, prev_h, prev_part = ordered_pairs[i - 1]
        anchor, h, part = ordered_pairs[i]
        if prev_part == part and prev_h == h and prev_anchor != anchor:
            edges.append((prev_anchor, anchor, h))
    if not edges:
        return [
            {
                "criterion": "hidden_prev_morton",
                "order_scope": name,
                "threshold": th,
                "candidate_edges": 0,
                "hit_rate": 0.0,
            }
            for th in thresholds
        ]

    delta_mean_abs = float(delta.abs().mean())
    for th in thresholds:
        cand = 0
        hit = 0
        errs = []
        for prev_anchor, anchor, h in edges:
            cur_h = hidden[:, anchor, h]
            prev_h = hidden[:, prev_anchor, h]
            denom = cur_h.abs().clamp_min(1e-8)
            score = (cur_h - prev_h).abs() / denom
            mask = score <= th
            cand += int(score.numel())
            hit += int(mask.sum())
            if mask.any():
                errs.append((delta[:, anchor, :] - delta[:, prev_anchor, :]).abs()[mask].flatten())
        row = {
            "criterion": "hidden_prev_morton",
            "order_scope": name,
            "threshold": th,
            "candidate_edges": cand,
            "hit_count": hit,
            "hit_rate": hit / max(cand, 1),
        }
        if errs:
            e = torch.cat(errs)
            row.update(
                {
                    "coeff_mae": float(e.mean()),
                    "coeff_rmse": float(torch.sqrt((e * e).mean())),
                    "coeff_p95_abs": float(torch.quantile(e, 0.95)),
                    "coeff_max_abs": float(e.max()),
                    "coeff_mae_over_delta_mean_abs": float(e.mean() / max(delta_mean_abs, 1e-8)),
                }
            )
        rows.append(row)
    return rows


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    ckpt = torch.load(CKPT, map_location="cpu")
    sd = ckpt["state_dict"]
    anchor_part_id = ckpt["anchor_part_id"].long()
    w1 = sd["adapter_w1"].float()
    b1 = sd["adapter_b1"].float()
    w2 = sd["adapter_w2"].float()
    b2 = sd["adapter_b2"].float()

    poses_raw = json.load(open(POSES, "r", encoding="utf-8"))
    poses_full = torch.tensor([item["pose"] for item in poses_raw[:200]], dtype=torch.float32)
    poses = poses_full[:, 3 : 22 * 3]
    part_features = torch.stack([run_trunk(poses, sd, pid) for pid in range(6)], dim=1)
    selected = part_features[:, anchor_part_id, :]
    hidden = F.relu(torch.einsum("ahf,baf->bah", w1, selected) + b1[None])
    delta = torch.einsum("aoh,bah->bao", w2, hidden) + b2[None]

    weight_thresholds = [0.3, 0.5, 0.75, 1.0]
    hidden_thresholds = [0.5, 0.75, 1.0, 1.25]

    all_rows = []
    all_pairs, all_vecs = make_rows(w1, b1, anchor_part_id)
    rows, order = eval_weight_order("global_one_morton", all_pairs, all_vecs, weight_thresholds)
    all_rows.extend(rows)
    ordered_pairs_global = [all_pairs[int(i)] for i in order.tolist()]

    hidden_rows = []
    hidden_rows.extend(eval_hidden_order("global_one_morton", ordered_pairs_global, hidden, delta, hidden_thresholds))

    part_weight_rows = []
    ordered_pairs_part_all = []
    for pid in range(6):
        anchors = torch.nonzero(anchor_part_id == pid, as_tuple=False).flatten().tolist()
        pairs, vecs = make_rows(w1, b1, anchor_part_id, anchors)
        rows, order = eval_weight_order(f"per_part_morton_part{pid}", pairs, vecs, weight_thresholds)
        part_weight_rows.extend(rows)
        ordered_pairs = [pairs[int(i)] for i in order.tolist()]
        ordered_pairs_part_all.extend(ordered_pairs)
        hidden_rows.extend(eval_hidden_order(f"per_part_morton_part{pid}", ordered_pairs, hidden, delta, hidden_thresholds))

    # Aggregate per-part Morton as one sequence without cross-part edges.
    rows = []
    for th in weight_thresholds:
        hits = sum(r["hit_edges"] for r in part_weight_rows if r["threshold"] == th)
        cand = sum(r["candidate_edges"] for r in part_weight_rows if r["threshold"] == th)
        rows.append(
            {
                "criterion": "weight_prev_morton",
                "order_scope": "per_part_morton_aggregate",
                "threshold": th,
                "candidate_edges": cand,
                "hit_edges": hits,
                "hit_rate": hits / max(cand, 1),
                "same_part_hit_rate": hits / max(cand, 1),
                "cross_part_hit_rate": 0.0,
            }
        )
    all_rows.extend(rows)
    all_rows.extend(part_weight_rows)

    # Aggregate hidden rows for per-part.
    for th in hidden_thresholds:
        selected_rows = [r for r in hidden_rows if r["order_scope"].startswith("per_part_morton_part") and r["threshold"] == th]
        cand = sum(r.get("candidate_edges", 0) for r in selected_rows)
        hit = sum(r.get("hit_count", 0) for r in selected_rows)
        errs_meta = []
        # Recompute aggregate from available weighted means is unsafe; report hit only and leave error to part CSV.
        hidden_rows.append(
            {
                "criterion": "hidden_prev_morton",
                "order_scope": "per_part_morton_aggregate",
                "threshold": th,
                "candidate_edges": cand,
                "hit_count": hit,
                "hit_rate": hit / max(cand, 1),
                "note": "error metrics are in per-part rows",
            }
        )

    write_csv(OUT / "morton_weight_reuse_summary.csv", all_rows)
    write_csv(OUT / "morton_hidden_reuse_summary.csv", hidden_rows)
    json.dump(
        {
            "weight": all_rows,
            "hidden": hidden_rows,
            "meta": {
                "frames": int(poses.shape[0]),
                "morton_dims": 4,
                "morton_bits": 10,
                "delta_mean_abs": float(delta.abs().mean()),
            },
        },
        open(OUT / "morton_reuse_summary.json", "w", encoding="utf-8"),
        indent=2,
    )
    print("OUT", OUT)
    print("WEIGHT_SUMMARY", [r for r in all_rows if r["order_scope"] in ("global_one_morton", "per_part_morton_aggregate")])
    print("HIDDEN_SUMMARY", [r for r in hidden_rows if r["order_scope"] in ("global_one_morton", "per_part_morton_aggregate")])


if __name__ == "__main__":
    main()

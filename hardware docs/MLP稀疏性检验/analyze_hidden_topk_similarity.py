import csv
import json
from pathlib import Path

import torch
import torch.nn.functional as F


PART_NAMES = ["torso", "head_neck", "left_arm", "right_arm", "left_leg", "right_leg"]
ROOT = Path("/root/autodl-tmp/mmlphuman/small_mlp_first2000_stride2_white_jacket_fullgt")
CKPT = ROOT / "results_generalization_v2/checkpoints/smallmlp_medium.pth"
POSES = ROOT / "source_model_files/poses.json"
OUT = ROOT / "results_generalization_v2/mid_similarity_analysis"


def linear(x, w, b):
    return x @ w.t() + b


def run_trunk(pose, sd, pid):
    x = F.relu(linear(pose, sd[f"trunks.{pid}.0.weight"].float(), sd[f"trunks.{pid}.0.bias"].float()))
    return linear(x, sd[f"trunks.{pid}.2.weight"].float(), sd[f"trunks.{pid}.2.bias"].float())


def write_csv(path, rows):
    keys = []
    for row in rows:
        for key in row:
            if key not in keys:
                keys.append(key)
    with open(path, "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=keys)
        writer.writeheader()
        writer.writerows(rows)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    ckpt = torch.load(CKPT, map_location="cpu")
    sd = ckpt["state_dict"]
    anchor_part_id = ckpt["anchor_part_id"].long()
    poses_raw = json.load(open(POSES, "r", encoding="utf-8"))
    poses_full = torch.tensor([item["pose"] for item in poses_raw[:200]], dtype=torch.float32)
    poses = poses_full[:, 3 : 22 * 3]

    w1 = sd["adapter_w1"].float()
    b1 = sd["adapter_b1"].float()
    w2 = sd["adapter_w2"].float()
    b2 = sd["adapter_b2"].float()
    part_features = torch.stack([run_trunk(poses, sd, pid) for pid in range(6)], dim=1)
    selected = part_features[:, anchor_part_id, :]
    hidden = F.relu(torch.einsum("ahf,baf->bah", w1, selected) + b1[None])
    delta = torch.einsum("aoh,bah->bao", w2, hidden) + b2[None]
    delta_mean_abs = float(delta.abs().mean())

    thresholds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
    rows = []
    by_part_rows = []

    for k in [1, 3, 5]:
        for th in thresholds:
            cand = 0
            hit = 0
            errs = []
            dists_hit = []
            for pid in range(6):
                anchors = torch.nonzero(anchor_part_id == pid, as_tuple=False).flatten()
                part_cand = 0
                part_hit = 0
                part_errs = []
                part_dists = []
                for frame in range(hidden.shape[0]):
                    h = hidden[frame, anchors, :]
                    y = delta[frame, anchors, :]
                    n = h.shape[0]
                    denom = h.abs().mean(dim=1).clamp_min(1e-8)
                    dist = torch.cdist(h, h, p=1) / h.shape[1]
                    dist = dist / denom[:, None]
                    dist.fill_diagonal_(float("inf"))
                    top = torch.topk(dist, k=min(k, n - 1), largest=False, dim=1)
                    best_dist = top.values[:, 0]
                    best_idx = top.indices[:, 0]
                    mask = best_dist <= th
                    part_cand += n
                    part_hit += int(mask.sum())
                    if mask.any():
                        err = (y - y[best_idx]).abs()[mask].flatten()
                        part_errs.append(err)
                        part_dists.append(best_dist[mask])
                cand += part_cand
                hit += part_hit
                if part_errs:
                    e = torch.cat(part_errs)
                    d = torch.cat(part_dists)
                    errs.append(e)
                    dists_hit.append(d)
                    by_part_rows.append(
                        {
                            "method": f"hidden_top{k}",
                            "part_id": pid,
                            "part_name": PART_NAMES[pid],
                            "threshold": th,
                            "candidate_count": part_cand,
                            "hit_count": part_hit,
                            "hit_rate": part_hit / max(part_cand, 1),
                            "hit_hidden_dist_mean": float(d.mean()),
                            "coeff_mae": float(e.mean()),
                            "coeff_rmse": float(torch.sqrt((e * e).mean())),
                            "coeff_p95_abs": float(torch.quantile(e, 0.95)),
                            "coeff_max_abs": float(e.max()),
                            "coeff_mae_over_delta_mean_abs": float(e.mean() / max(delta_mean_abs, 1e-8)),
                        }
                    )
                else:
                    by_part_rows.append(
                        {
                            "method": f"hidden_top{k}",
                            "part_id": pid,
                            "part_name": PART_NAMES[pid],
                            "threshold": th,
                            "candidate_count": part_cand,
                            "hit_count": 0,
                            "hit_rate": 0.0,
                        }
                    )
            if errs:
                e = torch.cat(errs)
                d = torch.cat(dists_hit)
                rows.append(
                    {
                        "method": f"hidden_top{k}",
                        "scope": "all_parts",
                        "threshold": th,
                        "candidate_count": cand,
                        "hit_count": hit,
                        "hit_rate": hit / max(cand, 1),
                        "hit_hidden_dist_mean": float(d.mean()),
                        "coeff_mae": float(e.mean()),
                        "coeff_rmse": float(torch.sqrt((e * e).mean())),
                        "coeff_p95_abs": float(torch.quantile(e, 0.95)),
                        "coeff_max_abs": float(e.max()),
                        "coeff_mae_over_delta_mean_abs": float(e.mean() / max(delta_mean_abs, 1e-8)),
                    }
                )
            else:
                rows.append(
                    {
                        "method": f"hidden_top{k}",
                        "scope": "all_parts",
                        "threshold": th,
                        "candidate_count": cand,
                        "hit_count": 0,
                        "hit_rate": 0.0,
                    }
                )

    write_csv(OUT / "hidden_topk_reuse_summary.csv", rows)
    write_csv(OUT / "hidden_topk_reuse_by_part.csv", by_part_rows)
    json.dump({"summary": rows, "by_part": by_part_rows, "delta_mean_abs": delta_mean_abs}, open(OUT / "hidden_topk_reuse_summary.json", "w", encoding="utf-8"), indent=2)
    print("SUMMARY", rows)
    print("delta_mean_abs", delta_mean_abs)


if __name__ == "__main__":
    main()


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


def quantiles(vals):
    t = torch.tensor(vals, dtype=torch.float32)
    return {
        "mean": float(t.mean()),
        "p50": float(torch.quantile(t, 0.5)),
        "p90": float(torch.quantile(t, 0.9)),
        "p95": float(torch.quantile(t, 0.95)),
        "p99": float(torch.quantile(t, 0.99)),
        "min": float(t.min()),
        "max": float(t.max()),
    }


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


def nearest_weight_stats(w1, b1, anchor_part_id):
    thresholds = [0.10, 0.20, 0.30, 0.50, 0.75, 1.00]
    all_top1, all_top3, all_top5 = [], [], []
    by_part = []

    for pid in range(6):
        anchors = torch.nonzero(anchor_part_id == pid, as_tuple=False).flatten()
        vecs = []
        for anchor in anchors.tolist():
            for hidden_id in range(w1.shape[1]):
                vecs.append(torch.cat([w1[anchor, hidden_id].float(), b1[anchor, hidden_id].float().view(1)]))
        vecs = torch.stack(vecs)
        n = vecs.shape[0]
        denom = vecs.abs().mean(dim=1).clamp_min(1e-8)
        dist = torch.cdist(vecs, vecs, p=1) / vecs.shape[1]
        dist = dist / denom[:, None]
        dist.fill_diagonal_(float("inf"))
        top = torch.topk(dist, k=min(5, n - 1), largest=False, dim=1).values
        top1 = top[:, 0].cpu()
        top3 = top[:, : min(3, top.shape[1])].min(dim=1).values.cpu()
        top5 = top[:, : min(5, top.shape[1])].min(dim=1).values.cpu()
        all_top1.extend(top1.tolist())
        all_top3.extend(top3.tolist())
        all_top5.extend(top5.tolist())

        row = {"part_id": pid, "part_name": PART_NAMES[pid], "anchors": int(anchors.numel()), "rows": n}
        for name, vals in [("top1", top1), ("top3", top3), ("top5", top5)]:
            for k, v in quantiles(vals.tolist()).items():
                row[f"{name}_{k}"] = v
            for th in thresholds:
                row[f"{name}_le_{th}"] = float((vals <= th).float().mean())
        by_part.append(row)

    summary = []
    for name, vals in [("top1", all_top1), ("top3", all_top3), ("top5", all_top5)]:
        row = {"scope": "all_parts", "metric": name, "rows": len(vals)}
        row.update(quantiles(vals))
        t = torch.tensor(vals)
        for th in thresholds:
            row[f"le_{th}"] = float((t <= th).float().mean())
        summary.append(row)
    return summary, by_part


def hidden_reuse_stats(sd, poses, anchor_part_id):
    w1 = sd["adapter_w1"].float()
    b1 = sd["adapter_b1"].float()
    w2 = sd["adapter_w2"].float()
    b2 = sd["adapter_b2"].float()
    part_features = torch.stack([run_trunk(poses, sd, pid) for pid in range(6)], dim=1)
    selected = part_features[:, anchor_part_id, :]
    hidden = F.relu(torch.einsum("ahf,baf->bah", w1, selected) + b1[None])
    delta = torch.einsum("aoh,bah->bao", w2, hidden) + b2[None]
    delta_mean_abs = float(delta.abs().mean())
    thresholds = [0.02, 0.05, 0.10, 0.20, 0.30, 0.50]

    by_part = []
    summary = []
    for th in thresholds:
        cand = 0
        hit = 0
        errs = []
        for pid in range(6):
            anchors = torch.nonzero(anchor_part_id == pid, as_tuple=False).flatten().tolist()
            part_cand = 0
            part_hit = 0
            part_errs = []
            for idx in range(1, len(anchors)):
                anchor = anchors[idx]
                prev = anchors[idx - 1]
                current_hidden = hidden[:, anchor, :]
                prev_hidden = hidden[:, prev, :]
                score = (current_hidden - prev_hidden).abs().mean(dim=1) / current_hidden.abs().mean(dim=1).clamp_min(1e-8)
                mask = score <= th
                err = (delta[:, anchor, :] - delta[:, prev, :]).abs()
                part_cand += int(score.numel())
                part_hit += int(mask.sum())
                if mask.any():
                    part_errs.append(err[mask].flatten())
            cand += part_cand
            hit += part_hit
            if part_errs:
                e = torch.cat(part_errs)
                errs.append(e)
                by_part.append(
                    {
                        "method": "prev_anchor_hidden",
                        "part_id": pid,
                        "part_name": PART_NAMES[pid],
                        "threshold": th,
                        "candidate_count": part_cand,
                        "hit_count": part_hit,
                        "hit_rate": part_hit / max(part_cand, 1),
                        "coeff_mae": float(e.mean()),
                        "coeff_rmse": float(torch.sqrt((e * e).mean())),
                        "coeff_p95_abs": float(torch.quantile(e, 0.95)),
                        "coeff_max_abs": float(e.max()),
                        "coeff_mae_over_delta_mean_abs": float(e.mean() / max(delta_mean_abs, 1e-8)),
                    }
                )
            else:
                by_part.append(
                    {
                        "method": "prev_anchor_hidden",
                        "part_id": pid,
                        "part_name": PART_NAMES[pid],
                        "threshold": th,
                        "candidate_count": part_cand,
                        "hit_count": part_hit,
                        "hit_rate": 0.0,
                    }
                )

        if errs:
            e = torch.cat(errs)
            summary.append(
                {
                    "method": "prev_anchor_hidden",
                    "scope": "all_parts",
                    "threshold": th,
                    "candidate_count": cand,
                    "hit_count": hit,
                    "hit_rate": hit / max(cand, 1),
                    "coeff_mae": float(e.mean()),
                    "coeff_rmse": float(torch.sqrt((e * e).mean())),
                    "coeff_p95_abs": float(torch.quantile(e, 0.95)),
                    "coeff_max_abs": float(e.max()),
                    "coeff_mae_over_delta_mean_abs": float(e.mean() / max(delta_mean_abs, 1e-8)),
                }
            )
        else:
            summary.append(
                {
                    "method": "prev_anchor_hidden",
                    "scope": "all_parts",
                    "threshold": th,
                    "candidate_count": cand,
                    "hit_count": 0,
                    "hit_rate": 0.0,
                }
            )
    return by_part, summary, {"delta_mean_abs": delta_mean_abs, "frame_count": int(poses.shape[0])}


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    ckpt = torch.load(CKPT, map_location="cpu")
    sd = ckpt["state_dict"]
    anchor_part_id = ckpt["anchor_part_id"].long()
    poses_raw = json.load(open(POSES, "r", encoding="utf-8"))
    poses_full = torch.tensor([item["pose"] for item in poses_raw[:1000]], dtype=torch.float32)
    poses = poses_full[:, 3 : 22 * 3]

    weight_summary, weight_by_part = nearest_weight_stats(sd["adapter_w1"].float(), sd["adapter_b1"].float(), anchor_part_id)
    hidden_by_part, hidden_summary, meta = hidden_reuse_stats(sd, poses, anchor_part_id)

    write_csv(OUT / "weight_topk_similarity_summary.csv", weight_summary)
    write_csv(OUT / "weight_topk_similarity_by_part.csv", weight_by_part)
    write_csv(OUT / "hidden_reuse_by_part.csv", hidden_by_part)
    write_csv(OUT / "hidden_reuse_summary.csv", hidden_summary)
    json.dump(
        {
            "weight_summary": weight_summary,
            "weight_by_part": weight_by_part,
            "hidden_summary": hidden_summary,
            "meta": meta,
        },
        open(OUT / "mid_similarity_summary.json", "w", encoding="utf-8"),
        indent=2,
    )
    print("OUT", OUT)
    print("WEIGHT", weight_summary)
    print("HIDDEN", hidden_summary)
    print("META", meta)


if __name__ == "__main__":
    main()

import csv
import json
from pathlib import Path

import torch
import torch.nn.functional as F


def linear(x, weight, bias):
    return x @ weight.t() + bias


def run_trunk(pose, state_dict, part_id):
    x = linear(pose, state_dict[f"trunks.{part_id}.0.weight"], state_dict[f"trunks.{part_id}.0.bias"])
    x = F.relu(x)
    x = linear(x, state_dict[f"trunks.{part_id}.2.weight"], state_dict[f"trunks.{part_id}.2.bias"])
    return x


def quant_int8_per_tensor(x):
    scale = x.abs().max().clamp_min(1e-8) / 127.0
    return torch.clamp(torch.round(x / scale), -127, 127).to(torch.int16)


def quant_int8_per_anchor(x):
    flat = x.reshape(x.shape[0], -1)
    scale = flat.abs().amax(dim=1).clamp_min(1e-8) / 127.0
    shape = [x.shape[0]] + [1] * (x.ndim - 1)
    return torch.clamp(torch.round(x / scale.reshape(shape)), -127, 127).to(torch.int16)


def evaluate(checkpoint_path, poses_path, out_dir, max_frames=1000):
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    ckpt = torch.load(checkpoint_path, map_location="cpu")
    sd = ckpt["state_dict"]
    anchor_part_id = ckpt["anchor_part_id"].long()
    w1 = sd["adapter_w1"].float()
    w2 = sd["adapter_w2"].float()
    b1 = sd["adapter_b1"].float()

    poses_raw = json.load(open(poses_path, "r", encoding="utf-8"))
    poses_full = torch.tensor([x["pose"] for x in poses_raw[:max_frames]], dtype=torch.float32)
    poses = poses_full[:, 3 : 22 * 3]
    part_features = torch.stack([run_trunk(poses, sd, pid) for pid in range(6)], dim=1)
    selected = part_features[:, anchor_part_id, :]
    hidden = F.relu(torch.einsum("ahf,baf->bah", w1, selected) + b1[None])

    # Medium hardware calculation model.
    w1_mac = int(w1.numel())
    w2_mac = int(w2.numel())
    adapter_mac = w1_mac + w2_mac
    total_mlp_mac = 1_759_872

    rows = []
    for qmode, qfn in [("per_tensor", quant_int8_per_tensor), ("per_anchor", quant_int8_per_anchor)]:
        qw1 = qfn(w1)
        qw2 = qfn(w2)
        w1_zero = float((qw1 == 0).float().mean().item())
        w2_zero = float((qw2 == 0).float().mean().item())
        weight_only_saved_mac = int((qw1 == 0).sum().item() + (qw2 == 0).sum().item())

        hidden_zero = (hidden == 0)
        hidden_zero_rate = float(hidden_zero.float().mean().item())
        # W2 can skip if hidden is zero, or if the corresponding W2 element is quantized zero.
        qw2_zero = (qw2 == 0)[None, :, :, :]
        hidden_zero_for_w2 = hidden_zero[:, :, None, :]
        w2_skip = hidden_zero_for_w2 | qw2_zero
        w2_combined_skip_rate = float(w2_skip.float().mean().item())
        w2_combined_saved_mac = int(round(w2_combined_skip_rate * w2_mac))

        rows.append(
            {
                "quant_mode": qmode,
                "frame_count": int(poses.shape[0]),
                "w1_mac": w1_mac,
                "w2_mac": w2_mac,
                "adapter_mac": adapter_mac,
                "w1_int8_zero_rate": w1_zero,
                "w2_int8_zero_rate": w2_zero,
                "weight_only_saved_mac": weight_only_saved_mac,
                "weight_only_adapter_saved_rate": weight_only_saved_mac / adapter_mac,
                "weight_only_total_mlp_saved_rate": weight_only_saved_mac / total_mlp_mac,
                "hidden_zero_rate": hidden_zero_rate,
                "w2_combined_skip_rate": w2_combined_skip_rate,
                "w2_combined_saved_mac": w2_combined_saved_mac,
                "w2_combined_adapter_saved_rate": w2_combined_saved_mac / adapter_mac,
                "w2_combined_total_mlp_saved_rate": w2_combined_saved_mac / total_mlp_mac,
            }
        )

    csv_path = out_dir / "element_skip_summary.csv"
    with open(csv_path, "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)
    with open(out_dir / "element_skip_summary.json", "w", encoding="utf-8") as f:
        json.dump(rows, f, indent=2)
    for row in rows:
        print(row)


if __name__ == "__main__":
    evaluate(
        "/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/results_generalization_v2/checkpoints/smallmlp_medium.pth",
        "/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/source_model_files/poses.json",
        "/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806/results_generalization_v2/element_skip_analysis",
    )

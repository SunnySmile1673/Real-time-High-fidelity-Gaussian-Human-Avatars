from __future__ import annotations

import argparse
import csv
import importlib.util
import json
import math
import sys
from pathlib import Path
from typing import Dict, Iterable, List, Tuple

import torch
import torch.nn.functional as F


THRESHOLDS = [0.0, 1e-6, 1e-4, 1e-3, 1e-2]
METHODS = ["smallmlp_safe", "smallmlp_medium", "smallmlp_aggressive"]


def ensure_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    return path


def write_csv(path: Path, rows: List[Dict]) -> None:
    ensure_dir(path.parent)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    fields: List[str] = []
    for row in rows:
        for key in row:
            if key not in fields:
                fields.append(key)
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)


def load_module(script_path: Path):
    spec = importlib.util.spec_from_file_location("small_mlp_experiment_module", script_path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot import {script_path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def classify_param(name: str) -> str:
    if name.startswith("trunks."):
        return "trunk"
    if name.startswith("part_heads."):
        return "part_head"
    if name.startswith("adapter_"):
        return "adapter"
    return "other"


def symmetric_int_quant_zero_rate(x: torch.Tensor, bits: int = 8) -> Tuple[float, float]:
    x = x.detach().float().cpu()
    qmax = float(2 ** (bits - 1) - 1)
    max_abs = float(x.abs().max().item())
    if max_abs <= 0.0:
        return 1.0, 0.0
    scale = max_abs / qmax
    q = torch.round(x / scale).clamp(-qmax - 1, qmax)
    return float((q == 0).float().mean().item()), float(scale)


def per_anchor_int8_zero_rate(name: str, x: torch.Tensor) -> Tuple[float, float]:
    x = x.detach().float().cpu()
    if not name.startswith("adapter_") or x.ndim < 2:
        return symmetric_int_quant_zero_rate(x, 8)
    qmax = 127.0
    zeros = 0
    total = x.numel()
    scales = []
    flat = x.reshape(x.shape[0], -1)
    for block in flat:
        max_abs = float(block.abs().max().item())
        if max_abs <= 0.0:
            zeros += block.numel()
            scales.append(0.0)
            continue
        scale = max_abs / qmax
        q = torch.round(block / scale).clamp(-128, 127)
        zeros += int((q == 0).sum().item())
        scales.append(scale)
    return float(zeros / total), float(sum(scales) / max(len(scales), 1))


def param_sparsity_rows(method: str, state: Dict[str, torch.Tensor]) -> List[Dict]:
    rows: List[Dict] = []
    for name, tensor in state.items():
        if not torch.is_tensor(tensor):
            continue
        x = tensor.detach().float().cpu()
        row = {
            "method": method,
            "param": name,
            "group": classify_param(name),
            "shape": "x".join(str(v) for v in x.shape),
            "numel": int(x.numel()),
            "mean_abs": float(x.abs().mean().item()),
            "max_abs": float(x.abs().max().item()),
        }
        for thr in THRESHOLDS:
            key = "exact_zero_rate" if thr == 0.0 else f"near_zero_rate_le_{thr:g}"
            row[key] = float((x.abs() <= thr).float().mean().item())
        z_tensor, scale_tensor = symmetric_int_quant_zero_rate(x, 8)
        z_anchor, scale_anchor = per_anchor_int8_zero_rate(name, x)
        row["int8_zero_rate_per_tensor"] = z_tensor
        row["int8_scale_per_tensor"] = scale_tensor
        row["int8_zero_rate_per_anchor"] = z_anchor
        row["int8_scale_per_anchor_mean"] = scale_anchor
        rows.append(row)
    return rows


def weighted_group_summary(rows: List[Dict]) -> List[Dict]:
    out: List[Dict] = []
    groups = sorted({(r["method"], r["group"]) for r in rows})
    metrics = [
        "exact_zero_rate",
        "near_zero_rate_le_1e-06",
        "near_zero_rate_le_0.0001",
        "near_zero_rate_le_0.001",
        "near_zero_rate_le_0.01",
        "int8_zero_rate_per_tensor",
        "int8_zero_rate_per_anchor",
    ]
    for method, group in groups:
        part = [r for r in rows if r["method"] == method and r["group"] == group]
        total = sum(int(r["numel"]) for r in part)
        item = {"method": method, "group": group, "numel": total}
        for metric in metrics:
            item[metric] = sum(float(r[metric]) * int(r["numel"]) for r in part) / max(total, 1)
        out.append(item)
    return out


def adapter_row_sparsity(method: str, state: Dict[str, torch.Tensor]) -> List[Dict]:
    rows: List[Dict] = []
    for name in ["adapter_w1", "adapter_w2"]:
        if name not in state:
            continue
        x = state[name].detach().float().cpu()
        if name == "adapter_w1":
            row_vectors = x.reshape(x.shape[0] * x.shape[1], x.shape[2])
            row_kind = "adapter_hidden_row"
        else:
            row_vectors = x.reshape(x.shape[0] * x.shape[1], x.shape[2])
            row_kind = "adapter_output_row"
        for thr in [1e-4, 1e-3, 1e-2]:
            frac = (row_vectors.abs() <= thr).float().mean(dim=1)
            rows.append({
                "method": method,
                "param": name,
                "row_kind": row_kind,
                "threshold": thr,
                "num_rows": int(row_vectors.shape[0]),
                "mean_element_near_zero_rate": float(frac.mean().item()),
                "rows_all_near_zero_rate": float((frac >= 1.0).float().mean().item()),
                "rows_ge_50pct_near_zero_rate": float((frac >= 0.5).float().mean().item()),
                "rows_ge_75pct_near_zero_rate": float((frac >= 0.75).float().mean().item()),
                "rows_ge_90pct_near_zero_rate": float((frac >= 0.9).float().mean().item()),
            })
    return rows


def make_student(module, checkpoint: Dict):
    cfg_dict = checkpoint["config"]
    cfg = module.SmallMlpConfig(**cfg_dict)
    anchor_part_id = checkpoint["anchor_part_id"].long()
    student = module.PartTrunkAnchorAdapter(cfg, num_parts=6, num_anchors=300)
    student.load_state_dict(checkpoint["state_dict"])
    student.eval()
    return cfg.name, student, anchor_part_id


@torch.no_grad()
def activation_sparsity_rows(module, checkpoint_path: Path, data_dir: Path, frame_ids: List[int], batch_size: int) -> List[Dict]:
    checkpoint = torch.load(checkpoint_path, map_location="cpu")
    method, student, anchor_part_id = make_student(module, checkpoint)
    poses_all = module.load_subject_pose63(data_dir).float()
    poses = poses_all[frame_ids]
    rows: List[Dict] = []
    counters: Dict[str, Dict[str, float]] = {}

    def add_counter(name: str, x: torch.Tensor) -> None:
        x = x.detach().float().cpu()
        c = counters.setdefault(name, {"numel": 0, "zeros": 0, "le_1e-3": 0, "le_1e-2": 0, "sum_abs": 0.0})
        c["numel"] += int(x.numel())
        c["zeros"] += int((x == 0).sum().item())
        c["le_1e-3"] += int((x.abs() <= 1e-3).sum().item())
        c["le_1e-2"] += int((x.abs() <= 1e-2).sum().item())
        c["sum_abs"] += float(x.abs().sum().item())

    for start in range(0, poses.shape[0], batch_size):
        pose = poses[start:start + batch_size]
        part_features = torch.stack([trunk(pose) for trunk in student.trunks], dim=1)
        add_counter("trunk_output_feature", part_features)
        selected = part_features[:, anchor_part_id, :]
        hidden_pre = torch.einsum("ahf,baf->bah", student.adapter_w1, selected) + student.adapter_b1[None]
        hidden = F.relu(hidden_pre)
        add_counter("adapter_hidden_pre_relu", hidden_pre)
        add_counter("adapter_hidden_post_relu", hidden)
        delta = torch.einsum("aoh,bah->bao", student.adapter_w2, hidden) + student.adapter_b2[None]
        part_coeff = torch.stack([head(part_features[:, pid, :]) for pid, head in enumerate(student.part_heads)], dim=1)
        coeff = part_coeff[:, anchor_part_id, :] + delta
        add_counter("adapter_delta", delta)
        add_counter("output_coeff", coeff)

    for name, c in counters.items():
        total = max(int(c["numel"]), 1)
        rows.append({
            "method": method,
            "activation": name,
            "numel": int(c["numel"]),
            "exact_zero_rate": c["zeros"] / total,
            "near_zero_rate_le_1e-3": c["le_1e-3"] / total,
            "near_zero_rate_le_1e-2": c["le_1e-2"] / total,
            "mean_abs": c["sum_abs"] / total,
            "frame_count": len(frame_ids),
        })
    return rows


def load_frame_ids(split_manifest_path: Path) -> List[int]:
    manifest = json.loads(split_manifest_path.read_text(encoding="utf-8"))
    actual = manifest.get("train_distill_actual", {})
    frames = actual.get("frame_ids")
    if frames:
        return [int(v) for v in frames]
    train = manifest.get("train_distill", {"start": 0, "end": 1999})
    return list(range(int(train["start"]), int(train["end"]) + 1, 2))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--experiment_dir", required=True)
    parser.add_argument("--data_dir", default="/root/autodl-tmp/dataset/subject02/subject02")
    parser.add_argument("--batch_size", type=int, default=32)
    args = parser.parse_args()

    experiment_dir = Path(args.experiment_dir)
    results_dir = ensure_dir(experiment_dir / "results_generalization_v2")
    script_path = experiment_dir / "代码" / "small_mlp_generalization_v2_first2000_stride2.py"
    module = load_module(script_path)
    checkpoint_dir = results_dir / "checkpoints"
    out_dir = ensure_dir(results_dir / "sparsity")

    param_rows: List[Dict] = []
    adapter_rows: List[Dict] = []
    activation_rows: List[Dict] = []
    frame_ids = load_frame_ids(results_dir / "split_manifest.json")

    for method in METHODS:
        checkpoint_path = checkpoint_dir / f"{method}.pth"
        checkpoint = torch.load(checkpoint_path, map_location="cpu")
        state = checkpoint["state_dict"]
        param_rows.extend(param_sparsity_rows(method, state))
        adapter_rows.extend(adapter_row_sparsity(method, state))
        activation_rows.extend(activation_sparsity_rows(module, checkpoint_path, Path(args.data_dir), frame_ids, args.batch_size))

    group_rows = weighted_group_summary(param_rows)
    write_csv(out_dir / "parameter_sparsity_by_tensor.csv", param_rows)
    write_csv(out_dir / "parameter_sparsity_by_group.csv", group_rows)
    write_csv(out_dir / "adapter_row_sparsity.csv", adapter_rows)
    write_csv(out_dir / "activation_sparsity.csv", activation_rows)

    summary = {
        "experiment_dir": str(experiment_dir),
        "frame_count_for_activation_stats": len(frame_ids),
        "thresholds": THRESHOLDS,
        "parameter_group_summary": group_rows,
        "adapter_row_sparsity": adapter_rows,
        "activation_sparsity": activation_rows,
    }
    (out_dir / "sparsity_summary.json").write_text(json.dumps(summary, ensure_ascii=False, indent=2), encoding="utf-8")

    medium_groups = [r for r in group_rows if r["method"] == "smallmlp_medium"]
    medium_acts = [r for r in activation_rows if r["method"] == "smallmlp_medium"]
    lines = [
        "# 大小 MLP 稀疏性检验报告",
        "",
        "## 实验对象",
        f"- experiment_dir: `{experiment_dir}`",
        "- model: `white_jacket_man_full/chkpnt120000.pth`",
        "- small MLP setting: `first2000_stride2`, 500 epochs, safe/medium/aggressive",
        f"- activation frames: `{len(frame_ids)}` distillation frames",
        "",
        "## Medium 档权重稀疏性摘要",
        "| group | numel | exact zero | <=1e-3 | <=1e-2 | INT8 zero per tensor | INT8 zero per anchor |",
        "|---|---:|---:|---:|---:|---:|---:|",
    ]
    for row in medium_groups:
        lines.append(
            f"| {row['group']} | {row['numel']} | {row['exact_zero_rate']:.4%} | "
            f"{row['near_zero_rate_le_0.001']:.4%} | {row['near_zero_rate_le_0.01']:.4%} | "
            f"{row['int8_zero_rate_per_tensor']:.4%} | {row['int8_zero_rate_per_anchor']:.4%} |"
        )
    lines.extend([
        "",
        "## Medium 档激活稀疏性摘要",
        "| activation | exact zero | <=1e-3 | <=1e-2 | mean abs |",
        "|---|---:|---:|---:|---:|",
    ])
    for row in medium_acts:
        lines.append(
            f"| {row['activation']} | {row['exact_zero_rate']:.4%} | "
            f"{row['near_zero_rate_le_1e-3']:.4%} | {row['near_zero_rate_le_1e-2']:.4%} | "
            f"{row['mean_abs']:.6g} |"
        )
    lines.extend([
        "",
        "## 判断",
        "ZeroBlade 风格稀疏跳过是否值得做，主要看 adapter 权重 INT8 后零值率、adapter 行级近零比例、以及 adapter hidden ReLU 后零率。",
        "如果只有 ReLU 激活具有明显稀疏，而权重/行级稀疏很弱，更适合先做 Booth/定点 MAC 原型，再把激活零跳过作为轻量增强；不宜把复杂 HiSparse row-skipping 作为主设计。",
        "",
        "完整 CSV/JSON 位于 `results_generalization_v2/sparsity/`。",
    ])
    (out_dir / "实验报告-大小MLP稀疏性检验.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()

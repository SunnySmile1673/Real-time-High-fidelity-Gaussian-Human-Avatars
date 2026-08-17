"""Run the full Stage 5 basis codebook experiment.

This script is the big green button for the experiment.  It only creates new
files inside the experiment folder.  It does not edit train.py, test.py, or any
old checkpoint.

Picture the experiment like this:

1. We open the 120k-step model checkpoint.
2. We measure the six Stage 5 "basis" tensors.
3. We try small codebooks, like small dictionaries of reusable numbers.
4. We make new compressed checkpoints by replacing only selected basis tensors.
5. We ask the original test.py to render images from those new checkpoints.
6. We compare rendered images with ground truth images and write a report.
"""

from __future__ import annotations

import argparse
import json
import shutil
import sys
from pathlib import Path
from typing import Dict, List, Sequence

import torch

from codebook_experiment_tools import (
    BASIS_NAMES,
    basis_size_table,
    bytes_to_mb,
    ensure_dir,
    image_metric_rows,
    load_checkpoint,
    make_model_dir,
    markdown_from_json_report,
    quantize_checkpoint_variant,
    quantize_tensor,
    run_command,
    save_json,
    summarize_metric_rows,
    write_csv,
    write_markdown_table,
)


def copy_source_files(source_model_dir: Path, experiment_dir: Path) -> None:
    """Keep a copy of the exact source config files used by the experiment."""
    source_copy_dir = ensure_dir(experiment_dir / "source_model_files")
    for name in ["config.yaml", "cameras.json", "poses.json"]:
        src = source_model_dir / name
        if src.exists():
            shutil.copy2(src, source_copy_dir / name)


def make_short_test_config(source_config: Path, out_config: Path, num_frames: int) -> None:
    """Create a new config that renders fewer frames for a practical lab run.

    We do not touch the original config.  This new file only lives in the
    experiment folder.  Fewer frames make the experiment finish in a human-sized
    amount of time while still giving a fair first signal.
    """
    text = source_config.read_text(encoding="utf-8")
    lines = text.splitlines()
    out_lines = []
    in_test_block = False
    replaced_num_frame = False
    for line in lines:
        stripped = line.strip()
        if stripped == "test:":
            in_test_block = True
            out_lines.append(line)
            continue
        if in_test_block and line and not line.startswith(" ") and not line.startswith("\t"):
            in_test_block = False
        if in_test_block and stripped.startswith("num_frame:"):
            out_lines.append(f"  num_frame: {num_frames}")
            replaced_num_frame = True
        else:
            out_lines.append(line)
    if not replaced_num_frame:
        out_lines.append("")
        out_lines.append("test:")
        out_lines.append(f"  num_frame: {num_frames}")
    out_config.write_text("\n".join(out_lines) + "\n", encoding="utf-8")


def phase_a(checkpoint: Dict, results_dir: Path) -> List[Dict]:
    """Measure the original dense basis tensors."""
    rows = basis_size_table(checkpoint)
    save_json(results_dir / "basis_size_baseline.json", {"rows": rows})
    table_rows = [
        {
            "name": r["name"],
            "shape": r["shape"],
            "dtype": r["dtype"],
            "numel": r["numel"],
            "mb": f"{r['mb']:.3f}",
        }
        for r in rows
    ]
    write_markdown_table(
        results_dir / "basis_size_baseline.md",
        table_rows,
        ["name", "shape", "dtype", "numel", "mb"],
        "Phase A: Dense Stage 5 Basis Size",
    )
    return rows


def phase_b(
    checkpoint: Dict,
    source_model_dir: Path,
    experiment_dir: Path,
    k_values: Sequence[int],
    render_k: int,
    iterations: int,
    train_sample: int,
    chunk_size: int,
) -> Dict:
    """Fit codebooks and create new compressed checkpoint folders."""
    results_dir = ensure_dir(experiment_dir / "results")
    model_dirs = ensure_dir(experiment_dir / "model_dirs")

    rows = []
    # First, measure every basis independently for all requested K values.
    for name in BASIS_NAMES:
        for k in k_values:
            result = quantize_tensor(
                name,
                checkpoint[name],
                k=k,
                iterations=iterations,
                train_sample=train_sample,
                chunk_size=chunk_size,
                keep_reconstruction=False,
            )
            rows.append(result.to_dict())

    variants = [
        ("baseline", []),
        ("sh_only", ["sh0_bs", "shN_bs"]),
        ("sh_opacity", ["sh0_bs", "shN_bs", "opacity_bs"]),
        ("sh_opacity_scaling", ["sh0_bs", "shN_bs", "opacity_bs", "scaling_bs"]),
    ]

    variant_rows = []
    variant_model_dirs = {}
    for variant_name, basis_names in variants:
        out_model_dir = model_dirs / variant_name
        if not basis_names:
            make_model_dir(source_model_dir, out_model_dir, "chkpnt120000.pth", checkpoint)
            variant_rows.append(
                {
                    "variant": variant_name,
                    "k": 0,
                    "basis_names": [],
                    "dense_bytes": 0,
                    "total_bytes": 0,
                    "compression_ratio": 1.0,
                    "model_dir": str(out_model_dir),
                }
            )
        else:
            new_checkpoint, detail_rows = quantize_checkpoint_variant(
                checkpoint,
                tensor_names=basis_names,
                k=render_k,
                seed=2026,
                iterations=iterations,
                train_sample=train_sample,
                chunk_size=chunk_size,
                device=None,
            )
            make_model_dir(source_model_dir, out_model_dir, "chkpnt120000.pth", new_checkpoint)
            dense_bytes = sum(int(r["dense_bytes"]) for r in detail_rows)
            total_bytes = sum(int(r["total_bytes"]) for r in detail_rows)
            variant_rows.append(
                {
                    "variant": variant_name,
                    "k": render_k,
                    "basis_names": basis_names,
                    "dense_bytes": dense_bytes,
                    "dense_mb": bytes_to_mb(dense_bytes),
                    "total_bytes": total_bytes,
                    "total_mb": bytes_to_mb(total_bytes),
                    "compression_ratio": float(dense_bytes) / float(max(1, total_bytes)),
                    "model_dir": str(out_model_dir),
                    "detail_rows": detail_rows,
                }
            )
        variant_model_dirs[variant_name] = str(out_model_dir)

    save_json(
        results_dir / "codebook_stats.json",
        {
            "k_values": list(k_values),
            "render_k": render_k,
            "rows": rows,
            "variant_rows": variant_rows,
            "variant_model_dirs": variant_model_dirs,
        },
    )
    write_csv(results_dir / "codebook_stats.csv", rows)
    return {"rows": rows, "variant_rows": variant_rows, "variant_model_dirs": variant_model_dirs}


def phase_c(
    repo_dir: Path,
    data_dir: Path,
    experiment_dir: Path,
    config_path: Path,
    variant_model_dirs: Dict[str, str],
) -> List[Dict]:
    """Render each model folder with the original test.py and compute metrics."""
    render_root = ensure_dir(experiment_dir / "renders")
    logs_dir = ensure_dir(experiment_dir / "logs")
    results_dir = ensure_dir(experiment_dir / "results")

    rows = []
    for method, model_dir in variant_model_dirs.items():
        out_dir = render_root / method
        test_launcher = experiment_dir / "run_test_with_pytorch3d_stub.py"
        test_entry = str(test_launcher) if test_launcher.exists() else "test.py"
        cmd = [
            sys.executable,
            test_entry,
            "--config",
            str(config_path),
            "--model_dir",
            str(model_dir),
            "--out_dir",
            str(out_dir),
            "--data_dir",
            str(data_dir),
            "--test",
        ]
        return_code = run_command(cmd, cwd=repo_dir, log_path=logs_dir / f"render_{method}.log")
        item = {"method": method, "return_code": return_code, "render_dir": str(out_dir)}
        if return_code == 0:
            per_image = image_metric_rows(out_dir)
            write_csv(results_dir / f"per_image_metrics_{method}.csv", per_image)
            item.update(summarize_metric_rows(per_image))
        rows.append(item)

    save_json(results_dir / "render_metrics_codebook.json", {"rows": rows})
    write_csv(results_dir / "render_metrics_codebook.csv", rows)
    return rows


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo_dir", default="/root/autodl-tmp/mmlphuman")
    parser.add_argument("--source_model_dir", default="/root/autodl-tmp/models/avrex_lbn1_full")
    parser.add_argument("--checkpoint", default="/root/autodl-tmp/models/avrex_lbn1_full/chkpnt120000.pth")
    parser.add_argument("--data_dir", default="/root/autodl-tmp/avatarrex_lbn1")
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/codebook_experiment")
    parser.add_argument("--k_values", default="16,32,64,128,256")
    parser.add_argument("--render_k", type=int, default=128)
    parser.add_argument("--num_render_frames", type=int, default=80)
    parser.add_argument("--kmeans_iterations", type=int, default=24)
    parser.add_argument("--train_sample", type=int, default=80000)
    parser.add_argument("--chunk_size", type=int, default=65536)
    parser.add_argument("--skip_render", action="store_true")
    parser.add_argument("--only_render", action="store_true")
    args = parser.parse_args()

    repo_dir = Path(args.repo_dir)
    source_model_dir = Path(args.source_model_dir)
    checkpoint_path = Path(args.checkpoint)
    data_dir = Path(args.data_dir)
    experiment_dir = ensure_dir(Path(args.experiment_dir))
    results_dir = ensure_dir(experiment_dir / "results")
    ensure_dir(experiment_dir / "logs")

    k_values = [int(x.strip()) for x in args.k_values.split(",") if x.strip()]

    print(f"Experiment folder: {experiment_dir}")

    copy_source_files(source_model_dir, experiment_dir)
    short_config = experiment_dir / "config_codebook_eval.yaml"
    make_short_test_config(source_model_dir / "config.yaml", short_config, args.num_render_frames)

    if args.only_render:
        print("Only-render mode: reusing existing codebook_stats.json and model_dirs")
        stats_path = results_dir / "codebook_stats.json"
        stats = json.loads(stats_path.read_text(encoding="utf-8"))
        phase_c(
            repo_dir=repo_dir,
            data_dir=data_dir,
            experiment_dir=experiment_dir,
            config_path=short_config,
            variant_model_dirs=stats["variant_model_dirs"],
        )
        report_path = experiment_dir / "Stage5_Basis_Codebook_Experiment_Report.md"
        markdown_from_json_report(experiment_dir, report_path)
        print(f"Report written to: {report_path}")
        return

    print(f"Using checkpoint: {checkpoint_path}")
    checkpoint = load_checkpoint(checkpoint_path)

    print("Phase A: measuring dense basis tensors")
    phase_a(checkpoint, results_dir)

    print("Phase B: fitting codebooks and writing new checkpoint folders")
    stats = phase_b(
        checkpoint=checkpoint,
        source_model_dir=source_model_dir,
        experiment_dir=experiment_dir,
        k_values=k_values,
        render_k=args.render_k,
        iterations=args.kmeans_iterations,
        train_sample=args.train_sample,
        chunk_size=args.chunk_size,
    )

    if args.skip_render:
        print("Phase C skipped by request")
    else:
        print("Phase C: rendering compressed checkpoints and measuring PSNR/SSIM")
        phase_c(
            repo_dir=repo_dir,
            data_dir=data_dir,
            experiment_dir=experiment_dir,
            config_path=short_config,
            variant_model_dirs=stats["variant_model_dirs"],
        )

    report_path = experiment_dir / "Stage5_Basis_Codebook_Experiment_Report.md"
    markdown_from_json_report(experiment_dir, report_path)
    print(f"Report written to: {report_path}")


if __name__ == "__main__":
    main()

"""Run fixed mixed-precision quantization experiments for three hardware schemes."""

from __future__ import annotations

import argparse
import json
import shutil
import sys
from pathlib import Path
from typing import Dict, List

import torch

from mixed_precision_quant_tools import (
    SCHEMES,
    aggregate_storage,
    copy_source_files,
    ensure_dir,
    image_metric_rows,
    load_checkpoint,
    make_model_dir,
    make_short_test_config,
    quantize_checkpoint,
    run_command,
    save_json,
    summarize_metric_rows,
    write_csv,
)


def copy_experiment_code(experiment_dir: Path) -> None:
    code_dir = ensure_dir(experiment_dir / "代码")
    here = Path(__file__).resolve().parent
    for name in ["mixed_precision_quant_tools.py", "run_mixed_precision_quant_experiment.py", "make_mixed_precision_comparison_figure.py", "run_test_with_pytorch3d_stub.py"]:
        src = here / name
        if src.exists():
            shutil.copy2(src, code_dir / name)


def build_model_dirs(checkpoint: Dict, source_model_dir: Path, experiment_dir: Path) -> Dict:
    model_dirs = ensure_dir(experiment_dir / "model_dirs")
    results_dir = ensure_dir(experiment_dir / "results")
    all_rows: List[Dict] = []
    summary_rows: List[Dict] = []
    variant_model_dirs: Dict[str, str] = {}

    make_model_dir(source_model_dir, model_dirs / "baseline", "chkpnt120000.pth", checkpoint)
    variant_model_dirs["baseline"] = str(model_dirs / "baseline")
    summary_rows.append({"scheme": "baseline", "dense_mib": 0.0, "stored_mib": 0.0, "compression_ratio": 1.0, "space_saved_percent": 0.0})

    for scheme_name in ["conservative", "medium", "aggressive"]:
        print(f"Quantizing scheme: {scheme_name}")
        quantized_checkpoint, rows = quantize_checkpoint(checkpoint, scheme_name)
        out_model_dir = model_dirs / scheme_name
        make_model_dir(source_model_dir, out_model_dir, "chkpnt120000.pth", quantized_checkpoint)
        variant_model_dirs[scheme_name] = str(out_model_dir)
        for row in rows:
            row["scheme"] = scheme_name
        all_rows.extend(rows)
        storage = aggregate_storage(rows)
        summary_rows.append({"scheme": scheme_name, **storage})
        del quantized_checkpoint
        if torch.cuda.is_available():
            torch.cuda.empty_cache()

    write_csv(results_dir / "quantization_tensor_stats.csv", all_rows)
    write_csv(results_dir / "quantization_storage_summary.csv", summary_rows)
    save_json(
        results_dir / "quantization_stats.json",
        {
            "schemes": SCHEMES,
            "tensor_rows": all_rows,
            "summary_rows": summary_rows,
            "variant_model_dirs": variant_model_dirs,
        },
    )
    return variant_model_dirs


def render_and_measure(repo_dir: Path, data_dir: Path, experiment_dir: Path, config_path: Path, variant_model_dirs: Dict[str, str]) -> List[Dict]:
    render_root = ensure_dir(experiment_dir / "renders")
    logs_dir = ensure_dir(experiment_dir / "logs")
    results_dir = ensure_dir(experiment_dir / "results")
    rows = []
    for method, model_dir in variant_model_dirs.items():
        print(f"Rendering: {method}")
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
    save_json(results_dir / "render_metrics_mixed_precision.json", {"rows": rows})
    write_csv(results_dir / "render_metrics_mixed_precision.csv", rows)
    return rows


def write_report(experiment_dir: Path) -> None:
    results_dir = experiment_dir / "results"
    render_rows = json.loads((results_dir / "render_metrics_mixed_precision.json").read_text(encoding="utf-8"))["rows"]
    storage_rows = list(__import__("csv").DictReader((results_dir / "quantization_storage_summary.csv").open("r", encoding="utf-8")))
    report = experiment_dir / "实验报告-混合精度量化-120k.md"
    lines = [
        "# 混合精度量化实验报告（120k checkpoint）",
        "",
        f"- 实验目录：`{experiment_dir}`",
        "- 使用 checkpoint：`/root/autodl-tmp/models/avrex_lbn1_full/chkpnt120000.pth`",
        "- 实验方式：后训练固定精度量化，保存新 checkpoint，再调用原始 `test.py` 渲染评估。",
        "- 约束：不修改原始源码路径；所有实验代码均为新增文件。",
        "",
        "## 固定精度方案",
        "",
        "| 数据 / 模块 | 保守档 | 适中档 | 激进档 |",
        "|---|---:|---:|---:|",
    ]
    keys = list(SCHEMES["conservative"].keys())
    for key in keys:
        lines.append(f"| `{key}` | {SCHEMES['conservative'][key]} | {SCHEMES['medium'][key]} | {SCHEMES['aggressive'][key]} |")
    lines.extend(["", "## 存储统计", "", "| 方案 | 量化覆盖 dense MiB | 固定精度估算 MiB | 压缩比 | 节省比例 |", "|---|---:|---:|---:|---:|"])
    for row in storage_rows:
        lines.append(
            f"| {row['scheme']} | {float(row['dense_mib']):.3f} | {float(row['stored_mib']):.3f} | "
            f"{float(row['compression_ratio']):.3f}x | {float(row['space_saved_percent']):.2f}% |"
        )
    lines.extend(["", "## 渲染指标", "", "| 方法 | return_code | 图像数 | PSNR | SSIM | 渲染目录 |", "|---|---:|---:|---:|---:|---|"])
    baseline_psnr = None
    for row in render_rows:
        if row["method"] == "baseline" and row.get("return_code") == 0:
            baseline_psnr = float(row.get("psnr", "nan"))
        lines.append(
            f"| {row['method']} | {row.get('return_code')} | {row.get('num_images', '')} | "
            f"{float(row.get('psnr', 'nan')):.4f} | {float(row.get('ssim', 'nan')):.6f} | `{row.get('render_dir', '')}` |"
        )
    if baseline_psnr is not None:
        lines.extend(["", "## 相对 baseline 的 PSNR 变化", "", "| 方案 | PSNR drop |", "|---|---:|"])
        for row in render_rows:
            if row["method"] == "baseline" or row.get("return_code") != 0:
                continue
            lines.append(f"| {row['method']} | {float(row.get('psnr', 'nan')) - baseline_psnr:.4f} dB |")
    lines.extend(
        [
            "",
            "## 产物索引",
            "",
            "- 结果表：`results/`",
            "- 渲染图：`renders/`",
            "- 对比图：`figures/`",
            "- 服务器实验代码备份：`代码/`",
            "",
            "## 说明",
            "",
            "本实验评估的是 checkpoint 参数存储精度造成的后训练量化误差。PyTorch 渲染时仍使用反量化后的浮点张量执行，因此 MAC 累加器精度是硬件规格建议，不代表本次 PyTorch kernel 已执行定点 MAC。",
        ]
    )
    report.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo_dir", default="/root/autodl-tmp/mmlphuman")
    parser.add_argument("--source_model_dir", default="/root/autodl-tmp/models/avrex_lbn1_full")
    parser.add_argument("--checkpoint", default="/root/autodl-tmp/models/avrex_lbn1_full/chkpnt120000.pth")
    parser.add_argument("--data_dir", default="/root/autodl-tmp/avatarrex_lbn1")
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/mixed_precision_quant_experiment")
    parser.add_argument("--num_render_frames", type=int, default=80)
    parser.add_argument("--skip_quantize", action="store_true")
    parser.add_argument("--skip_render", action="store_true")
    args = parser.parse_args()

    repo_dir = Path(args.repo_dir)
    source_model_dir = Path(args.source_model_dir)
    experiment_dir = ensure_dir(Path(args.experiment_dir))
    results_dir = ensure_dir(experiment_dir / "results")
    ensure_dir(experiment_dir / "logs")
    ensure_dir(experiment_dir / "figures")
    copy_experiment_code(experiment_dir)
    copy_source_files(source_model_dir, experiment_dir)
    config_path = experiment_dir / "config_mixed_precision_eval.yaml"
    make_short_test_config(source_model_dir / "config.yaml", config_path, args.num_render_frames)

    if args.skip_quantize:
        stats = json.loads((results_dir / "quantization_stats.json").read_text(encoding="utf-8"))
        variant_model_dirs = stats["variant_model_dirs"]
    else:
        checkpoint = load_checkpoint(Path(args.checkpoint), repo_dir)
        variant_model_dirs = build_model_dirs(checkpoint, source_model_dir, experiment_dir)

    if not args.skip_render:
        render_and_measure(repo_dir, Path(args.data_dir), experiment_dir, config_path, variant_model_dirs)
        write_report(experiment_dir)
    print(f"Experiment complete: {experiment_dir}")


if __name__ == "__main__":
    main()

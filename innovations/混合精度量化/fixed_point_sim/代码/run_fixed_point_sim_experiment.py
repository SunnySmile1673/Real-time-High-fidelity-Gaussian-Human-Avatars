"""Run fixed-point runtime simulation for the three fixed precision schemes."""

from __future__ import annotations

import argparse
import csv
import json
import os
import shutil
import sys
from pathlib import Path
from typing import Dict, List


SRC_EXP = Path("/root/autodl-tmp/mmlphuman/mixed_precision_quant_experiment")


def ensure_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    return path


def write_csv(path: Path, rows: List[Dict]) -> None:
    ensure_dir(path.parent)
    keys = sorted({k for row in rows for k in row.keys()})
    with path.open("w", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=keys)
        writer.writeheader()
        for row in rows:
            writer.writerow(row)


def run_command(cmd, cwd: Path, log_path: Path, env: Dict[str, str] | None = None) -> int:
    ensure_dir(log_path.parent)
    import subprocess

    merged_env = os.environ.copy()
    if env:
        merged_env.update(env)
    with log_path.open("w", encoding="utf-8") as log:
        log.write("$ " + " ".join(cmd) + "\n\n")
        log.flush()
        proc = subprocess.run(cmd, cwd=str(cwd), stdout=log, stderr=subprocess.STDOUT, env=merged_env)
    return int(proc.returncode)


def import_metric_helpers():
    sys.path.insert(0, str(SRC_EXP))
    from mixed_precision_quant_tools import image_metric_rows, save_json, summarize_metric_rows

    return image_metric_rows, save_json, summarize_metric_rows


def render_and_measure(repo_dir: Path, data_dir: Path, experiment_dir: Path, config_path: Path) -> List[Dict]:
    image_metric_rows, save_json, summarize_metric_rows = import_metric_helpers()
    render_root = ensure_dir(experiment_dir / "renders")
    logs_dir = ensure_dir(experiment_dir / "logs")
    results_dir = ensure_dir(experiment_dir / "results")
    launcher = experiment_dir / "run_test_fixed_point_with_stubs.py"
    model_dirs = {
        "baseline": SRC_EXP / "model_dirs" / "baseline",
        "conservative": SRC_EXP / "model_dirs" / "conservative",
        "medium": SRC_EXP / "model_dirs" / "medium",
        "aggressive": SRC_EXP / "model_dirs" / "aggressive",
    }
    rows = []
    for method, model_dir in model_dirs.items():
        print(f"Rendering fixed-point sim: {method}")
        out_dir = render_root / method
        cmd = [
            sys.executable,
            str(launcher),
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
        rc = run_command(cmd, cwd=repo_dir, log_path=logs_dir / f"render_{method}.log", env={"FIXED_POINT_SCHEME": method})
        item = {"method": method, "return_code": rc, "render_dir": str(out_dir)}
        if rc == 0:
            per_image = image_metric_rows(out_dir)
            write_csv(results_dir / f"per_image_metrics_{method}.csv", per_image)
            item.update(summarize_metric_rows(per_image))
        rows.append(item)
    save_json(results_dir / "render_metrics_fixed_point.json", {"rows": rows})
    write_csv(results_dir / "render_metrics_fixed_point.csv", rows)
    return rows


def make_report(experiment_dir: Path) -> None:
    metrics = json.loads((experiment_dir / "results" / "render_metrics_fixed_point.json").read_text(encoding="utf-8"))["rows"]
    storage_src = SRC_EXP / "results" / "quantization_storage_summary.csv"
    storage_rows = list(csv.DictReader(storage_src.open("r", encoding="utf-8")))
    baseline = next(r for r in metrics if r["method"] == "baseline")
    baseline_psnr = float(baseline["psnr"])
    lines = [
        "# 混合精度量化 fixed-point 仿真实验报告（120k checkpoint）",
        "",
        f"- 实验目录：`{experiment_dir}`",
        "- 参数 checkpoint：复用上一轮固定精度量化生成的 baseline / conservative / medium / aggressive 模型目录。",
        "- 仿真边界：Pose MLP、feature 插值、basis 展开、LBS / Gaussian 参数生成、renderer 输入量化。",
        "- 外部 renderer：标准 gsplat rasterizer，接收 fixed-point 仿真后的 float 接口张量。",
        "",
        "## 存储统计",
        "",
        "| 方案 | 固定精度估算 MiB | 压缩比 |",
        "|---|---:|---:|",
    ]
    for row in storage_rows:
        if row["scheme"] == "baseline":
            continue
        lines.append(f"| {row['scheme']} | {float(row['stored_mib']):.3f} | {float(row['compression_ratio']):.3f}x |")
    lines.extend(["", "## 渲染指标", "", "| 方法 | return_code | 图像数 | PSNR | SSIM | PSNR drop |", "|---|---:|---:|---:|---:|---:|"])
    for row in metrics:
        drop = float(row.get("psnr", "nan")) - baseline_psnr if row.get("return_code") == 0 else float("nan")
        lines.append(
            f"| {row['method']} | {row.get('return_code')} | {row.get('num_images', '')} | "
            f"{float(row.get('psnr', 'nan')):.4f} | {float(row.get('ssim', 'nan')):.6f} | {drop:.4f} dB |"
        )
    lines.extend(
        [
            "",
            "## 与上一轮参数量化实验的区别",
            "",
            "上一轮实验只评估 checkpoint 参数存储的量化-反量化误差；本轮在推理时进一步对硬件模块内的 MLP、插值、basis 展开、LBS 和 renderer 输入进行定点量化、截断和饱和模拟。因此本轮结果更接近 proposed Gaussian-parameter generation accelerator 的数值行为，但仍不是 RTL 周期级仿真。",
        ]
    )
    (experiment_dir / "实验报告-fixed-point硬件仿真-120k.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def copy_code(experiment_dir: Path) -> None:
    code_dir = ensure_dir(experiment_dir / "代码")
    here = Path(__file__).resolve().parent
    for src in here.glob("*.py"):
        shutil.copy2(src, code_dir / src.name)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo_dir", default="/root/autodl-tmp/mmlphuman")
    parser.add_argument("--data_dir", default="/root/autodl-tmp/avatarrex_lbn1")
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/mixed_precision_fixed_point_experiment")
    parser.add_argument("--num_render_frames", type=int, default=80)
    args = parser.parse_args()

    experiment_dir = ensure_dir(Path(args.experiment_dir))
    ensure_dir(experiment_dir / "results")
    ensure_dir(experiment_dir / "logs")
    ensure_dir(experiment_dir / "figures")
    copy_code(experiment_dir)
    config_src = SRC_EXP / "config_mixed_precision_eval.yaml"
    config_dst = experiment_dir / "config_fixed_point_eval.yaml"
    shutil.copy2(config_src, config_dst)
    rows = render_and_measure(Path(args.repo_dir), Path(args.data_dir), experiment_dir, config_dst)
    make_report(experiment_dir)
    print(rows)
    print(f"Experiment complete: {experiment_dir}")


if __name__ == "__main__":
    main()

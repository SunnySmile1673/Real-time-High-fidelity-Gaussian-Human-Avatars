import argparse
import csv
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

import numpy as np

try:
    import imageio.v3 as imageio
except Exception:
    imageio = None
    from PIL import Image


METHODS = [
    ("baseline", "baseline", "baseline"),
    ("spatial_medium", "spatial", "medium"),
    ("spatial_aggressive", "spatial", "aggressive"),
    ("mean_medium", "mean", "medium"),
    ("mean_aggressive", "mean", "aggressive"),
    ("medoid_medium", "medoid", "medium"),
    ("medoid_aggressive", "medoid", "aggressive"),
]


def ensure_dir(p):
    p.mkdir(parents=True, exist_ok=True)
    return p


def run_command(cmd, cwd, log_path):
    ensure_dir(log_path.parent)
    print("RUN", " ".join(str(x) for x in cmd))
    with log_path.open("w", encoding="utf-8") as log:
        proc = subprocess.run(cmd, cwd=str(cwd), stdout=log, stderr=subprocess.STDOUT, text=True)
    print("RET", proc.returncode, log_path)
    return proc.returncode


def make_short_test_config(source_config, out_config, num_frames):
    text = source_config.read_text(encoding="utf-8")
    out_lines = []
    in_test_block = False
    replaced = False
    for line in text.splitlines():
        stripped = line.strip()
        if stripped == "test:":
            in_test_block = True
            out_lines.append(line)
            continue
        if in_test_block and line and not line.startswith(" ") and not line.startswith("\t"):
            in_test_block = False
        if in_test_block and stripped.startswith("num_frame:"):
            out_lines.append(f"  num_frame: {num_frames}")
            replaced = True
        else:
            out_lines.append(line)
    if not replaced:
        out_lines.extend(["", "test:", f"  num_frame: {num_frames}"])
    out_config.write_text("\n".join(out_lines) + "\n", encoding="utf-8")


def copy_source_files(source_model_dir, experiment_dir):
    target = ensure_dir(experiment_dir / "source_model_files")
    for name in ["config.yaml", "cameras.json", "poses.json", "chkpnt120000.pth"]:
        src = source_model_dir / name
        if src.exists():
            shutil.copy2(src, target / name)


def copy_code_files(repo_dir, experiment_dir):
    src_dir = repo_dir / "experiments" / "representative_selection"
    dst_dir = ensure_dir(experiment_dir / "code")
    for src in src_dir.glob("*.py"):
        shutil.copy2(src, dst_dir / src.name)


def read_csv(pathname):
    with open(pathname, "r", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def fmt_float(value, digits=4):
    try:
        x = float(value)
    except Exception:
        return str(value)
    if np.isnan(x):
        return "nan"
    return f"{x:.{digits}f}"


def write_markdown_report(experiment_dir, report_path):
    resources = {r["method"]: r for r in read_csv(experiment_dir / "results" / "selection_resources.csv")}
    metrics_path = experiment_dir / "results" / "selection_metrics.csv"
    metrics = {r["method"]: r for r in read_csv(metrics_path)} if metrics_path.exists() else {}
    notes_path = experiment_dir / "results" / "selection_metrics.json"
    notes = {}
    if notes_path.exists():
        notes = json.loads(notes_path.read_text(encoding="utf-8")).get("notes", {})

    columns = [
        "方法", "参数量", "FP32 MB", "FP16 MB", "INT8 MB",
        "FP32 MB/s@60", "FP16 MB/s@60", "INT8 MB/s@60", "参数减少",
        "PSNR", "SSIM", "LPIPS", "FID", "FPS", "Coeff MSE", "Coeff MAE",
    ]
    lines = [
        "# 代表 MLP 选取策略实验报告 - 120k checkpoint",
        "",
        "## 实验设置",
        "",
        "- checkpoint: `/root/autodl-tmp/models/avrex_lbn1_full/chkpnt120000.pth`",
        "- 数据集: `/root/autodl-tmp/avatarrex_lbn1`",
        "- 代码增量目录: `/root/autodl-tmp/mmlphuman/experiments/representative_selection`",
        "- 服务器结果目录: `/root/autodl-tmp/mmlphuman/representative_selection_experiment`",
        "- 原始训练/模型文件未修改。",
        "",
        "## 总结果表",
        "",
        "| " + " | ".join(columns) + " |",
        "| " + " | ".join(["---"] * len(columns)) + " |",
    ]
    for method, _, _ in METHODS:
        r = resources.get(method, {})
        m = metrics.get(method, {})
        lines.append(
            "| "
            + " | ".join(
                [
                    method,
                    r.get("param_count", ""),
                    fmt_float(r.get("fp32_mb", ""), 3),
                    fmt_float(r.get("fp16_mb", ""), 3),
                    fmt_float(r.get("int8_mb", ""), 3),
                    fmt_float(r.get("fp32_mb_s_60fps", ""), 3),
                    fmt_float(r.get("fp16_mb_s_60fps", ""), 3),
                    fmt_float(r.get("int8_mb_s_60fps", ""), 3),
                    fmt_float(r.get("param_reduction_percent", ""), 2) + "%",
                    fmt_float(m.get("psnr", ""), 4),
                    fmt_float(m.get("ssim", ""), 4),
                    fmt_float(m.get("lpips", ""), 4),
                    fmt_float(m.get("fid", ""), 4),
                    fmt_float(m.get("fps", ""), 4),
                    fmt_float(m.get("coeff_mse", ""), 6),
                    fmt_float(m.get("coeff_mae", ""), 6),
                ]
            )
            + " |"
        )

    lines.extend(
        [
            "",
            "## 观察",
            "",
            "- 资源统计按实际 MLP 层参数量计算，空间中心、权重平均、medoid 在同一共享强度下参数量相同。",
            "- Coeff MSE/MAE 使用同一 checkpoint 的 baseline MLP 输出作为参考，覆盖最多 64 个训练姿态。",
            "- PSNR/SSIM/FPS 来自渲染图与 GT 的实测统计。",
        ]
    )
    if notes:
        lines.extend(["", "## 指标备注", ""])
        for method, method_notes in notes.items():
            for note in method_notes:
                lines.append(f"- {method}: {note}")

    report_path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def imread(p):
    if imageio is not None:
        return imageio.imread(p)
    return np.asarray(Image.open(p))


def imwrite(p, arr):
    if imageio is not None:
        imageio.imwrite(p, arr)
    else:
        Image.fromarray(arr).save(p)


def make_comparison_figures(experiment_dir, max_figures=4):
    figures_dir = ensure_dir(experiment_dir / "figures")
    baseline_result = experiment_dir / "renders" / "render_baseline" / "result"
    names = sorted(p.name for p in baseline_result.glob("*.png"))
    if not names:
        return
    chosen = names[:max_figures]
    for name in chosen:
        rows = []
        for method, _, _ in METHODS:
            p = experiment_dir / "renders" / f"render_{method}" / "result" / name
            if p.exists():
                rows.append(imread(p))
        if rows:
            arr = np.concatenate(rows, axis=1)
            imwrite(figures_dir / f"comparison_{Path(name).stem}.png", arr)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo_dir", default="/root/autodl-tmp/mmlphuman")
    parser.add_argument("--source_model_dir", default="/root/autodl-tmp/models/avrex_lbn1_full")
    parser.add_argument("--data_dir", default="/root/autodl-tmp/avatarrex_lbn1")
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/representative_selection_experiment")
    parser.add_argument("--num_render_frames", type=int, default=80)
    parser.add_argument("--skip_render", action="store_true")
    parser.add_argument("--skip_metrics", action="store_true")
    args = parser.parse_args()

    repo_dir = Path(args.repo_dir)
    source_model_dir = Path(args.source_model_dir)
    data_dir = Path(args.data_dir)
    experiment_dir = ensure_dir(Path(args.experiment_dir))
    results_dir = ensure_dir(experiment_dir / "results")
    renders_dir = ensure_dir(experiment_dir / "renders")
    logs_dir = ensure_dir(experiment_dir / "logs")

    copy_source_files(source_model_dir, experiment_dir)
    copy_code_files(repo_dir, experiment_dir)
    config_path = experiment_dir / "config_selection_eval.yaml"
    make_short_test_config(source_model_dir / "config.yaml", config_path, args.num_render_frames)

    model_dir = source_model_dir
    if not args.skip_render:
        for method, selection, share_mode in METHODS:
            out_dir = renders_dir / f"render_{method}"
            cmd = [
                sys.executable,
                "experiments/representative_selection/test_selection.py",
                "--config",
                str(config_path),
                "--model_dir",
                str(model_dir),
                "--out_dir",
                str(out_dir),
                "--data_dir",
                str(data_dir),
                "--selection",
                selection,
                "--share_mode",
                share_mode,
                "--test",
            ]
            code = run_command(cmd, cwd=repo_dir, log_path=logs_dir / f"render_{method}.log")
            if code != 0:
                raise SystemExit(f"render failed for {method}: see {logs_dir / ('render_' + method + '.log')}")

    run_command(
        [
            sys.executable,
            "experiments/representative_selection/count_selection_resources.py",
            "--out_csv",
            str(results_dir / "selection_resources.csv"),
        ],
        cwd=repo_dir,
        log_path=logs_dir / "count_selection_resources.log",
    )

    if not args.skip_metrics:
        run_command(
            [
                sys.executable,
                "experiments/representative_selection/eval_selection_metrics.py",
                "--model_dir",
                str(model_dir),
                "--data_dir",
                str(data_dir),
                "--render_root",
                str(renders_dir),
                "--out_csv",
                str(results_dir / "selection_metrics.csv"),
                "--out_json",
                str(results_dir / "selection_metrics.json"),
            ],
            cwd=repo_dir,
            log_path=logs_dir / "eval_selection_metrics.log",
        )
    make_comparison_figures(experiment_dir)
    write_markdown_report(experiment_dir, experiment_dir / "代表MLP选取策略实验报告-120k.md")
    print(f"Report written to {experiment_dir / '代表MLP选取策略实验报告-120k.md'}")


if __name__ == "__main__":
    main()

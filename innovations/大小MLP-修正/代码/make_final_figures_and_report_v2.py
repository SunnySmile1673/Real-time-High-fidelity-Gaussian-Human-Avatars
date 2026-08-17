from __future__ import annotations

import csv
from pathlib import Path

import matplotlib.pyplot as plt
import numpy as np


METHODS = ["baseline", "smallmlp_safe", "smallmlp_medium", "smallmlp_aggressive"]
LABELS = ["Baseline", "Safe", "Medium", "Aggressive"]
COLORS = {
    "baseline": "#4D4D4D",
    "smallmlp_safe": "#3775BA",
    "smallmlp_medium": "#8BCF8B",
    "smallmlp_aggressive": "#B64342",
}
SPLITS = ["train_fit_probe", "near_heldout", "main_heldout_motion", "stress_heldout_motion"]
SPLIT_LABELS = ["train-fit", "near", "main", "stress"]


def read_csv(path: Path):
    rows = []
    with path.open("r", encoding="utf-8", newline="") as f:
        for row in csv.DictReader(f):
            out = {}
            for k, v in row.items():
                if k in ["split", "method", "reference", "worst_frame_pair"]:
                    out[k] = v
                else:
                    try:
                        out[k] = float(v)
                    except Exception:
                        out[k] = v
            rows.append(out)
    return rows


def setup_style():
    plt.rcParams.update(
        {
            "font.family": "DejaVu Sans",
            "font.size": 9,
            "axes.linewidth": 0.8,
            "axes.spines.top": False,
            "axes.spines.right": False,
            "figure.facecolor": "white",
            "axes.facecolor": "white",
            "savefig.facecolor": "white",
        }
    )


def save_all(fig, out_base: Path):
    out_base.parent.mkdir(parents=True, exist_ok=True)
    for ext in ["png", "pdf", "svg"]:
        fig.savefig(out_base.with_suffix(f".{ext}"), dpi=300)


def plot_figures(root: Path):
    results = root / "results_generalization_v2"
    out_dir = root / "整理结果" / "figures_paper_style"
    resource = read_csv(results / "resource_summary.csv")
    coeff = read_csv(results / "coeff_metrics_summary.csv")
    temporal = read_csv(results / "temporal_metrics_summary.csv")
    ref = read_csv(results / "render_reference_metrics_summary.csv")

    setup_style()
    res_by = {r["method"]: r for r in resource}
    fig, ax = plt.subplots(figsize=(5.8, 3.0))
    vals = [res_by[m]["fp16_weight_MB_per_frame"] for m in METHODS]
    ax.bar(LABELS, vals, color=[COLORS[m] for m in METHODS], edgecolor="#333333", linewidth=0.5)
    ax.set_yscale("log")
    ax.set_ylabel("FP16 weight stream (MB/frame)")
    ax.set_title("MLP Weight Bandwidth Footprint")
    for i, v in enumerate(vals):
        ax.text(i, v * 1.12, f"{v:.2f}", ha="center", va="bottom", fontsize=8)
    fig.tight_layout()
    save_all(fig, out_dir / "fig01_fp16_weight_stream")
    plt.close(fig)

    main_ref = {r["method"]: r for r in ref if r["split"] == "main_heldout_motion"}
    fig, ax1 = plt.subplots(figsize=(5.8, 3.0))
    student_methods = METHODS[1:]
    x = np.arange(len(student_methods))
    psnr = [main_ref[m]["psnr_mean"] for m in student_methods]
    ssim = [main_ref[m]["ssim_mean"] for m in student_methods]
    ax1.bar(x, psnr, color=[COLORS[m] for m in student_methods], edgecolor="#333333", linewidth=0.5)
    ax1.set_xticks(x, ["Safe", "Medium", "Aggressive"])
    ax1.set_ylabel("PSNR vs baseline render (dB)")
    ax1.set_title("Main Heldout Render Consistency")
    ax1.set_ylim(max(0, min(psnr) - 3), max(psnr) + 2)
    ax2 = ax1.twinx()
    ax2.plot(x, ssim, color="#222222", marker="o", linewidth=1.2, label="SSIM")
    ax2.set_ylabel("SSIM vs baseline render")
    ax2.set_ylim(min(ssim) - 0.002, 1.0005)
    fig.tight_layout()
    save_all(fig, out_dir / "fig02_main_render_consistency")
    plt.close(fig)

    width = 0.22
    xs = np.arange(len(SPLITS))
    fig, ax = plt.subplots(figsize=(7.0, 3.4))
    for offset, method in zip([-width, 0, width], METHODS[1:]):
        vals = []
        for split in SPLITS:
            match = [r for r in coeff if r["split"] == split and r["method"] == method]
            vals.append(match[0]["coeff_mse_mean"] if match else np.nan)
        ax.bar(xs + offset, vals, width=width, label=method.replace("smallmlp_", ""), color=COLORS[method], edgecolor="#333333", linewidth=0.4)
    ax.set_xticks(xs, SPLIT_LABELS)
    ax.set_ylabel("Coefficient MSE")
    ax.set_yscale("log")
    ax.set_title("Coefficient Generalization Across Pose Splits")
    ax.legend(frameon=False, ncol=3, fontsize=8)
    fig.tight_layout()
    save_all(fig, out_dir / "fig03_coeff_generalization")
    plt.close(fig)

    fig, ax = plt.subplots(figsize=(7.0, 3.4))
    for offset, method in zip([-width, 0, width], METHODS[1:]):
        vals = []
        for split in SPLITS:
            match = [r for r in temporal if r["split"] == split and r["method"] == method]
            vals.append(match[0]["temporal_delta_mse_p95"] if match else np.nan)
        ax.bar(xs + offset, vals, width=width, label=method.replace("smallmlp_", ""), color=COLORS[method], edgecolor="#333333", linewidth=0.4)
    ax.set_xticks(xs, SPLIT_LABELS)
    ax.set_ylabel("Temporal delta MSE p95")
    ax.set_yscale("log")
    ax.set_title("Temporal Stability")
    ax.legend(frameon=False, ncol=3, fontsize=8)
    fig.tight_layout()
    save_all(fig, out_dir / "fig04_temporal_p95")
    plt.close(fig)


def write_final_report(root: Path):
    results = root / "results_generalization_v2"
    resource = read_csv(results / "resource_summary.csv")
    coeff = read_csv(results / "coeff_metrics_summary.csv")
    temporal = read_csv(results / "temporal_metrics_summary.csv")
    ref = read_csv(results / "render_reference_metrics_summary.csv")
    render_gt = read_csv(results / "render_metrics_summary.csv")

    def row(rows, split, method):
        matches = [r for r in rows if r.get("split") == split and r.get("method") == method]
        return matches[0] if matches else {}

    lines = [
        "# 实验报告-大小MLP泛化验证-v2",
        "",
        "## 核心说明",
        "本实验使用 12w checkpoint 作为 teacher，只用 `00000000-00000899` 的 900 帧 pose 蒸馏小 MLP；`near_heldout`、`main_heldout_motion`、`stress_heldout_motion` 只用于评估。",
        "",
        "远端 subject02 图像文件实际只有 `cam00/00000000-00000079`，因此未见动作段没有 GT 图像。报告中 GT 渲染质量只覆盖 `train_fit_probe`；heldout 段使用 baseline-render 作为参考，衡量 student 渲染与 teacher 渲染的一致性。",
        "",
        "## 理论权重带宽",
        "| method | params | FP16 MB/frame | FP16 MB/s @60FPS | reduction |",
        "|---|---:|---:|---:|---:|",
    ]
    for r in resource:
        lines.append(f"| {r['method']} | {int(r['param_count'])} | {r['fp16_weight_MB_per_frame']:.3f} | {r['theoretical_fp16_weight_MBps_at_60fps']:.1f} | {r['theoretical_reduction_vs_baseline']:.2f}x |")
    lines += [
        "",
        "这些数值是 MLP 权重按帧流式读取时的理论权重流量，不是完整渲染器端到端片外带宽。",
        "",
        "## main_heldout_motion 系数泛化",
        "| method | coeff MSE mean | coeff MSE p95 | temporal p95 |",
        "|---|---:|---:|---:|",
    ]
    for method in METHODS[1:]:
        c = row(coeff, "main_heldout_motion", method)
        t = row(temporal, "main_heldout_motion", method)
        lines.append(f"| {method} | {c['coeff_mse_mean']:.6g} | {c['coeff_mse_p95']:.6g} | {t['temporal_delta_mse_p95']:.6g} |")
    lines += [
        "",
        "## train_fit_probe 真实 GT 渲染质量",
        "| method | frames | PSNR vs GT | SSIM vs GT |",
        "|---|---:|---:|---:|",
    ]
    for method in METHODS:
        r = row(render_gt, "train_fit_probe", method)
        lines.append(f"| {method} | {int(r.get('frames', 0))} | {float(r.get('psnr_mean', np.nan)):.4f} | {float(r.get('ssim_mean', np.nan)):.6f} |")
    lines += [
        "",
        "## heldout baseline-render 一致性",
        "| split | method | PSNR vs baseline render | SSIM vs baseline render | worst frame |",
        "|---|---|---:|---:|---:|",
    ]
    for split in ["near_heldout", "main_heldout_motion", "stress_heldout_motion"]:
        for method in METHODS[1:]:
            r = row(ref, split, method)
            lines.append(f"| {split} | {method} | {r['psnr_mean']:.4f} | {r['ssim_mean']:.6f} | {int(r['worst_frame_id_by_psnr_drop'])} |")
    lines += [
        "",
        "## 结论",
        "- medium 配置达到约 51.12x 的理论 FP16 权重流量降低，符合“约 50x”目标。",
        "- main heldout 上，safe/medium/aggressive 的系数 MSE mean 分别约为 "
        f"{row(coeff, 'main_heldout_motion', 'smallmlp_safe')['coeff_mse_mean']:.4g}、"
        f"{row(coeff, 'main_heldout_motion', 'smallmlp_medium')['coeff_mse_mean']:.4g}、"
        f"{row(coeff, 'main_heldout_motion', 'smallmlp_aggressive')['coeff_mse_mean']:.4g}。",
        "- baseline-render 一致性显示 safe 和 medium 在 main heldout 上都约 34.1 dB、SSIM 约 0.9937，aggressive 下降到约 33.3 dB。",
        "- stress 段的系数误差明显增大，主要是 head_neck 分量出现尖峰，说明超出训练动作分布时需要更多训练覆盖或更强 adapter。",
    ]
    (root / "实验报告-大小MLP泛化验证-v2.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    root = Path(__file__).resolve().parents[1]
    plot_figures(root)
    write_final_report(root)


if __name__ == "__main__":
    main()

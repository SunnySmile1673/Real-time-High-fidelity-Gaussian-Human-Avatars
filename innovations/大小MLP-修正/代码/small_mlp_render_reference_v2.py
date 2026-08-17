from __future__ import annotations

import argparse
import csv
import json
import math
import sys
import time
from pathlib import Path
from typing import Dict, List, Sequence

import numpy as np
import torch

import small_mlp_generalization_v2 as exp


def clone_cam(cam: Dict, device: torch.device) -> Dict:
    out = {}
    for key, value in cam.items():
        if torch.is_tensor(value):
            out[key] = value.detach().clone().to(device)
        else:
            out[key] = value
    return out


def load_full_pose_data(data_dir: Path) -> Dict[str, np.ndarray]:
    params = np.load(data_dir / "smpl_params.npz")
    n = len(params["global_orient"])
    poses, ths, rhs = [], [], []
    for frame_id in range(n):
        pose = np.concatenate(
            [
                params["global_orient"][frame_id],
                params["body_pose"][frame_id],
                np.zeros(3, dtype=np.float32),
                np.zeros(6, dtype=np.float32),
                params["left_hand_pose"][frame_id],
                params["right_hand_pose"][frame_id],
            ],
            axis=0,
        ).astype(np.float32)
        poses.append(pose)
        ths.append(params["transl"][frame_id].astype(np.float32))
        rhs.append(np.eye(3, dtype=np.float32))
    return {"pose": np.asarray(poses), "Th": np.asarray(ths), "Rh": np.asarray(rhs)}


def read_image(path: Path) -> np.ndarray:
    return exp.read_image(path)


def render_image(gaussians, cam: Dict, background: torch.Tensor) -> np.ndarray:
    image, alpha, info = gaussians.render(cam, background=background)
    torch.cuda.synchronize()
    return (torch.clamp(image, min=0, max=1.0) * 255).byte().contiguous().cpu().numpy()


def load_student(path: Path, cfg: exp.SmallMlpConfig, device: torch.device):
    ckpt = torch.load(path, map_location="cpu")
    model = exp.PartTrunkAnchorAdapter(cfg).to(device)
    model.load_state_dict(ckpt["state_dict"], strict=True)
    model.eval()
    return model


def write_csv(path: Path, rows: Sequence[Dict]) -> None:
    exp.write_csv(path, rows)


def summarize(split: str, method: str, rows: Sequence[Dict]) -> Dict:
    psnr_vals = [float(r["psnr_vs_baseline_render"]) for r in rows]
    ssim_vals = [float(r["ssim_vs_baseline_render"]) for r in rows]
    drops = [float(r["psnr_drop_vs_baseline"]) for r in rows]
    stats = exp.summarize_values(drops)
    worst_idx = int(np.argmax(np.asarray(drops))) if drops else 0
    return {
        "split": split,
        "method": method,
        "frames": len(rows),
        "reference": "baseline_render",
        "psnr_mean": float(np.mean(psnr_vals)) if psnr_vals else float("nan"),
        "ssim_mean": float(np.nanmean(ssim_vals)) if ssim_vals else float("nan"),
        "psnr_drop_vs_baseline_mean": stats["mean"],
        "psnr_drop_vs_baseline_p95": stats["p95"],
        "psnr_drop_vs_baseline_max": stats["max"],
        "ssim_drop_vs_baseline_mean": float(1.0 - np.nanmean(ssim_vals)) if ssim_vals else float("nan"),
        "worst_frame_id_by_psnr_drop": int(rows[worst_idx]["frame_id"]) if rows else -1,
    }


def make_reference_report(path: Path, resource_rows: Sequence[Dict], render_rows: Sequence[Dict]) -> None:
    lines = [
        "# 补充报告-大小MLP heldout 无GT渲染一致性",
        "",
        "远端 subject02 的图像文件只有 `cam00/00000000.jpg` 到 `cam00/00000079.jpg`，因此 `near_heldout`、`main_heldout_motion` 和 `stress_heldout_motion` 没有 GT 图像，不能计算真实 GT PSNR/SSIM。",
        "",
        "本补充实验使用第 0 帧 cam00 相机作为固定相机模板，对 heldout pose 做 baseline 渲染，并把 baseline 渲染作为参考图，计算 student 渲染与 baseline 渲染之间的一致性 PSNR/SSIM。它反映的是“小 MLP 替换后渲染输出是否接近原始 teacher 渲染”，不是对真实图像的重建质量。",
        "",
        "## 理论权重带宽",
        "| method | FP16 MB/frame | FP16 MB/s @60FPS | reduction |",
        "|---|---:|---:|---:|",
    ]
    for row in resource_rows:
        lines.append(
            f"| {row['method']} | {row['fp16_weight_MB_per_frame']:.3f} | "
            f"{row['theoretical_fp16_weight_MBps_at_60fps']:.1f} | {row['theoretical_reduction_vs_baseline']:.2f}x |"
        )
    lines += ["", "## Baseline-render 参考一致性", "| split | method | frames | PSNR vs baseline render | SSIM vs baseline render | worst frame |", "|---|---|---:|---:|---:|---:|"]
    for row in render_rows:
        lines.append(
            f"| {row['split']} | {row['method']} | {row['frames']} | "
            f"{row['psnr_mean']:.4f} | {row['ssim_mean']:.6f} | {row['worst_frame_id_by_psnr_drop']} |"
        )
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo_dir", default="/root/autodl-tmp/mmlphuman")
    parser.add_argument("--source_model_dir", default="/root/autodl-tmp/models/avrex_lbn1_full")
    parser.add_argument("--data_dir", default="/root/autodl-tmp/dataset/subject02/subject02")
    parser.add_argument("--weights_grid_dir", default="/root/autodl-tmp/avatarrex_lbn1")
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/small_mlp_generalization_v2")
    parser.add_argument("--cam_id", type=int, default=0)
    args = parser.parse_args()

    repo_dir = Path(args.repo_dir)
    source_model_dir = Path(args.source_model_dir)
    data_dir = Path(args.data_dir)
    experiment_dir = Path(args.experiment_dir)
    results_dir = exp.ensure_dir(experiment_dir / "results_generalization_v2")
    render_root = exp.ensure_dir(experiment_dir / "renders_generalization_v2")
    paper_fig_dir = exp.ensure_dir(experiment_dir / "整理结果" / "figures_paper_style")
    csv_dir = exp.ensure_dir(experiment_dir / "整理结果" / "csv")
    code_dir = exp.ensure_dir(experiment_dir / "代码")

    exp.install_dependency_stubs(repo_dir, experiment_dir)
    this_file = Path(__file__).resolve()
    target = (code_dir / this_file.name).resolve()
    if this_file != target:
        import shutil

        shutil.copy2(this_file, target)

    original_get_encoded, _ = exp.patch_gaussian_model(repo_dir)
    OmegaConf, get_dataset_type, data_to_cam, load_model, interpolate_skinningfield, init_smpl_pose = exp.load_project_objects(repo_dir)
    init_smpl_pose()
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    cfg_args = OmegaConf.load(str(source_model_dir / "config.yaml"))
    background = torch.as_tensor(np.array(cfg_args.background)).float().to(device)

    dataset_type = get_dataset_type(str(data_dir))
    dataset = dataset_type(
        datadir=str(data_dir),
        frame_ids=[0],
        cam_ids=[int(args.cam_id)],
        background=np.array(cfg_args.background),
        image_scaling=cfg_args.image_scaling,
    )
    loader = torch.utils.data.DataLoader(dataset, batch_size=1, shuffle=False, num_workers=0)
    cam_template = data_to_cam(next(iter(loader)), non_blocking=False)
    pose_data = load_full_pose_data(data_dir)

    probe_model = load_model(str(source_model_dir))
    probe_model.is_test = False
    exp.attach_weights_grid_info(probe_model, Path(args.weights_grid_dir), device)
    anchor_part_id = exp.build_anchor_part_id(probe_model, interpolate_skinningfield).to(device)
    del probe_model
    torch.cuda.empty_cache()

    students = {
        cfg.name: load_student(results_dir / "checkpoints" / f"{cfg.name}.pth", cfg, device)
        for cfg in exp.CONFIGS
    }
    methods = ["baseline"] + [cfg.name for cfg in exp.CONFIGS]
    render_summary_rows: List[Dict] = []
    all_per_frame: List[Dict] = []

    for split in ["near_heldout", "main_heldout_motion", "stress_heldout_motion"]:
        print(f"reference render split={split}", flush=True)
        frame_ids = exp.split_frame_ids(split)
        baseline_dir = exp.ensure_dir(render_root / "baseline" / split / "baseline_ref")
        baseline_images: Dict[int, np.ndarray] = {}

        gaussians = load_model(str(source_model_dir))
        gaussians.is_test = False
        exp.attach_weights_grid_info(gaussians, Path(args.weights_grid_dir), device)
        gaussians.small_mlp_model = None
        for frame_id in frame_ids:
            cam = clone_cam(cam_template, device)
            cam["frame_id"] = int(frame_id)
            cam["pose"] = torch.as_tensor(pose_data["pose"][frame_id]).float().to(device)
            cam["Th"] = torch.as_tensor(pose_data["Th"][frame_id]).float().to(device)
            cam["Rh"] = torch.as_tensor(pose_data["Rh"][frame_id]).float().to(device)
            gaussians.smpl_poses = cam["pose"]
            gaussians.Th, gaussians.Rh = cam["Th"], cam["Rh"]
            image = render_image(gaussians, cam, background)
            baseline_images[int(frame_id)] = image
            exp.write_image(baseline_dir / f"{frame_id:08d}.png", image)
        del gaussians
        torch.cuda.empty_cache()

        for method in methods:
            if method == "baseline":
                rows = [
                    {
                        "split": split,
                        "method": method,
                        "frame_id": int(frame_id),
                        "psnr_vs_baseline_render": 99.0,
                        "ssim_vs_baseline_render": 1.0,
                        "psnr_drop_vs_baseline": 0.0,
                        "ssim_drop_vs_baseline": 0.0,
                    }
                    for frame_id in frame_ids
                ]
                render_summary_rows.append(summarize(split, method, rows))
                all_per_frame.extend(rows)
                write_csv(results_dir / "per_frame" / f"render_reference_{split}_{method}.csv", rows)
                continue

            print(f"reference rendering {method} {split}", flush=True)
            out_dir = exp.ensure_dir(render_root / method / split / "result")
            gaussians = load_model(str(source_model_dir))
            gaussians.is_test = False
            exp.attach_weights_grid_info(gaussians, Path(args.weights_grid_dir), device)
            gaussians.small_mlp_model = students[method]
            gaussians.small_mlp_anchor_part_id = anchor_part_id.to(device)
            rows = []
            start = time.time()
            for frame_id in frame_ids:
                cam = clone_cam(cam_template, device)
                cam["frame_id"] = int(frame_id)
                cam["pose"] = torch.as_tensor(pose_data["pose"][frame_id]).float().to(device)
                cam["Th"] = torch.as_tensor(pose_data["Th"][frame_id]).float().to(device)
                cam["Rh"] = torch.as_tensor(pose_data["Rh"][frame_id]).float().to(device)
                gaussians.smpl_poses = cam["pose"]
                gaussians.Th, gaussians.Rh = cam["Th"], cam["Rh"]
                image = render_image(gaussians, cam, background)
                ref = baseline_images[int(frame_id)]
                exp.write_image(out_dir / f"{frame_id:08d}.png", image)
                rows.append(
                    {
                        "split": split,
                        "method": method,
                        "frame_id": int(frame_id),
                        "psnr_vs_baseline_render": exp.psnr(image, ref),
                        "ssim_vs_baseline_render": exp.ssim_value(image, ref),
                        "psnr_drop_vs_baseline": 99.0 - exp.psnr(image, ref),
                        "ssim_drop_vs_baseline": 1.0 - exp.ssim_value(image, ref),
                    }
                )
            elapsed = time.time() - start
            for row in rows:
                row["fps"] = len(rows) / elapsed
            render_summary_rows.append(summarize(split, method, rows))
            all_per_frame.extend(rows)
            write_csv(results_dir / "per_frame" / f"render_reference_{split}_{method}.csv", rows)
            del gaussians
            torch.cuda.empty_cache()

        exp.make_side_by_side(render_root, split, frame_ids[0], experiment_dir / "figures" / f"reference_comparison_{split}_{frame_ids[0]:08d}.png")

    write_csv(results_dir / "render_reference_metrics_summary.csv", render_summary_rows)
    write_csv(csv_dir / "render_reference_metrics_summary.csv", render_summary_rows)
    write_csv(results_dir / "per_frame" / "render_reference_all.csv", all_per_frame)

    resource_rows = list(csv.DictReader((results_dir / "resource_summary.csv").open(encoding="utf-8")))
    for row in resource_rows:
        for key in list(row.keys()):
            try:
                row[key] = float(row[key]) if key != "method" else row[key]
            except Exception:
                pass
    coeff_rows = list(csv.DictReader((results_dir / "coeff_metrics_summary.csv").open(encoding="utf-8")))
    temporal_rows = list(csv.DictReader((results_dir / "temporal_metrics_summary.csv").open(encoding="utf-8")))
    for rows in [coeff_rows, temporal_rows]:
        for row in rows:
            for key in list(row.keys()):
                if key in ["split", "method", "worst_frame_pair"]:
                    continue
                try:
                    row[key] = float(row[key])
                except Exception:
                    pass
    exp.make_paper_style_figures(paper_fig_dir, resource_rows, render_summary_rows, coeff_rows, temporal_rows)
    make_reference_report(experiment_dir / "补充报告-大小MLP-heldout无GT渲染一致性.md", resource_rows, render_summary_rows)
    print(json.dumps({"render_reference_rows": render_summary_rows}, ensure_ascii=False, indent=2), flush=True)


if __name__ == "__main__":
    main()

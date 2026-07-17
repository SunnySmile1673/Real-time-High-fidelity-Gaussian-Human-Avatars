import csv
import json
import math
import os
from argparse import ArgumentParser
from os import path
import sys
import types

import numpy as np
import torch

try:
    import imageio.v3 as iio
except Exception:
    iio = None
    from PIL import Image

ROOT = path.abspath(path.join(path.dirname(__file__), "..", ".."))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

try:
    import pytorch3d  # noqa: F401
except Exception:
    pytorch3d_module = types.ModuleType("pytorch3d")
    ops_module = types.ModuleType("pytorch3d.ops")

    def _missing_knn_points(*args, **kwargs):
        raise ImportError("pytorch3d is required only for training/create_from_pcd, not representative inference eval")

    ops_module.knn_points = _missing_knn_points
    pytorch3d_module.ops = ops_module
    sys.modules["pytorch3d"] = pytorch3d_module
    sys.modules["pytorch3d.ops"] = ops_module

from scene.net_vis import load_model
from utils.smpl_utils import init_smpl_pose
from experiments.representative_mlp.representative_inference import (
    attach_representative_inference,
    representative_vmap_mlp,
)


try:
    from skimage.metrics import structural_similarity
except Exception:
    structural_similarity = None


def image_pairs(render_dir):
    result_dir = path.join(render_dir, "result")
    gt_dir = path.join(render_dir, "gt")
    names = sorted(set(os.listdir(result_dir)).intersection(os.listdir(gt_dir)))
    for name in names:
        yield path.join(result_dir, name), path.join(gt_dir, name)


def imread(file_path):
    if iio is not None:
        return iio.imread(file_path)
    return np.asarray(Image.open(file_path))


def psnr(pred, gt):
    mse = np.mean((pred.astype(np.float32) / 255.0 - gt.astype(np.float32) / 255.0) ** 2)
    if mse <= 0:
        return float("inf")
    return -10.0 * math.log10(mse)


def ssim(pred, gt):
    if structural_similarity is None:
        return float("nan")
    return structural_similarity(gt, pred, channel_axis=-1, data_range=255)


def read_fps(render_dir):
    fps_path = path.join(render_dir, "fps_summary.json")
    if not path.exists(fps_path):
        return float("nan")
    with open(fps_path, "r", encoding="utf-8") as f:
        return float(json.load(f).get("fps", float("nan")))


def render_metrics(render_dir):
    psnrs, ssims = [], []
    for pred_path, gt_path in image_pairs(render_dir):
        pred = imread(pred_path)
        gt = imread(gt_path)
        if pred.ndim == 4:
            pred = pred[0]
        if gt.ndim == 4:
            gt = gt[0]
        psnrs.append(psnr(pred, gt))
        ssims.append(ssim(pred, gt))
    return {
        "psnr": float(np.mean(psnrs)) if psnrs else float("nan"),
        "ssim": float(np.nanmean(ssims)) if ssims else float("nan"),
        "lpips": float("nan"),
        "fid": float("nan"),
        "fps": read_fps(render_dir),
    }


@torch.no_grad()
def coefficient_metrics(model_dir, data_dir, max_poses=64):
    init_smpl_pose()
    gaussians = load_model(model_dir)
    gaussians.is_test = False
    attach_representative_inference(gaussians, data_dir, "baseline")
    poses = []
    for key in sorted(gaussians.all_poses.keys())[:max_poses]:
        poses.append(gaussians.all_poses[key][3:3 * 22].cuda())
    if not poses:
        poses.append(gaussians.get_joint_features)

    rows = {}
    for mode in ["medium", "aggressive"]:
        mses, maes = [], []
        for pose in poses:
            baseline = representative_vmap_mlp(
                gaussians.encoder_feat_params,
                pose,
                gaussians.anchor_part_id,
                gaussians.global_rep_id,
                gaussians.part_rep_ids,
                "baseline",
            )
            candidate = representative_vmap_mlp(
                gaussians.encoder_feat_params,
                pose,
                gaussians.anchor_part_id,
                gaussians.global_rep_id,
                gaussians.part_rep_ids,
                mode,
            )
            diff = candidate - baseline
            mses.append(torch.mean(diff * diff).item())
            maes.append(torch.mean(torch.abs(diff)).item())
        rows[mode] = {"coeff_mse": float(np.mean(mses)), "coeff_mae": float(np.mean(maes))}
    rows["baseline"] = {"coeff_mse": 0.0, "coeff_mae": 0.0}
    return rows


def main():
    parser = ArgumentParser()
    parser.add_argument("--model_dir", required=True)
    parser.add_argument("--data_dir", required=True)
    parser.add_argument("--baseline_dir", default="render_baseline")
    parser.add_argument("--medium_dir", default="render_representative_medium")
    parser.add_argument("--aggressive_dir", default="render_representative_aggressive")
    parser.add_argument("--out_csv", default="experiments/representative_mlp/render_metrics.csv")
    args = parser.parse_args()

    coeff = coefficient_metrics(args.model_dir, args.data_dir)
    dirs = {
        "baseline": args.baseline_dir,
        "representative_medium": args.medium_dir,
        "representative_aggressive": args.aggressive_dir,
    }
    mode_key = {
        "baseline": "baseline",
        "representative_medium": "medium",
        "representative_aggressive": "aggressive",
    }
    rows = []
    for method, render_dir in dirs.items():
        item = {"method": method}
        item.update(render_metrics(render_dir))
        item.update(coeff[mode_key[method]])
        rows.append(item)

    with open(args.out_csv, "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)
    for row in rows:
        print(row)


if __name__ == "__main__":
    main()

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

try:
    from scipy import linalg
except Exception:
    linalg = None

try:
    from skimage.metrics import structural_similarity
except Exception:
    structural_similarity = None


ROOT = path.abspath(path.join(path.dirname(__file__), "..", ".."))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

CODEBOOK_EXPERIMENT = "/root/autodl-tmp/mmlphuman/codebook_experiment"
PRIVATE_DEPS = path.join(CODEBOOK_EXPERIMENT, "deps", "python")
if path.isdir(PRIVATE_DEPS) and PRIVATE_DEPS not in sys.path:
    sys.path.insert(0, PRIVATE_DEPS)
PRIVATE_BIN = path.join(PRIVATE_DEPS, "bin")
if path.isdir(PRIVATE_BIN):
    os.environ["PATH"] = PRIVATE_BIN + os.pathsep + os.environ.get("PATH", "")
try:
    import ninja

    if path.isdir(str(ninja.BIN_DIR)):
        os.environ["PATH"] = str(ninja.BIN_DIR) + os.pathsep + os.environ.get("PATH", "")
except Exception:
    pass
os.environ.setdefault("TORCH_EXTENSIONS_DIR", path.join(CODEBOOK_EXPERIMENT, "torch_extensions"))


def install_import_stubs():
    try:
        import pytorch3d  # noqa: F401
    except Exception:
        pytorch3d_module = types.ModuleType("pytorch3d")
        ops_module = types.ModuleType("pytorch3d.ops")

        def _missing_knn_points(*args, **kwargs):
            raise ImportError("pytorch3d.ops.knn_points is unavailable in this eval-only script")

        ops_module.knn_points = _missing_knn_points
        pytorch3d_module.ops = ops_module
        sys.modules["pytorch3d"] = pytorch3d_module
        sys.modules["pytorch3d.ops"] = ops_module

    try:
        import torch_pca  # noqa: F401
    except Exception:
        torch_pca_module = types.ModuleType("torch_pca")

        class PCA:
            def __init__(self, n_components):
                self.n_components = int(n_components)

            def fit(self, x):
                x = x.float()
                self.mean_ = x.mean(dim=0, keepdim=True)
                centered = x - self.mean_
                _, singular_values, vh = torch.linalg.svd(centered, full_matrices=False)
                self.components_ = vh[: self.n_components]
                denom = max(int(x.shape[0]) - 1, 1)
                self.explained_variance_ = (singular_values[: self.n_components] ** 2) / denom
                return self

            def transform(self, x):
                return (x.float() - self.mean_) @ self.components_.transpose(0, 1)

            def inverse_transform(self, z):
                return z.float() @ self.components_ + self.mean_

        torch_pca_module.PCA = PCA
        sys.modules["torch_pca"] = torch_pca_module


install_import_stubs()

from scene.net_vis import load_model
from utils.smpl_utils import init_smpl_pose
from experiments.representative_selection.selection_inference import (
    attach_selection_inference,
    selection_vmap_mlp,
)


METHODS = [
    ("baseline", "baseline", "baseline"),
    ("spatial_medium", "spatial", "medium"),
    ("spatial_aggressive", "spatial", "aggressive"),
    ("mean_medium", "mean", "medium"),
    ("mean_aggressive", "mean", "aggressive"),
    ("medoid_medium", "medoid", "medium"),
    ("medoid_aggressive", "medoid", "aggressive"),
]


def imread(file_path):
    if iio is not None:
        return iio.imread(file_path)
    return np.asarray(Image.open(file_path))


def image_pairs(render_dir):
    result_dir = path.join(render_dir, "result")
    gt_dir = path.join(render_dir, "gt")
    if not path.isdir(result_dir) or not path.isdir(gt_dir):
        return []
    names = sorted(set(os.listdir(result_dir)).intersection(os.listdir(gt_dir)))
    return [(path.join(result_dir, name), path.join(gt_dir, name), name) for name in names]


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


def load_image_batch(paths, device, size=None):
    imgs = []
    for p in paths:
        arr = imread(p)
        if arr.ndim == 4:
            arr = arr[0]
        if arr.shape[-1] == 4:
            arr = arr[..., :3]
        t = torch.from_numpy(arr).float().permute(2, 0, 1) / 255.0
        imgs.append(t)
    batch = torch.stack(imgs, dim=0).to(device)
    if size is not None:
        batch = torch.nn.functional.interpolate(batch, size=size, mode="bilinear", align_corners=False)
    return batch


def try_lpips(result_paths, gt_paths, device, batch_size=8):
    try:
        import lpips
    except Exception as exc:
        return float("nan"), f"lpips unavailable: {exc}"
    try:
        net = lpips.LPIPS(net="alex").to(device).eval()
        values = []
        with torch.no_grad():
            for start in range(0, len(result_paths), batch_size):
                pred = load_image_batch(result_paths[start : start + batch_size], device) * 2 - 1
                gt = load_image_batch(gt_paths[start : start + batch_size], device) * 2 - 1
                values.extend(net(pred, gt).reshape(-1).detach().cpu().tolist())
        return float(np.mean(values)) if values else float("nan"), None
    except Exception as exc:
        return float("nan"), f"lpips failed: {exc}"


def inception_features(paths, device, batch_size=8):
    from torchvision.models import Inception_V3_Weights, inception_v3

    weights = Inception_V3_Weights.DEFAULT
    model = inception_v3(weights=weights, transform_input=False, aux_logits=True)
    model.fc = torch.nn.Identity()
    model = model.to(device).eval()

    feats = []
    with torch.no_grad():
        for start in range(0, len(paths), batch_size):
            batch = load_image_batch(paths[start : start + batch_size], device, size=(299, 299))
            batch = weights.transforms()(batch)
            out = model(batch)
            if isinstance(out, tuple):
                out = out[0]
            feats.append(out.detach().cpu().numpy())
    return np.concatenate(feats, axis=0)


def fid_from_features(real_feats, fake_feats):
    if linalg is None:
        raise RuntimeError("scipy.linalg is unavailable")
    mu1, sigma1 = real_feats.mean(axis=0), np.cov(real_feats, rowvar=False)
    mu2, sigma2 = fake_feats.mean(axis=0), np.cov(fake_feats, rowvar=False)
    diff = mu1 - mu2
    covmean, _ = linalg.sqrtm(sigma1.dot(sigma2), disp=False)
    if not np.isfinite(covmean).all():
        eps = np.eye(sigma1.shape[0]) * 1e-6
        covmean = linalg.sqrtm((sigma1 + eps).dot(sigma2 + eps))
    if np.iscomplexobj(covmean):
        covmean = covmean.real
    return float(diff.dot(diff) + np.trace(sigma1 + sigma2 - 2 * covmean))


def try_fid(result_paths, gt_paths, device):
    try:
        real_feats = inception_features(gt_paths, device)
        fake_feats = inception_features(result_paths, device)
        return fid_from_features(real_feats, fake_feats), None
    except Exception as exc:
        return float("nan"), f"fid failed: {exc}"


def render_metrics(render_dir, device, batch_size=8):
    pairs = image_pairs(render_dir)
    psnrs, ssims = [], []
    per_image = []
    for pred_path, gt_path, name in pairs:
        pred = imread(pred_path)
        gt = imread(gt_path)
        if pred.ndim == 4:
            pred = pred[0]
        if gt.ndim == 4:
            gt = gt[0]
        item = {"image": name, "psnr": psnr(pred, gt), "ssim": ssim(pred, gt)}
        psnrs.append(item["psnr"])
        ssims.append(item["ssim"])
        per_image.append(item)

    result_paths = [p[0] for p in pairs]
    gt_paths = [p[1] for p in pairs]
    lpips_value, lpips_note = try_lpips(result_paths, gt_paths, device, batch_size=batch_size)
    fid_value, fid_note = try_fid(result_paths, gt_paths, device)
    return {
        "summary": {
            "psnr": float(np.mean(psnrs)) if psnrs else float("nan"),
            "ssim": float(np.nanmean(ssims)) if ssims else float("nan"),
            "lpips": lpips_value,
            "fid": fid_value,
            "fps": read_fps(render_dir),
        },
        "per_image": per_image,
        "notes": [note for note in [lpips_note, fid_note] if note],
    }


@torch.no_grad()
def coefficient_metrics(model_dir, data_dir, max_poses=64):
    init_smpl_pose()
    gaussians = load_model(model_dir)
    gaussians.is_test = False
    attach_selection_inference(gaussians, data_dir, "baseline", "baseline")
    poses = [gaussians.all_poses[key][3 : 3 * 22].cuda() for key in sorted(gaussians.all_poses.keys())[:max_poses]]
    if not poses:
        poses.append(gaussians.get_joint_features)

    rows = {"baseline": {"coeff_mse": 0.0, "coeff_mae": 0.0}}
    for method, selection, share_mode in METHODS[1:]:
        attach_selection_inference(gaussians, data_dir, selection, share_mode)
        mses, maes = [], []
        for pose in poses:
            baseline = selection_vmap_mlp(
                gaussians.encoder_feat_params,
                pose,
                gaussians.selection_anchor_part_id,
                {"metadata": {}},
                "baseline",
            )
            candidate = selection_vmap_mlp(
                gaussians.encoder_feat_params,
                pose,
                gaussians.selection_anchor_part_id,
                gaussians.selection_shared_layers,
                share_mode,
            )
            diff = candidate - baseline
            mses.append(torch.mean(diff * diff).item())
            maes.append(torch.mean(torch.abs(diff)).item())
        rows[method] = {"coeff_mse": float(np.mean(mses)), "coeff_mae": float(np.mean(maes))}
    return rows


def write_csv(pathname, rows):
    if not rows:
        return
    with open(pathname, "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)


def main():
    parser = ArgumentParser()
    parser.add_argument("--model_dir", required=True)
    parser.add_argument("--data_dir", required=True)
    parser.add_argument("--render_root", required=True)
    parser.add_argument("--out_csv", required=True)
    parser.add_argument("--out_json", required=True)
    parser.add_argument("--max_poses", type=int, default=64)
    parser.add_argument("--batch_size", type=int, default=8)
    args = parser.parse_args()

    device = "cuda" if torch.cuda.is_available() else "cpu"
    coeff = coefficient_metrics(args.model_dir, args.data_dir, max_poses=args.max_poses)

    rows = []
    all_notes = {}
    for method, _, _ in METHODS:
        render_dir = path.join(args.render_root, f"render_{method}")
        metrics = render_metrics(render_dir, device, batch_size=args.batch_size)
        item = {"method": method}
        item.update(metrics["summary"])
        item.update(coeff[method])
        rows.append(item)
        if metrics["notes"]:
            all_notes[method] = metrics["notes"]
        per_image_path = path.join(path.dirname(args.out_csv), f"per_image_metrics_{method}.csv")
        write_csv(per_image_path, metrics["per_image"])
        print(item)

    write_csv(args.out_csv, rows)
    with open(args.out_json, "w", encoding="utf-8") as f:
        json.dump({"rows": rows, "notes": all_notes}, f, ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main()

"""Run sparse rendering experiments for the avatar 3DGS pipeline.

This file is intentionally standalone.  It does not edit the original
MMLPHuman source files.  It loads an existing checkpoint, computes masks in
this experiment script, and calls gsplat with masked tensors.
"""

from __future__ import annotations

import argparse
import csv
import json
import math
import os
import shutil
import sys
import time
import types
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Tuple

import numpy as np
import torch
import torch.nn.functional as F


def install_import_stubs() -> None:
    """Install tiny stubs for optional packages that are not used here."""
    try:
        import pytorch3d  # noqa: F401
    except Exception:
        pytorch3d_module = types.ModuleType("pytorch3d")
        ops_module = types.ModuleType("pytorch3d.ops")

        def missing_knn_points(*args, **kwargs):
            raise ImportError("pytorch3d.ops.knn_points is unavailable in this experiment")

        ops_module.knn_points = missing_knn_points
        pytorch3d_module.ops = ops_module
        sys.modules["pytorch3d"] = pytorch3d_module
        sys.modules["pytorch3d.ops"] = ops_module

    try:
        import torch_pca  # noqa: F401
    except Exception:
        torch_pca_module = types.ModuleType("torch_pca")

        class PCA:
            def __init__(self, n_components: int):
                self.n_components = int(n_components)

            def fit(self, x: torch.Tensor):
                x = x.float()
                self.mean_ = x.mean(dim=0, keepdim=True)
                centered = x - self.mean_
                _, singular_values, vh = torch.linalg.svd(centered, full_matrices=False)
                self.components_ = vh[: self.n_components]
                denom = max(int(x.shape[0]) - 1, 1)
                self.explained_variance_ = (singular_values[: self.n_components] ** 2) / denom
                return self

            def transform(self, x: torch.Tensor) -> torch.Tensor:
                return (x.float() - self.mean_) @ self.components_.transpose(0, 1)

            def inverse_transform(self, z: torch.Tensor) -> torch.Tensor:
                return z.float() @ self.components_ + self.mean_

        torch_pca_module.PCA = PCA
        sys.modules["torch_pca"] = torch_pca_module


@dataclass(frozen=True)
class Variant:
    name: str
    family: str
    view_margin: Optional[float] = None
    opacity_threshold: Optional[float] = None
    early_opacity_quantile: float = 0.0
    score_quantile: float = 0.0
    early_opacity: bool = False


VARIANTS: List[Variant] = [
    Variant("baseline", "baseline"),
    Variant("conventional_safe", "conventional", view_margin=32.0, opacity_threshold=0.001, score_quantile=0.05),
    Variant("conventional_medium", "conventional", view_margin=16.0, opacity_threshold=0.005, score_quantile=0.15),
    Variant("conventional_aggressive", "conventional", view_margin=8.0, opacity_threshold=0.010, score_quantile=0.30),
    Variant("early_opacity_safe", "early_opacity", view_margin=32.0, opacity_threshold=0.001, score_quantile=0.05, early_opacity=True),
    Variant("early_opacity_medium", "early_opacity", view_margin=16.0, opacity_threshold=0.005, score_quantile=0.15, early_opacity=True),
    Variant("early_opacity_aggressive", "early_opacity", view_margin=8.0, opacity_threshold=0.010, score_quantile=0.30, early_opacity=True),
    Variant("early_opacity_q05", "early_opacity_quantile", view_margin=16.0, early_opacity_quantile=0.05, score_quantile=0.10, early_opacity=True),
    Variant("early_opacity_q10", "early_opacity_quantile", view_margin=16.0, early_opacity_quantile=0.10, score_quantile=0.10, early_opacity=True),
    Variant("early_opacity_q20", "early_opacity_quantile", view_margin=16.0, early_opacity_quantile=0.20, score_quantile=0.10, early_opacity=True),
]


def ensure_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    return path


def write_csv(path: Path, rows: List[Dict]) -> None:
    ensure_dir(path.parent)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    columns: List[str] = []
    for row in rows:
        for key in row:
            if key not in columns:
                columns.append(key)
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=columns)
        writer.writeheader()
        writer.writerows(rows)


def save_json(path: Path, data) -> None:
    ensure_dir(path.parent)
    with path.open("w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)


def image_to_uint8(image: torch.Tensor) -> np.ndarray:
    return (torch.clamp(image, 0.0, 1.0) * 255.0).byte().contiguous().cpu().numpy()


def psnr_torch(img: torch.Tensor, ref: torch.Tensor) -> float:
    mse = torch.mean((torch.clamp(img, 0.0, 1.0) - torch.clamp(ref, 0.0, 1.0)) ** 2)
    if float(mse) <= 0.0:
        return float("inf")
    return float(-10.0 * torch.log10(mse))


def ssim_torch(img: torch.Tensor, ref: torch.Tensor) -> float:
    x_cpu = torch.clamp(img, 0.0, 1.0).detach().cpu().numpy()
    y_cpu = torch.clamp(ref, 0.0, 1.0).detach().cpu().numpy()
    try:
        from skimage.metrics import structural_similarity

        return float(structural_similarity(x_cpu, y_cpu, data_range=1.0, channel_axis=2))
    except Exception:
        pass
    try:
        from torchmetrics.functional.image import structural_similarity_index_measure

        x = torch.clamp(img, 0.0, 1.0).permute(2, 0, 1)[None]
        y = torch.clamp(ref, 0.0, 1.0).permute(2, 0, 1)[None]
        return float(structural_similarity_index_measure(x, y, data_range=1.0))
    except Exception:
        return float("nan")


def copy_source_files(model_dir: Path, experiment_dir: Path) -> None:
    dst = ensure_dir(experiment_dir / "source_model_files")
    for name in ["config.yaml", "cameras.json", "poses.json"]:
        src = model_dir / name
        if src.exists():
            shutil.copy2(src, dst / name)


def load_project(repo_dir: Path):
    experiment_dir = repo_dir / "sparse_experiment"
    os.environ.setdefault("TORCH_EXTENSIONS_DIR", str(experiment_dir / "torch_extensions"))
    if str(repo_dir) not in sys.path:
        sys.path.insert(0, str(repo_dir))
    private_deps = repo_dir / "codebook_experiment" / "deps" / "python"
    if private_deps.exists() and str(private_deps) not in sys.path:
        sys.path.insert(0, str(private_deps))
    private_bin = private_deps / "bin"
    if private_bin.exists():
        os.environ["PATH"] = str(private_bin) + os.pathsep + os.environ.get("PATH", "")
    try:
        import ninja

        if Path(str(ninja.BIN_DIR)).exists():
            os.environ["PATH"] = str(ninja.BIN_DIR) + os.pathsep + os.environ.get("PATH", "")
    except Exception:
        pass
    install_import_stubs()
    from omegaconf import OmegaConf
    from torch.utils.data import DataLoader
    from gsplat import quat_scale_to_covar_preci, rasterization, spherical_harmonics
    from scene.dataset import data_to_cam, get_dataset_type
    from scene.net_vis import load_model
    from utils.smpl_utils import init_smpl_pose

    return {
        "OmegaConf": OmegaConf,
        "DataLoader": DataLoader,
        "rasterization": rasterization,
        "quat_scale_to_covar_preci": quat_scale_to_covar_preci,
        "spherical_harmonics": spherical_harmonics,
        "data_to_cam": data_to_cam,
        "get_dataset_type": get_dataset_type,
        "load_model": load_model,
        "init_smpl_pose": init_smpl_pose,
    }


def gaussian_feature_weight(gaussians, idx: torch.Tensor) -> torch.Tensor:
    features = gaussians.get_encoded_feature[..., : gaussians.num_basis]
    nbr = gaussians.nbr_gsft[idx]
    w = gaussians.nbr_gsft_wght[idx]
    return torch.einsum("nrc,nr->nc", features[nbr], w)


def opacity_for_idx(gaussians, idx: torch.Tensor, features: Optional[torch.Tensor] = None) -> torch.Tensor:
    if not bool(gaussians.is_gsparam_bs):
        return gaussians.opacity_activation(gaussians._opacity[idx])
    if features is None:
        features = gaussian_feature_weight(gaussians, idx)
    dopacity = torch.einsum("nc,nc->n", features, gaussians.opacity_bs[idx])
    return gaussians.opacity_activation(gaussians._opacity[idx] + dopacity)


def sh_for_idx(gaussians, idx: torch.Tensor, features: Optional[torch.Tensor]) -> torch.Tensor:
    if gaussians.sh_degree == 0:
        sh = gaussians._sh0[idx]
    else:
        sh = torch.cat([gaussians._sh0[idx], gaussians._shN[idx]], dim=1)
    if bool(gaussians.is_gsparam_bs):
        if features is None:
            features = gaussian_feature_weight(gaussians, idx)
        dsh0 = torch.einsum("nc,ncxy->nxy", features, gaussians.sh0_bs[idx])
        if gaussians.sh_degree == 0:
            dsh = dsh0
        else:
            dshn = torch.einsum("nc,ncxy->nxy", features, gaussians.shN_bs[idx])
            dsh = torch.cat([dsh0, dshn], dim=1)
        sh = sh + dsh
    return sh


def scaling_for_idx(gaussians, idx: torch.Tensor, features: Optional[torch.Tensor]) -> torch.Tensor:
    if not bool(gaussians.is_gsparam_bs):
        return gaussians.scaling_activation(gaussians._scaling[idx])
    if features is None:
        features = gaussian_feature_weight(gaussians, idx)
    dscaling = torch.einsum("nc,ncl->nl", features, gaussians.scaling_bs[idx])
    return gaussians.scaling_activation(gaussians._scaling[idx] + dscaling)


def rotation_for_idx(gaussians, idx: torch.Tensor, features: Optional[torch.Tensor]) -> torch.Tensor:
    if not bool(gaussians.is_gsparam_bs):
        return gaussians.rotation_activation(gaussians._rotation[idx])
    if features is None:
        features = gaussian_feature_weight(gaussians, idx)
    drot = torch.einsum("nc,ncl->nl", features, gaussians.rotation_bs[idx])
    return gaussians.rotation_activation(gaussians._rotation[idx] + drot)


def dxyz_for_idx(gaussians, idx: torch.Tensor) -> torch.Tensor:
    dxyz_vt = gaussians.get_dxyz_vt
    nbr = gaussians.nbr_gs[idx]
    invdist = gaussians.nbr_gs_invdist[idx]
    return torch.sum(invdist[..., None] * dxyz_vt[nbr], dim=1) / torch.sum(invdist, dim=-1)[..., None]


def gweights_for_idx(gaussians, idx: torch.Tensor) -> torch.Tensor:
    g = gaussians.get_rigid_transform[1]
    weights = gaussians.get_weights[idx]
    return torch.einsum("vp,pij->vij", weights, g)


def xyz_for_idx(gaussians, idx: torch.Tensor, gweights: torch.Tensor) -> torch.Tensor:
    cano = gaussians._xyz[idx] + dxyz_for_idx(gaussians, idx) + torch.tanh(gaussians.xyz_offset[idx]) * 0.008
    xyz = torch.einsum("vij,vj->vi", gweights, F.pad(cano, (0, 1), value=1.0))[:, :3]
    if gaussians.Rh is not None:
        xyz = torch.einsum("ij,vj->vi", gaussians.Rh, xyz)
    return xyz + gaussians.Th


def covariance_for_idx(project, gaussians, idx: torch.Tensor, features: Optional[torch.Tensor], gweights: torch.Tensor, scaling_modifier: float = 1.0) -> torch.Tensor:
    rots = gweights[:, :3, :3].contiguous()
    covs = project["quat_scale_to_covar_preci"](
        quats=rotation_for_idx(gaussians, idx, features),
        scales=scaling_for_idx(gaussians, idx, features) * scaling_modifier,
        compute_preci=False,
    )[0]
    if gaussians.Rh is not None:
        rots = gaussians.Rh @ rots
    return rots @ covs @ rots.transpose(-1, -2)


def color_for_idx(project, gaussians, idx: torch.Tensor, xyz: torch.Tensor, features: Optional[torch.Tensor], gweights: torch.Tensor, cam_pos: torch.Tensor) -> torch.Tensor:
    sh = sh_for_idx(gaussians, idx, features)
    if gaussians.sh_degree == 0:
        c0 = 0.28209479177387814
        return torch.clamp_min(sh[:, 0, :] * c0 + 0.5, 0.0)
    if gaussians.sh_degree > 0:
        rots = gweights[:, :3, :3]
        dirs = F.normalize(cam_pos - xyz, dim=-1)
        dirs = torch.einsum("nij,nj->ni", rots.transpose(-1, -2), dirs)
    else:
        dirs = torch.ones_like(xyz)
    color = project["spherical_harmonics"](gaussians.sh_degree, dirs, sh)
    return torch.clamp_min(color + 0.5, 0.0)


def project_points(cam: Dict, xyz: torch.Tensor) -> Tuple[torch.Tensor, torch.Tensor, torch.Tensor]:
    ones = torch.ones((xyz.shape[0], 1), dtype=xyz.dtype, device=xyz.device)
    hom = torch.cat([xyz, ones], dim=1)
    cam_xyz = torch.einsum("ij,nj->ni", cam["w2c"], hom)[:, :3]
    z = cam_xyz[:, 2]
    k = cam["K"]
    u = k[0, 0] * cam_xyz[:, 0] / z + k[0, 2]
    v = k[1, 1] * cam_xyz[:, 1] / z + k[1, 2]
    return u, v, z


def view_mask(cam: Dict, xyz: torch.Tensor, margin: float) -> torch.Tensor:
    u, v, z = project_points(cam, xyz)
    width = float(cam["width"])
    height = float(cam["height"])
    return (z > 0.1) & (u >= -margin) & (u < width + margin) & (v >= -margin) & (v < height + margin)


def approximate_radius(cam: Dict, xyz: torch.Tensor, scaling: torch.Tensor) -> torch.Tensor:
    _, _, z = project_points(cam, xyz)
    focal = torch.maximum(cam["K"][0, 0], cam["K"][1, 1])
    max_scale = scaling.max(dim=1).values
    return torch.clamp(focal * max_scale / torch.clamp(z, min=1e-4), min=0.0)


def apply_contribution_mask(
    idx: torch.Tensor,
    opacity: torch.Tensor,
    radius: torch.Tensor,
    opacity_threshold: Optional[float],
    score_quantile: float,
) -> torch.Tensor:
    if idx.numel() == 0:
        return torch.zeros_like(idx, dtype=torch.bool)
    keep = torch.ones((idx.numel(),), dtype=torch.bool, device=idx.device)
    if opacity_threshold is not None:
        keep &= opacity >= float(opacity_threshold)
    if score_quantile > 0 and idx.numel() > 4:
        score = opacity * radius.square()
        threshold = torch.quantile(score.detach().float(), float(score_quantile))
        keep &= score >= threshold
    return keep


@torch.no_grad()
def render_sparse(project, gaussians, cam: Dict, background: torch.Tensor, variant: Variant) -> Tuple[torch.Tensor, Dict]:
    device = gaussians._xyz.device
    all_idx = torch.arange(gaussians._xyz.shape[0], device=device)
    total = int(all_idx.numel())
    stats = {
        "num_total": total,
        "num_after_early_opacity": total,
        "num_after_view": total,
        "num_final": total,
        "opacity_threshold": variant.opacity_threshold,
        "score_quantile": variant.score_quantile,
        "early_opacity_quantile": variant.early_opacity_quantile,
        "view_margin": variant.view_margin,
    }

    if variant.family == "baseline":
        idx = all_idx
        features = gaussian_feature_weight(gaussians, idx) if bool(gaussians.is_gsparam_bs) else None
        gweights = gweights_for_idx(gaussians, idx)
        xyz = xyz_for_idx(gaussians, idx, gweights)
    elif variant.early_opacity:
        features_all = gaussian_feature_weight(gaussians, all_idx) if bool(gaussians.is_gsparam_bs) else None
        opacity_all = opacity_for_idx(gaussians, all_idx, features_all)
        threshold = float(variant.opacity_threshold or 0.0)
        if variant.early_opacity_quantile > 0 and opacity_all.numel() > 4:
            threshold = max(threshold, float(torch.quantile(opacity_all.detach().float(), float(variant.early_opacity_quantile)).cpu()))
        stats["early_opacity_effective_threshold"] = threshold
        early_keep = opacity_all >= threshold
        idx = all_idx[early_keep]
        stats["num_after_early_opacity"] = int(idx.numel())
        features = features_all[early_keep] if features_all is not None else None
        gweights = gweights_for_idx(gaussians, idx)
        xyz = xyz_for_idx(gaussians, idx, gweights)
        keep_view = view_mask(cam, xyz, float(variant.view_margin or 0.0))
        idx = idx[keep_view]
        xyz = xyz[keep_view]
        gweights = gweights[keep_view]
        features = features[keep_view] if features is not None else None
        stats["num_after_view"] = int(idx.numel())
    else:
        idx = all_idx
        # Conventional path intentionally computes full LBS before view culling.
        gweights_all = gweights_for_idx(gaussians, idx)
        xyz_all = xyz_for_idx(gaussians, idx, gweights_all)
        keep_view = view_mask(cam, xyz_all, float(variant.view_margin or 0.0))
        idx = all_idx[keep_view]
        xyz = xyz_all[keep_view]
        gweights = gweights_all[keep_view]
        features = gaussian_feature_weight(gaussians, idx) if bool(gaussians.is_gsparam_bs) else None
        stats["num_after_view"] = int(idx.numel())

    if idx.numel() == 0:
        height, width = int(cam["height"]), int(cam["width"])
        return background.reshape(1, 1, 3).expand(height, width, 3).clone(), stats

    opacity = opacity_for_idx(gaussians, idx, features)
    scaling = scaling_for_idx(gaussians, idx, features)
    radius = approximate_radius(cam, xyz, scaling)
    if variant.family != "baseline":
        keep_contrib = apply_contribution_mask(idx, opacity, radius, variant.opacity_threshold, variant.score_quantile)
        idx = idx[keep_contrib]
        xyz = xyz[keep_contrib]
        gweights = gweights[keep_contrib]
        features = features[keep_contrib] if features is not None else None
        opacity = opacity[keep_contrib]
        scaling = scaling[keep_contrib]
        radius = radius[keep_contrib]
    stats["num_final"] = int(idx.numel())
    stats["avg_radius"] = float(radius.mean().detach().cpu()) if radius.numel() else 0.0
    stats["avg_opacity"] = float(opacity.mean().detach().cpu()) if opacity.numel() else 0.0

    if idx.numel() == 0:
        height, width = int(cam["height"]), int(cam["width"])
        return background.reshape(1, 1, 3).expand(height, width, 3).clone(), stats

    cam_pos = torch.linalg.inv_ex(cam["w2c"])[0][:3, 3]
    color = color_for_idx(project, gaussians, idx, xyz, features, gweights, cam_pos)
    covars = covariance_for_idx(project, gaussians, idx, features, gweights)
    image, alpha, info = project["rasterization"](
        means=xyz,
        quats=None,
        scales=None,
        opacities=opacity,
        colors=color,
        viewmats=cam["w2c"][None],
        Ks=cam["K"][None],
        width=cam["width"],
        height=cam["height"],
        packed=False,
        near_plane=0.1,
        backgrounds=background[None],
        covars=covars,
    )
    return image[0], stats


def summarize(rows: List[Dict]) -> List[Dict]:
    out = []
    variants = sorted({r["variant"] for r in rows})
    for name in variants:
        subset = [r for r in rows if r["variant"] == name]
        if not subset:
            continue
        def mean(key: str) -> float:
            vals = [float(r[key]) for r in subset if r.get(key) not in (None, "")]
            return float(np.mean(vals)) if vals else float("nan")
        out.append(
            {
                "variant": name,
                "frames": len(subset),
                "psnr_gt": mean("psnr_gt"),
                "ssim_gt": mean("ssim_gt"),
                "psnr_vs_baseline": mean("psnr_vs_baseline"),
                "ssim_vs_baseline": mean("ssim_vs_baseline"),
                "render_ms": mean("render_ms"),
                "fps": 1000.0 / mean("render_ms") if mean("render_ms") > 0 else float("nan"),
                "num_total": mean("num_total"),
                "num_after_early_opacity": mean("num_after_early_opacity"),
                "num_after_view": mean("num_after_view"),
                "num_final": mean("num_final"),
                "sparsity_total_pct": 100.0 * (1.0 - mean("num_final") / max(mean("num_total"), 1.0)),
                "avg_opacity": mean("avg_opacity"),
                "avg_radius": mean("avg_radius"),
            }
        )
    return out


def write_report(path: Path, summary: List[Dict], args: argparse.Namespace) -> None:
    ensure_dir(path.parent)
    lines = [
        "# 稀疏渲染实验报告",
        "",
        f"- checkpoint: `{args.model_dir}`",
        f"- config: `{args.config}`",
        f"- frames: `{args.frames}`",
        f"- data_dir: `{args.data_dir}`",
        "",
        "## 汇总结果",
        "",
        "| variant | frames | PSNR(gt) | SSIM(gt) | PSNR(vs baseline) | final active | sparsity | render ms | FPS |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]
    for row in summary:
        lines.append(
            "| {variant} | {frames} | {psnr_gt:.4f} | {ssim_gt:.6f} | {psnr_vs_baseline:.4f} | {num_final:.1f} | {sparsity_total_pct:.2f}% | {render_ms:.3f} | {fps:.2f} |".format(
                **row
            )
        )
    lines.extend(
        [
            "",
            "## 说明",
            "",
            "- conventional_* 表示常规后置筛选：先全量 LBS，再做视角和贡献筛选。",
            "- early_opacity_* 表示前置透明度筛选：先计算 opacity mask，再只对保留点执行后续几何和渲染路径。",
            "- 本脚本为新增实验脚本，不修改原始项目源码。",
        ]
    )
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


@torch.no_grad()
def run(args: argparse.Namespace) -> None:
    repo_dir = Path(args.repo_dir)
    experiment_dir = ensure_dir(Path(args.experiment_dir))
    results_dir = ensure_dir(experiment_dir / "results")
    figures_dir = ensure_dir(experiment_dir / "figures")
    renders_dir = ensure_dir(experiment_dir / "renders")
    logs_dir = ensure_dir(experiment_dir / "logs")
    project = load_project(repo_dir)

    torch.backends.cuda.matmul.allow_tf32 = True
    project["init_smpl_pose"]()
    cfg = project["OmegaConf"].load(args.config)
    cfg.data_dir = args.data_dir
    cfg.model_dir = args.model_dir
    cfg.test.num_frame = int(args.frames)
    cfg.test.cam_ids = [int(args.cam_id)]
    copy_source_files(Path(args.model_dir), experiment_dir)
    shutil.copy2(Path(__file__), experiment_dir / "run_sparse_experiment.py")
    if Path(args.config).exists():
        shutil.copy2(Path(args.config), experiment_dir / "config_sparse_eval.yaml")

    gaussians = project["load_model"](args.model_dir)
    gaussians.is_test = bool(args.use_test_pca)
    if gaussians.is_test:
        gaussians.prepare_test()
    total_gaussians = int(gaussians._xyz.shape[0])
    print(f"Loaded gaussians: {total_gaussians}")
    background = torch.as_tensor(np.array(cfg.background)).float().cuda()

    frame_ids = np.arange(
        cfg.test.begin_ith_frame,
        cfg.test.begin_ith_frame + cfg.test.frame_interval * cfg.test.num_frame,
        cfg.test.frame_interval,
    ).tolist()
    DatasetType = project["get_dataset_type"](args.data_dir)
    testset = DatasetType(
        datadir=args.data_dir,
        frame_ids=frame_ids,
        cam_ids=[int(args.cam_id)],
        background=np.array(cfg.background),
        image_scaling=cfg.test.image_scaling,
    )
    loader = project["DataLoader"](testset, batch_size=1, shuffle=False, num_workers=0, pin_memory=True)

    per_frame: List[Dict] = []
    variant_images_for_figure: Dict[str, np.ndarray] = {}

    for frame_index, cam_raw in enumerate(loader):
        if frame_index >= int(args.frames):
            break
        cam = project["data_to_cam"](cam_raw, non_blocking=False)
        frame_id = int(cam["frame_id"])
        gaussians.smpl_poses = cam["pose"]
        gaussians.Th, gaussians.Rh = cam["Th"], cam["Rh"]
        image_gt = cam["image"]
        image_gt[~cam["mask"]] = background

        baseline_image: Optional[torch.Tensor] = None
        for variant in VARIANTS:
            torch.cuda.synchronize()
            t0 = time.perf_counter()
            image, stats = render_sparse(project, gaussians, cam, background, variant)
            torch.cuda.synchronize()
            render_ms = (time.perf_counter() - t0) * 1000.0
            image = torch.clamp(image, 0.0, 1.0)
            if variant.name == "baseline":
                baseline_image = image.detach()
            assert baseline_image is not None

            row = {
                "frame_index": frame_index,
                "frame_id": frame_id,
                "variant": variant.name,
                "family": variant.family,
                "render_ms": render_ms,
                "psnr_gt": psnr_torch(image, image_gt),
                "ssim_gt": ssim_torch(image, image_gt),
                "psnr_vs_baseline": psnr_torch(image, baseline_image),
                "ssim_vs_baseline": ssim_torch(image, baseline_image),
            }
            row.update(stats)
            row["sparsity_total_pct"] = 100.0 * (1.0 - float(row["num_final"]) / max(float(row["num_total"]), 1.0))
            per_frame.append(row)

            out_dir = ensure_dir(renders_dir / variant.name / "result")
            if frame_index in set(args.save_frames):
                import imageio.v3 as iio

                png = image_to_uint8(image)
                iio.imwrite(out_dir / f"{frame_id:08d}.png", png)
                variant_images_for_figure[f"{variant.name}:{frame_id}"] = png

        if frame_index in set(args.save_frames):
            import imageio.v3 as iio

            gt_png = image_to_uint8(image_gt)
            iio.imwrite(ensure_dir(renders_dir / "gt") / f"{frame_id:08d}.png", gt_png)

        if (frame_index + 1) % 5 == 0 or frame_index == 0:
            print(f"Processed {frame_index + 1}/{args.frames} frames")

    summary = summarize(per_frame)
    write_csv(results_dir / "sparse_per_frame_metrics.csv", per_frame)
    write_csv(results_dir / "sparse_summary_metrics.csv", summary)
    save_json(results_dir / "sparse_summary_metrics.json", summary)
    write_report(experiment_dir / "稀疏实验报告-120k.md", summary, args)
    print("Wrote", results_dir / "sparse_summary_metrics.csv")
    print("Wrote", experiment_dir / "稀疏实验报告-120k.md")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo_dir", default="/root/autodl-tmp/mmlphuman")
    parser.add_argument("--experiment_dir", default="/root/autodl-tmp/mmlphuman/sparse_experiment")
    parser.add_argument("--config", default="/root/autodl-tmp/mmlphuman/codebook_experiment/config_codebook_eval.yaml")
    parser.add_argument("--model_dir", default="/root/autodl-tmp/models/avrex_lbn1_full")
    parser.add_argument("--data_dir", default="/root/autodl-tmp/avatarrex_lbn1")
    parser.add_argument("--frames", type=int, default=80)
    parser.add_argument("--cam_id", type=int, default=1)
    parser.add_argument("--use_test_pca", action="store_true")
    parser.add_argument("--save_frames", type=int, nargs="*", default=[0, 20, 40, 60])
    return parser.parse_args()


if __name__ == "__main__":
    run(parse_args())

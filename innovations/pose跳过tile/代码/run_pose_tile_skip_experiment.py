"""Pose-conditioned tile skip experiment for Gaussian avatar rendering.

This script is intentionally standalone. It does not modify the original
MMLPHuman source tree. It evaluates whether pose/camera-derived SMPL-X
projections can produce a conservative active-tile mask before Gaussian
rasterization.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import math
import os
import platform
import shutil
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Sequence, Tuple

import cv2
import imageio.v3 as iio
import numpy as np
import torch


@dataclass(frozen=True)
class SplitSpec:
    name: str
    start: int
    end: int
    cameras: Tuple[int, ...]
    purpose: str


DEFAULT_SPLITS = [
    SplitSpec("train_fit_sanity", 0, 79, (0,), "sanity only, not a final conclusion"),
    SplitSpec("validation", 900, 979, (0,), "model selection only"),
    SplitSpec("main_test", 1680, 1759, (0,), "final core result"),
    SplitSpec("stress_motion", 2320, 2399, (0,), "held-out later motion stress test"),
]


LIMB_EDGES = [
    (0, 1), (0, 2), (0, 3),
    (1, 4), (4, 7), (7, 10),
    (2, 5), (5, 8), (8, 11),
    (3, 6), (6, 9), (9, 12), (12, 15),
    (9, 13), (13, 16), (16, 18), (18, 20),
    (9, 14), (14, 17), (17, 19), (19, 21),
]


def ensure_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    return path


def write_json(path: Path, data) -> None:
    ensure_dir(path.parent)
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")


def write_csv(path: Path, rows: List[Dict]) -> None:
    ensure_dir(path.parent)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    cols: List[str] = []
    for row in rows:
        for key in row:
            if key not in cols:
                cols.append(key)
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=cols)
        writer.writeheader()
        writer.writerows(rows)


def file_sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def load_calibration(data_dir: Path, cam_id: int) -> Dict:
    path = data_dir / "calibration.json"
    data = json.loads(path.read_text(encoding="utf-8"))
    key = f"cam{cam_id:02d}"
    cam = data[key]
    k = np.asarray(cam["K"], dtype=np.float32).reshape(3, 3)
    r = np.asarray(cam["R"], dtype=np.float32).reshape(3, 3)
    t = np.asarray(cam["T"], dtype=np.float32)
    w2c = np.eye(4, dtype=np.float32)
    w2c[:3, :3] = r
    w2c[:3, 3] = t
    return {"K": k, "w2c": w2c, "name": key}


def image_mask_paths(data_dir: Path, cam_id: int, frame_id: int) -> Tuple[Path, Path]:
    cam = f"cam{cam_id:02d}"
    img = data_dir / "images" / cam / f"{frame_id:08d}.jpg"
    msk = data_dir / "masks" / cam / f"{frame_id:08d}.jpg"
    return img, msk


def load_foreground_mask(path: Path) -> np.ndarray:
    mask = iio.imread(path)
    if mask.ndim == 3:
        mask = mask[..., 0]
    return mask > 128


def mask_to_tiles(mask: np.ndarray, tile_size: int, min_fg_pixels: int = 1) -> np.ndarray:
    h, w = mask.shape
    th = int(math.ceil(h / tile_size))
    tw = int(math.ceil(w / tile_size))
    out = np.zeros((th, tw), dtype=bool)
    for ty in range(th):
        y0, y1 = ty * tile_size, min((ty + 1) * tile_size, h)
        for tx in range(tw):
            x0, x1 = tx * tile_size, min((tx + 1) * tile_size, w)
            out[ty, tx] = int(mask[y0:y1, x0:x1].sum()) >= min_fg_pixels
    return out


def dilate_tiles(mask: np.ndarray, dilation: int) -> np.ndarray:
    if dilation <= 0:
        return mask.copy()
    kernel = np.ones((2 * dilation + 1, 2 * dilation + 1), dtype=np.uint8)
    return cv2.dilate(mask.astype(np.uint8), kernel, iterations=1).astype(bool)


def bounds_to_tile_mask(
    bounds: Tuple[float, float, float, float],
    image_hw: Tuple[int, int],
    tile_size: int,
) -> np.ndarray:
    h, w = image_hw
    th = int(math.ceil(h / tile_size))
    tw = int(math.ceil(w / tile_size))
    x0, y0, x1, y1 = bounds
    tx0 = max(0, int(math.floor(x0 / tile_size)))
    ty0 = max(0, int(math.floor(y0 / tile_size)))
    tx1 = min(tw - 1, int(math.floor(x1 / tile_size)))
    ty1 = min(th - 1, int(math.floor(y1 / tile_size)))
    out = np.zeros((th, tw), dtype=bool)
    if tx1 >= tx0 and ty1 >= ty0:
        out[ty0 : ty1 + 1, tx0 : tx1 + 1] = True
    return out


def project_points(points: np.ndarray, k: np.ndarray, w2c: np.ndarray) -> Tuple[np.ndarray, np.ndarray]:
    ones = np.ones((points.shape[0], 1), dtype=np.float32)
    hom = np.concatenate([points.astype(np.float32), ones], axis=1)
    cam = (w2c @ hom.T).T[:, :3]
    z = cam[:, 2]
    valid = z > 1e-4
    uv = np.zeros((points.shape[0], 2), dtype=np.float32)
    uv[:, 0] = k[0, 0] * cam[:, 0] / np.maximum(z, 1e-4) + k[0, 2]
    uv[:, 1] = k[1, 1] * cam[:, 1] / np.maximum(z, 1e-4) + k[1, 2]
    return uv, valid


def points_bbox_tile_mask(
    points: np.ndarray,
    cam: Dict,
    image_hw: Tuple[int, int],
    tile_size: int,
    pixel_margin: float,
) -> np.ndarray:
    h, w = image_hw
    uv, valid = project_points(points, cam["K"], cam["w2c"])
    uv = uv[valid]
    if uv.size == 0:
        th = int(math.ceil(h / tile_size))
        tw = int(math.ceil(w / tile_size))
        return np.zeros((th, tw), dtype=bool)
    x0 = float(np.clip(uv[:, 0].min() - pixel_margin, 0, w - 1))
    x1 = float(np.clip(uv[:, 0].max() + pixel_margin, 0, w - 1))
    y0 = float(np.clip(uv[:, 1].min() - pixel_margin, 0, h - 1))
    y1 = float(np.clip(uv[:, 1].max() + pixel_margin, 0, h - 1))
    return bounds_to_tile_mask((x0, y0, x1, y1), image_hw, tile_size)


def draw_line_tile_mask(
    uv: np.ndarray,
    valid: np.ndarray,
    edges: Sequence[Tuple[int, int]],
    image_hw: Tuple[int, int],
    tile_size: int,
    radius_px: int,
) -> np.ndarray:
    h, w = image_hw
    th = int(math.ceil(h / tile_size))
    tw = int(math.ceil(w / tile_size))
    canvas = np.zeros((h, w), dtype=np.uint8)
    for a, b in edges:
        if a >= len(uv) or b >= len(uv) or not (valid[a] and valid[b]):
            continue
        p0 = tuple(np.round(uv[a]).astype(int).tolist())
        p1 = tuple(np.round(uv[b]).astype(int).tolist())
        cv2.line(canvas, p0, p1, 255, thickness=max(1, radius_px * 2), lineType=cv2.LINE_AA)
    if radius_px > 0:
        kernel = np.ones((2 * radius_px + 1, 2 * radius_px + 1), dtype=np.uint8)
        canvas = cv2.dilate(canvas, kernel, iterations=1)
    mask = np.zeros((th, tw), dtype=bool)
    for ty in range(th):
        y0, y1 = ty * tile_size, min((ty + 1) * tile_size, h)
        for tx in range(tw):
            x0, x1 = tx * tile_size, min((tx + 1) * tile_size, w)
            mask[ty, tx] = canvas[y0:y1, x0:x1].any()
    return mask


class SmplProjector:
    def __init__(self, smpl_model_path: Path, device: str):
        import smplx

        self.device = torch.device(device)
        self.model = smplx.SMPLX(
            model_path=str(smpl_model_path),
            use_pca=False,
            num_pca_comps=45,
            flat_hand_mean=True,
            batch_size=1,
        ).to(self.device)
        self.model.eval()

    @torch.no_grad()
    def frame_geometry(self, smpl_data: Dict[str, np.ndarray], frame_id: int) -> Tuple[np.ndarray, np.ndarray]:
        betas = torch.as_tensor(smpl_data["betas"][0], dtype=torch.float32, device=self.device)[None]
        global_orient = torch.as_tensor(smpl_data["global_orient"][frame_id], dtype=torch.float32, device=self.device)[None]
        body_pose = torch.as_tensor(smpl_data["body_pose"][frame_id], dtype=torch.float32, device=self.device)[None]
        left_hand_pose = torch.as_tensor(smpl_data["left_hand_pose"][frame_id], dtype=torch.float32, device=self.device)[None]
        right_hand_pose = torch.as_tensor(smpl_data["right_hand_pose"][frame_id], dtype=torch.float32, device=self.device)[None]
        transl = torch.as_tensor(smpl_data["transl"][frame_id], dtype=torch.float32, device=self.device)[None]
        out = self.model(
            betas=betas,
            global_orient=global_orient,
            body_pose=body_pose,
            left_hand_pose=left_hand_pose,
            right_hand_pose=right_hand_pose,
            transl=transl,
            return_verts=True,
        )
        verts = out.vertices[0].detach().cpu().numpy().astype(np.float32)
        joints = out.joints[0].detach().cpu().numpy().astype(np.float32)
        return verts, joints


def method_masks(
    gt_tiles: np.ndarray,
    verts: np.ndarray,
    joints: np.ndarray,
    cam: Dict,
    image_hw: Tuple[int, int],
    tile_size: int,
    dilation: int,
    radius_px: int,
) -> Dict[str, np.ndarray]:
    h, w = image_hw
    gt_bbox = tiles_to_bbox(gt_tiles, tile_size, image_hw)
    whole_body = points_bbox_tile_mask(verts, cam, image_hw, tile_size, pixel_margin=tile_size)
    joints_bbox = points_bbox_tile_mask(joints[:22], cam, image_hw, tile_size, pixel_margin=3 * tile_size)
    uv, valid = project_points(joints[:22], cam["K"], cam["w2c"])
    capsule = draw_line_tile_mask(uv, valid, LIMB_EDGES, image_hw, tile_size, radius_px=radius_px)
    masks = {
        "all_tiles": np.ones_like(gt_tiles, dtype=bool),
        "gt_bbox_oracle": bounds_to_tile_mask(gt_bbox, image_hw, tile_size),
        "smpl_mesh_bbox": whole_body,
        "joint_bbox": joints_bbox,
        "pose_joint_capsule": capsule,
    }
    for key in list(masks):
        masks[key] = dilate_tiles(masks[key], dilation)
        if masks[key].shape != gt_tiles.shape:
            masks[key] = np.resize(masks[key], gt_tiles.shape).astype(bool)
    return masks


def tiles_to_bbox(tile_mask: np.ndarray, tile_size: int, image_hw: Tuple[int, int]) -> Tuple[float, float, float, float]:
    h, w = image_hw
    ys, xs = np.where(tile_mask)
    if len(xs) == 0:
        return 0.0, 0.0, -1.0, -1.0
    x0 = float(xs.min() * tile_size)
    y0 = float(ys.min() * tile_size)
    x1 = float(min((xs.max() + 1) * tile_size - 1, w - 1))
    y1 = float(min((ys.max() + 1) * tile_size - 1, h - 1))
    return x0, y0, x1, y1


def compute_metrics(gt: np.ndarray, pred: np.ndarray) -> Dict[str, float]:
    gt = gt.astype(bool)
    pred = pred.astype(bool)
    tp = int(np.logical_and(gt, pred).sum())
    fp = int(np.logical_and(~gt, pred).sum())
    fn = int(np.logical_and(gt, ~pred).sum())
    tn = int(np.logical_and(~gt, ~pred).sum())
    total = int(gt.size)
    gt_active = int(gt.sum())
    pred_active = int(pred.sum())
    recall = tp / gt_active if gt_active else 1.0
    precision = tp / pred_active if pred_active else 1.0
    return {
        "tiles_total": total,
        "gt_active_tiles": gt_active,
        "pred_active_tiles": pred_active,
        "tp_tiles": tp,
        "fp_tiles": fp,
        "fn_tiles": fn,
        "tn_tiles": tn,
        "recall": recall,
        "precision": precision,
        "active_tile_ratio": pred_active / total if total else 0.0,
        "skip_tile_ratio": 1.0 - pred_active / total if total else 0.0,
        "fn_frame": 1 if fn > 0 else 0,
        "mask_bytes_bitpacked": int(math.ceil(total / 8)),
    }


def summarize(rows: List[Dict]) -> List[Dict]:
    out = []
    groups = sorted({(r["split"], r["method"], r["tile_size"], r["dilation"], r["radius_px"]) for r in rows})
    for split, method, tile_size, dilation, radius_px in groups:
        sub = [r for r in rows if (r["split"], r["method"], r["tile_size"], r["dilation"], r["radius_px"]) == (split, method, tile_size, dilation, radius_px)]
        def vals(key: str) -> np.ndarray:
            return np.asarray([float(r[key]) for r in sub], dtype=np.float64)
        def stat(key: str, fn=np.mean) -> float:
            v = vals(key)
            return float(fn(v)) if len(v) else float("nan")
        row = {
            "split": split,
            "method": method,
            "tile_size": tile_size,
            "dilation": dilation,
            "radius_px": radius_px,
            "frames": len(sub),
            "recall_mean": stat("recall"),
            "recall_min": stat("recall", np.min),
            "precision_mean": stat("precision"),
            "fn_frame_rate": stat("fn_frame"),
            "fn_tiles_mean": stat("fn_tiles"),
            "fn_tiles_p95": stat("fn_tiles", lambda x: np.percentile(x, 95)),
            "fn_tiles_max": stat("fn_tiles", np.max),
            "active_tile_ratio_mean": stat("active_tile_ratio"),
            "active_tile_ratio_p95": stat("active_tile_ratio", lambda x: np.percentile(x, 95)),
            "skip_tile_ratio_mean": stat("skip_tile_ratio"),
            "mask_bytes_bitpacked": stat("mask_bytes_bitpacked"),
        }
        out.append(row)
    return out


def select_final_config(summary: List[Dict]) -> Dict:
    candidates = [
        r for r in summary
        if r["split"] == "validation" and r["method"] in {"smpl_mesh_bbox", "joint_bbox", "pose_joint_capsule"}
    ]
    valid = [
        r for r in candidates
        if r["recall_mean"] >= 0.999 and r["fn_frame_rate"] <= 0.01 and r["fn_tiles_p95"] <= 1.0
    ]
    pool = valid if valid else candidates
    if not pool:
        raise RuntimeError("No validation candidates available")
    chosen = sorted(
        pool,
        key=lambda r: (
            -r["recall_mean"] if not valid else r["active_tile_ratio_mean"],
            r["fn_frame_rate"],
            r["active_tile_ratio_mean"],
        ),
    )[0]
    chosen = dict(chosen)
    chosen["selection_pool"] = "deployment_safe" if valid else "best_available_not_deployment_safe"
    return chosen


def overlay_tiles(
    image_path: Path,
    gt: np.ndarray,
    pred: np.ndarray,
    tile_size: int,
    out_path: Path,
) -> None:
    img = iio.imread(image_path)[..., :3].copy()
    if img.dtype != np.uint8:
        img = np.clip(img, 0, 255).astype(np.uint8)
    overlay = img.copy()
    fn = np.logical_and(gt, ~pred)
    fp = np.logical_and(~gt, pred)
    tp = np.logical_and(gt, pred)
    for mask, color in [(tp, (0, 180, 0)), (fp, (255, 210, 0)), (fn, (255, 0, 0))]:
        ys, xs = np.where(mask)
        for ty, tx in zip(ys, xs):
            y0, y1 = ty * tile_size, min((ty + 1) * tile_size, img.shape[0])
            x0, x1 = tx * tile_size, min((tx + 1) * tile_size, img.shape[1])
            overlay[y0:y1, x0:x1] = (0.55 * overlay[y0:y1, x0:x1] + 0.45 * np.asarray(color)).astype(np.uint8)
    for ty in range(gt.shape[0] + 1):
        y = min(ty * tile_size, img.shape[0] - 1)
        overlay[y:y+1, :] = 160
    for tx in range(gt.shape[1] + 1):
        x = min(tx * tile_size, img.shape[1] - 1)
        overlay[:, x:x+1] = 160
    ensure_dir(out_path.parent)
    iio.imwrite(out_path, overlay)


def sample_manifest(data_dir: Path, splits: Sequence[SplitSpec]) -> List[Dict]:
    rows = []
    for split in splits:
        for frame_id in range(split.start, split.end + 1):
            for cam_id in split.cameras:
                img, msk = image_mask_paths(data_dir, cam_id, frame_id)
                if img.exists() and msk.exists():
                    rows.append({
                        "sample_id": f"subject02:{frame_id}:{cam_id}",
                        "subject": "subject02_white_jacket",
                        "split": split.name,
                        "frame_id": frame_id,
                        "cam_id": cam_id,
                        "image_path": str(img),
                        "mask_path": str(msk),
                    })
    return rows


def check_leakage(manifest: List[Dict], splits: Sequence[SplitSpec]) -> Dict:
    by_split: Dict[str, set] = {}
    for row in manifest:
        by_split.setdefault(row["split"], set()).add(row["sample_id"])
    overlaps = {}
    names = sorted(by_split)
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            inter = sorted(by_split[a] & by_split[b])
            overlaps[f"{a}__{b}"] = inter[:10]
    return {
        "sample_count": len(manifest),
        "split_counts": {k: len(v) for k, v in by_split.items()},
        "overlaps_first10": overlaps,
        "pass": all(len(v) == 0 for v in overlaps.values()),
        "note": "Only cam00 is available for this white-jacket checkpoint; held-out camera stress is not claimed.",
    }


def write_report(out_dir: Path, final_config: Dict, summary: List[Dict], leakage: Dict, args: argparse.Namespace) -> None:
    def rows_for(split: str, methods: Optional[set] = None) -> List[Dict]:
        rows = [r for r in summary if r["split"] == split and (methods is None or r["method"] in methods)]
        return sorted(rows, key=lambda r: (r["method"], r["tile_size"], r["dilation"], r["radius_px"]))

    lines = [
        "# Pose 跳过 Tile 实验报告（White Jacket Man, 120k）",
        "",
        "## 1. 研究边界",
        "",
        "本实验验证的是 pose/camera 条件下生成 coarse active tile mask 的局部模块可行性。它不证明真实硬件端到端加速，也不证明外部 Gaussian renderer 已经使用该 mask。",
        "",
        "## 2. 数据与模型",
        "",
        f"- data_dir: `{args.data_dir}`",
        f"- checkpoint: `{args.model_dir}/chkpnt120000.pth`",
        f"- tile candidates: `{args.tile_sizes}`",
        f"- dilation candidates: `{args.dilations}`",
        f"- radius candidates: `{args.radius_px}`",
        "- available camera: cam00 only; held-out camera stress is not available for this checkpoint.",
        "",
        "## 3. 防泄漏检查",
        "",
        f"- pass: `{leakage['pass']}`",
        f"- split counts: `{leakage['split_counts']}`",
        "",
        "## 4. Final Config",
        "",
        "```json",
        json.dumps(final_config, ensure_ascii=False, indent=2),
        "```",
        "",
        "## 5. Summary Metrics",
        "",
        "| split | method | tile | dilation | radius | frames | recall mean | recall min | FN frame rate | FN p95 | FN max | active ratio | skip ratio |",
        "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]
    selected_methods = {"all_tiles", "gt_bbox_oracle", final_config["method"]}
    for split in ["train_fit_sanity", "validation", "main_test", "stress_motion"]:
        for r in rows_for(split, selected_methods):
            if r["method"] == final_config["method"] and (
                int(r["tile_size"]) != int(final_config["tile_size"]) or
                int(r["dilation"]) != int(final_config["dilation"]) or
                int(r["radius_px"]) != int(final_config["radius_px"])
            ):
                continue
            lines.append(
                "| {split} | {method} | {tile_size} | {dilation} | {radius_px} | {frames} | {recall_mean:.6f} | {recall_min:.6f} | {fn_frame_rate:.4f} | {fn_tiles_p95:.2f} | {fn_tiles_max:.0f} | {active_tile_ratio_mean:.4f} | {skip_tile_ratio_mean:.4f} |".format(**r)
            )
    lines.extend([
        "",
        "## 6. 可信结论",
        "",
        "- 本实验可以报告 tile mask 的理论 skip 潜力、mask 数据量和漏检风险。",
        "- 本实验不能报告真实硬件 FPS 提升；真实 renderer/kernel 未在本实验中改造。",
        "- 如果 main/stress 中出现 non-zero FN，需要将该设置标记为不可直接作为安全 skip mask，只能作为调度提示或继续增大保守边界。",
        "",
        "## 7. 主要风险",
        "",
        "- white jacket checkpoint 只有 cam00，无法验证 held-out camera。",
        "- SMPL-X mesh/capsule 是人体近似，宽松衣服和边缘 mask 可能漏检。",
        "- dilation 会提高 recall，但降低 skip ratio。",
        "- GT mask 标签自身存在边缘噪声。",
        "",
        "## 8. 产物",
        "",
        "- `results/per_frame_metrics.csv`",
        "- `results/summary_metrics.csv`",
        "- `configs/final_config.json`",
        "- `figures/*overlay*.png`：绿色为 TP tile，黄色为 FP tile，红色为 FN tile。",
        "",
    ])
    ensure_dir(out_dir / "reports")
    (out_dir / "实验报告-pose跳过tile-white-jacket-120k.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    (out_dir / "reports" / "final_report.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser()
    p.add_argument("--repo_dir", default="/root/autodl-tmp/mmlphuman")
    p.add_argument("--data_dir", default="/root/autodl-tmp/dataset/subject02/subject02")
    p.add_argument("--model_dir", default="/root/autodl-tmp/models/white_jacket_man_full")
    p.add_argument("--out_dir", default="/root/autodl-tmp/mmlphuman/pose_tile_skip_experiment")
    p.add_argument("--smpl_model_path", default="/root/autodl-tmp/mmlphuman/smpl_model/smplx/SMPLX_NEUTRAL.npz")
    p.add_argument("--tile_sizes", type=int, nargs="*", default=[16, 32])
    p.add_argument("--dilations", type=int, nargs="*", default=[0, 1, 2, 3])
    p.add_argument("--radius_px", type=int, nargs="*", default=[12, 20, 32, 48])
    p.add_argument("--gt_min_fg_pixels", type=int, default=1)
    p.add_argument("--seed", type=int, default=20260718)
    p.add_argument("--max_frames_per_split", type=int, default=0)
    p.add_argument("--device", default="cuda")
    return p.parse_args()


def run(args: argparse.Namespace) -> None:
    np.random.seed(args.seed)
    torch.manual_seed(args.seed)
    out_dir = ensure_dir(Path(args.out_dir))
    for sub in ["code", "configs", "splits", "results", "figures", "reports", "logs", "source_model_files"]:
        ensure_dir(out_dir / sub)

    src = Path(__file__)
    dst_code = out_dir / "code" / src.name
    if src.resolve() != dst_code.resolve():
        shutil.copy2(src, dst_code)

    data_dir = Path(args.data_dir)
    smpl_npz = np.load(data_dir / "smpl_params.npz", allow_pickle=True)
    smpl_data = {k: smpl_npz[k] for k in smpl_npz.files}
    device = args.device if args.device == "cpu" or torch.cuda.is_available() else "cpu"
    projector = SmplProjector(Path(args.smpl_model_path), device=device)

    manifest = sample_manifest(data_dir, DEFAULT_SPLITS)
    if args.max_frames_per_split > 0:
        limited = []
        for split in DEFAULT_SPLITS:
            rows = [r for r in manifest if r["split"] == split.name]
            limited.extend(rows[: args.max_frames_per_split])
        manifest = limited

    leakage = check_leakage(manifest, DEFAULT_SPLITS)
    write_json(out_dir / "splits" / "split_manifest.json", {"splits": [s.__dict__ for s in DEFAULT_SPLITS], "samples": manifest})
    write_json(out_dir / "results" / "leakage_check.json", leakage)
    if not leakage["pass"]:
        raise RuntimeError("Leakage check failed")

    env = {
        "time": time.strftime("%Y-%m-%d %H:%M:%S"),
        "platform": platform.platform(),
        "python": sys.version,
        "torch": torch.__version__,
        "cuda_available": torch.cuda.is_available(),
        "device": device,
        "argv": sys.argv,
        "script_sha256": file_sha256(src),
    }
    write_json(out_dir / "logs" / "run_environment.json", env)
    write_json(out_dir / "configs" / "default_config.json", vars(args))

    rows: List[Dict] = []
    cache: Dict[Tuple[int, int], Tuple[np.ndarray, np.ndarray]] = {}

    for i, sample in enumerate(manifest):
        frame_id = int(sample["frame_id"])
        cam_id = int(sample["cam_id"])
        cam = load_calibration(data_dir, cam_id)
        mask = load_foreground_mask(Path(sample["mask_path"]))
        image_hw = mask.shape
        key = (frame_id, cam_id)
        if key not in cache:
            cache[key] = projector.frame_geometry(smpl_data, frame_id)
        verts, joints = cache[key]
        for tile_size in args.tile_sizes:
            gt_tiles = mask_to_tiles(mask, tile_size, args.gt_min_fg_pixels)
            for dilation in args.dilations:
                for radius_px in args.radius_px:
                    masks = method_masks(gt_tiles, verts, joints, cam, image_hw, tile_size, dilation, radius_px)
                    for method, pred in masks.items():
                        if method in {"all_tiles", "gt_bbox_oracle", "smpl_mesh_bbox", "joint_bbox"} and radius_px != args.radius_px[0]:
                            continue
                        metrics = compute_metrics(gt_tiles, pred)
                        row = {
                            "sample_id": sample["sample_id"],
                            "split": sample["split"],
                            "frame_id": frame_id,
                            "cam_id": cam_id,
                            "method": method,
                            "tile_size": tile_size,
                            "dilation": dilation,
                            "radius_px": radius_px,
                        }
                        row.update(metrics)
                        rows.append(row)
        if (i + 1) % 20 == 0:
            print(f"Processed {i + 1}/{len(manifest)} samples", flush=True)

    summary = summarize(rows)
    final_config = select_final_config(summary)
    write_csv(out_dir / "results" / "per_frame_metrics.csv", rows)
    write_csv(out_dir / "results" / "summary_metrics.csv", summary)
    write_json(out_dir / "results" / "summary_metrics.json", summary)
    write_json(out_dir / "configs" / "final_config.json", final_config)

    # Selected overlays for final config and a few baselines.
    fig_specs = []
    for split in ["train_fit_sanity", "validation", "main_test", "stress_motion"]:
        split_samples = [s for s in manifest if s["split"] == split]
        if split_samples:
            fig_specs.append(split_samples[0])
    final_rows = [
        r for r in rows
        if r["method"] == final_config["method"]
        and int(r["tile_size"]) == int(final_config["tile_size"])
        and int(r["dilation"]) == int(final_config["dilation"])
        and int(r["radius_px"]) == int(final_config["radius_px"])
    ]
    worst = sorted(final_rows, key=lambda r: (-int(r["fn_tiles"]), -float(r["active_tile_ratio"])))[:5]
    sample_by_id = {s["sample_id"]: s for s in manifest}
    fig_specs.extend([sample_by_id[r["sample_id"]] for r in worst if r["sample_id"] in sample_by_id])
    seen_figs = set()
    for sample in fig_specs:
        fig_key = (sample["split"], sample["frame_id"], sample["cam_id"])
        if fig_key in seen_figs:
            continue
        seen_figs.add(fig_key)
        frame_id, cam_id = int(sample["frame_id"]), int(sample["cam_id"])
        cam = load_calibration(data_dir, cam_id)
        mask = load_foreground_mask(Path(sample["mask_path"]))
        gt_tiles = mask_to_tiles(mask, int(final_config["tile_size"]), args.gt_min_fg_pixels)
        verts, joints = cache[(frame_id, cam_id)]
        pred = method_masks(
            gt_tiles,
            verts,
            joints,
            cam,
            mask.shape,
            int(final_config["tile_size"]),
            int(final_config["dilation"]),
            int(final_config["radius_px"]),
        )[final_config["method"]]
        name = f"{sample['split']}_{final_config['method']}_{frame_id:08d}_cam{cam_id:02d}_overlay.png"
        overlay_tiles(Path(sample["image_path"]), gt_tiles, pred, int(final_config["tile_size"]), out_dir / "figures" / name)

    # Copy model metadata, not the huge checkpoint.
    for name in ["config.yaml", "cameras.json", "poses.json"]:
        src_meta = Path(args.model_dir) / name
        if src_meta.exists():
            shutil.copy2(src_meta, out_dir / "source_model_files" / name)

    write_report(out_dir, final_config, summary, leakage, args)
    print("FINAL_CONFIG", json.dumps(final_config, ensure_ascii=False), flush=True)
    print("Wrote", out_dir, flush=True)


if __name__ == "__main__":
    run(parse_args())


"""Generate an MMLP-Human LBS weight volume without PointInterpolant.

This is a non-destructive fallback for environments where the original
`PointInterpolant` binary is missing.  It writes the same target file used by
the training code:

    <data_dir>/gaussian/lbs_weights_grid.npz

The grid is built from the canonical SMPL-X mesh by KNN inverse-distance
interpolation of per-vertex LBS weights.
"""

from __future__ import annotations

import argparse
import gc
from pathlib import Path

import numpy as np
import smplx
import torch
from scipy.spatial import cKDTree


def canonical_pose() -> tuple[torch.Tensor, torch.Tensor, torch.Tensor]:
    pose = np.zeros(75, dtype=np.float32)
    pose[3 + 3 * 1 + 2] = np.deg2rad(25.0)
    pose[3 + 3 * 2 + 2] = np.deg2rad(-25.0)
    pose = torch.from_numpy(pose)
    transl = pose[:3]
    global_orient = pose[3:6]
    body_pose = pose[6:69]
    return transl, global_orient, body_pose


@torch.no_grad()
def generate(data_dir: Path, smpl_path: Path, depth: int = 7, knn: int = 8, chunk: int = 131072) -> None:
    data_dir = data_dir.resolve()
    smpl_path = smpl_path.resolve()
    gaussian_dir = data_dir / "gaussian"
    gaussian_dir.mkdir(parents=True, exist_ok=True)
    out_path = gaussian_dir / "lbs_weights_grid.npz"

    params = np.load(data_dir / "smpl_params.npz", allow_pickle=True)
    betas = torch.as_tensor(params["betas"][0], dtype=torch.float32)
    transl, global_orient, body_pose = canonical_pose()

    model = smplx.SMPLX(
        model_path=str(smpl_path),
        use_pca=False,
        num_pca_comps=45,
        flat_hand_mean=True,
        batch_size=1,
    )
    cano = model.forward(
        betas=betas[None],
        global_orient=global_orient[None],
        transl=transl[None],
        body_pose=body_pose[None],
    )
    vertices = cano.vertices[0].detach().cpu().numpy().astype(np.float32)
    lbs = model.lbs_weights.detach().cpu().numpy().astype(np.float32)

    min_xyz = vertices.min(0).astype(np.float32)
    max_xyz = vertices.max(0).astype(np.float32)
    max_len = np.float32(1.1) * np.max(max_xyz - min_xyz)
    center = np.float32(0.5) * (min_xyz + max_xyz)
    volume_bounds = np.stack([center - np.float32(0.5) * max_len, center + np.float32(0.5) * max_len], 0)

    res = 2 ** int(depth)
    grid_dims = np.array([res, res, res], dtype=np.int64)
    xs = np.linspace(volume_bounds[0, 0], volume_bounds[1, 0], res, dtype=np.float32)
    ys = np.linspace(volume_bounds[0, 1], volume_bounds[1, 1], res, dtype=np.float32)
    zs = np.linspace(volume_bounds[0, 2], volume_bounds[1, 2], res, dtype=np.float32)

    print(f"vertices={vertices.shape} joints={lbs.shape[1]} grid={res}^3 knn={knn}", flush=True)
    tree = cKDTree(vertices)
    grid = np.empty((res, res, res, lbs.shape[1]), dtype=np.float32)

    total = res * res * res
    done = 0
    eps = np.float32(1e-8)
    for start in range(0, total, int(chunk)):
        end = min(start + int(chunk), total)
        linear = np.arange(start, end, dtype=np.int64)
        ix = linear // (res * res)
        rem = linear - ix * res * res
        iy = rem // res
        iz = rem - iy * res
        pts = np.stack([xs[ix], ys[iy], zs[iz]], axis=1)

        dist, idx = tree.query(pts, k=int(knn), workers=-1)
        if int(knn) == 1:
            vals = lbs[idx]
        else:
            dist = np.asarray(dist, dtype=np.float32)
            idx = np.asarray(idx)
            inv = 1.0 / np.maximum(dist, eps) ** 2
            inv = inv / np.sum(inv, axis=1, keepdims=True)
            vals = np.einsum("bk,bkj->bj", inv, lbs[idx], optimize=True).astype(np.float32)
        vals = np.clip(vals, 0.0, 1.0)
        vals = vals / np.maximum(vals.sum(axis=1, keepdims=True), eps)
        grid[ix, iy, iz, :] = vals
        done = end
        if done == total or done % (int(chunk) * 8) == 0:
            print(f"filled {done}/{total} voxels ({100.0 * done / total:.1f}%)", flush=True)
        del pts, dist, idx, vals
        gc.collect()

    np.savez(
        out_path,
        grid=grid,
        bbox_min=volume_bounds[0].astype(np.float32),
        bbox_max=volume_bounds[1].astype(np.float32),
        grid_dims=grid_dims,
        grid_resolution=np.float32((volume_bounds[1, 0] - volume_bounds[0, 0]) / (res - 1)),
    )
    print(f"saved {out_path}", flush=True)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--data_dir", required=True)
    parser.add_argument("--smpl_path", required=True)
    parser.add_argument("--depth", type=int, default=7)
    parser.add_argument("--knn", type=int, default=8)
    parser.add_argument("--chunk", type=int, default=131072)
    args = parser.parse_args()
    generate(Path(args.data_dir), Path(args.smpl_path), args.depth, args.knn, args.chunk)


if __name__ == "__main__":
    main()

"""Full 2x2 ablation for a sparse/shared skeletal transformation network.

Every method independently executes the real pose-conditioned Gaussian renderer.
The four final ablation families are dense, sparse-only, shared-only, and
sparse+shared.  No rendered image, quality metric, timing, or power result is
copied from another method or from an older experiment.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import math
import os
import platform
import subprocess
import sys
import threading
import time
import types
from pathlib import Path

import numpy as np
import torch


def ensure_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    return path


def write_json(path: Path, obj) -> None:
    ensure_dir(path.parent)
    path.write_text(json.dumps(obj, ensure_ascii=False, indent=2, allow_nan=True), encoding="utf-8")


def write_csv(path: Path, rows) -> None:
    ensure_dir(path.parent)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    keys = []
    for row in rows:
        for key in row:
            if key not in keys:
                keys.append(key)
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=keys)
        writer.writeheader()
        writer.writerows(rows)


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(8 << 20), b""):
            h.update(block)
    return h.hexdigest()


def install_import_stubs() -> None:
    try:
        import pytorch3d  # noqa: F401
    except Exception:
        m = types.ModuleType("pytorch3d")
        ops = types.ModuleType("pytorch3d.ops")
        def missing(*args, **kwargs):
            raise ImportError("pytorch3d is unavailable and this experiment does not call it")
        ops.knn_points = missing
        m.ops = ops
        sys.modules["pytorch3d"] = m
        sys.modules["pytorch3d.ops"] = ops
    try:
        import torch_pca  # noqa: F401
    except Exception:
        m = types.ModuleType("torch_pca")
        class PCA:
            def __init__(self, n_components):
                self.n_components = int(n_components)
            def fit(self, x):
                self.mean_ = x.float().mean(0, keepdim=True)
                _, s, vh = torch.linalg.svd(x.float() - self.mean_, full_matrices=False)
                self.components_ = vh[: self.n_components]
                self.explained_variance_ = s[: self.n_components].square() / max(len(x) - 1, 1)
                return self
            def transform(self, x):
                return (x.float() - self.mean_) @ self.components_.T
            def inverse_transform(self, z):
                return z.float() @ self.components_ + self.mean_
        m.PCA = PCA
        sys.modules["torch_pca"] = m


def load_project(repo: Path, experiment_dir: Path):
    os.environ.setdefault("TORCH_EXTENSIONS_DIR", str(experiment_dir / "torch_extensions"))
    sys.path.insert(0, str(repo))
    private_deps = repo / "codebook_experiment" / "deps" / "python"
    if private_deps.exists():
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
    from scene.dataset import data_to_cam, get_dataset_type
    from scene.gaussian_model import GaussianModel
    from scene.net_vis import load_model
    from utils.smpl_utils import init_smpl_pose
    return dict(OmegaConf=OmegaConf, DataLoader=DataLoader, data_to_cam=data_to_cam,
                get_dataset_type=get_dataset_type, GaussianModel=GaussianModel,
                load_model=load_model, init_smpl_pose=init_smpl_pose)


def normalize_weights(w: torch.Tensor) -> torch.Tensor:
    w = torch.clamp(w.float(), min=0)
    return w / torch.clamp(w.sum(1, keepdim=True), min=1e-12)


def make_topk(w: torch.Tensor, k: int = 4):
    val, idx = torch.topk(normalize_weights(w), k=k, dim=1, largest=True, sorted=True)
    val = val / torch.clamp(val.sum(1, keepdim=True), min=1e-12)
    dense = torch.zeros_like(w, dtype=torch.float32).scatter_(1, idx, val)
    return idx.to(torch.long), val, dense


def quantize_simplex(x: torch.Tensor, bits: int) -> torch.Tensor:
    levels = float((1 << bits) - 1)
    q = torch.round(torch.clamp(x, min=0) * levels) / levels
    zero = q.sum(1, keepdim=True) <= 0
    if zero.any():
        q[zero.squeeze(1), 0] = 1.0
    return q / torch.clamp(q.sum(1, keepdim=True), min=1e-12)


@torch.no_grad()
def fit_dense_codebook(x: torch.Tensor, m: int, bits: int, iterations: int, seed: int):
    """Lloyd k-means whose centroids keep all input joint dimensions."""
    n, d = x.shape
    gen = torch.Generator(device=x.device)
    gen.manual_seed(seed + 100000 + m)
    centers = x[torch.randperm(n, generator=gen, device=x.device)[:m]].clone()
    labels = torch.zeros(n, dtype=torch.long, device=x.device)
    for it in range(iterations):
        new_labels = torch.cat([
            torch.cdist(x[start:start + 8192], centers).argmin(1)
            for start in range(0, n, 8192)
        ])
        sums = torch.zeros((m, d), device=x.device, dtype=torch.float32)
        sums.index_add_(0, new_labels, x)
        counts = torch.bincount(new_labels, minlength=m).float()
        nonempty = counts > 0
        centers[nonempty] = sums[nonempty] / counts[nonempty, None]
        if (~nonempty).any():
            refill = torch.randperm(n, generator=gen, device=x.device)[:int((~nonempty).sum())]
            centers[~nonempty] = x[refill]
        centers = quantize_simplex(centers, bits)
        changed = int((new_labels != labels).sum()) if it else n
        labels = new_labels
        if it > 1 and changed == 0:
            break
    labels = torch.cat([
        torch.cdist(x[start:start + 8192], centers).argmin(1)
        for start in range(0, n, 8192)
    ])
    centers = quantize_simplex(centers, bits)
    return labels, centers, it + 1


@torch.no_grad()
def fit_sparse_codebook(x: torch.Tensor, m: int, bits: int, iterations: int, seed: int, topk: int):
    """Lloyd k-means whose centroids are projected to Top-k and quantized."""
    n, d = x.shape
    gen = torch.Generator(device=x.device)
    gen.manual_seed(seed + m)
    centers = x[torch.randperm(n, generator=gen, device=x.device)[:m]].clone()
    labels = torch.zeros(n, dtype=torch.long, device=x.device)
    for it in range(iterations):
        chunks = []
        for start in range(0, n, 8192):
            chunks.append(torch.cdist(x[start:start + 8192], centers).argmin(1))
        new_labels = torch.cat(chunks)
        sums = torch.zeros((m, d), device=x.device, dtype=torch.float32)
        sums.index_add_(0, new_labels, x)
        counts = torch.bincount(new_labels, minlength=m).float()
        nonempty = counts > 0
        centers[nonempty] = sums[nonempty] / counts[nonempty, None]
        if (~nonempty).any():
            centers[~nonempty] = x[torch.randperm(n, generator=gen, device=x.device)[:int((~nonempty).sum())]]
        cv, ci = torch.topk(centers, k=topk, dim=1, sorted=True)
        cv = quantize_simplex(cv, bits)
        centers.zero_().scatter_(1, ci, cv)
        changed = int((new_labels != labels).sum()) if it else n
        labels = new_labels
        if it > 1 and changed == 0:
            break
    # Reassign to the final projected/quantized codebook.
    labels = torch.cat([torch.cdist(x[s:s + 8192], centers).argmin(1) for s in range(0, n, 8192)])
    cv, ci = torch.topk(centers, k=topk, dim=1, sorted=True)
    cv = quantize_simplex(cv, bits)
    centers.zero_().scatter_(1, ci, cv)
    return labels, ci.long(), cv, centers, it + 1


def install_skinning_patch(GaussianModel):
    original = GaussianModel.get_Gweights.fget
    def get_Gweights(self):
        if "get_Gweights" in self.cache_dict:
            return self.cache_dict["get_Gweights"]
        mode = getattr(self, "_schsc_mode", "dense")
        if mode == "dense":
            return original(self)
        G = self.get_rigid_transform[1]
        if mode == "sparse_only":
            transforms = G[self._schsc_top_idx]
            out = (transforms * self._schsc_top_val[..., None, None]).sum(1)
        elif mode.startswith("shared_only_m"):
            cb_t = torch.einsum("mj,jab->mab", self._schsc_cb_val, G)
            out = cb_t[self._schsc_labels]
        elif mode.startswith("sparse_shared_m"):
            cb_t = (G[self._schsc_cb_idx] * self._schsc_cb_val[..., None, None]).sum(1)
            out = cb_t[self._schsc_labels]
        else:
            raise ValueError(f"unknown skinning mode: {mode}")
        self.cache_dict["get_Gweights"] = out
        return out
    GaussianModel.get_Gweights = property(get_Gweights)
    return original


def set_mode(model, name: str, top_idx, top_val, codebooks):
    model.cache_dict = {}
    model._schsc_mode = name
    model._schsc_top_idx = top_idx
    model._schsc_top_val = top_val
    if name.startswith("shared_only_m") or name.startswith("sparse_shared_m"):
        cb = codebooks[name]
        model._schsc_labels = cb["labels"]
        model._schsc_cb_val = cb["val"]
        if cb.get("idx") is not None:
            model._schsc_cb_idx = cb["idx"]


def psnr(a: torch.Tensor, b: torch.Tensor) -> float:
    mse = torch.mean((torch.clamp(a, 0, 1) - torch.clamp(b, 0, 1)).square())
    return float("inf") if float(mse) == 0 else float(-10 * torch.log10(mse))


def ssim(a: torch.Tensor, b: torch.Tensor) -> float:
    try:
        from skimage.metrics import structural_similarity
        aa = torch.clamp(a, 0, 1).detach().cpu().numpy()
        bb = torch.clamp(b, 0, 1).detach().cpu().numpy()
        return float(structural_similarity(aa, bb, data_range=1.0, channel_axis=2))
    except Exception:
        return float("nan")


class PowerSampler:
    def __init__(self, interval=0.05):
        self.interval = interval
        self.values = []
        self._stop = threading.Event()
        self.thread = None
    def _worker(self):
        while not self._stop.is_set():
            try:
                out = subprocess.check_output(
                    ["nvidia-smi", "--query-gpu=power.draw", "--format=csv,noheader,nounits"],
                    text=True, timeout=2).strip().splitlines()[0]
                self.values.append(float(out))
            except Exception:
                pass
            self._stop.wait(self.interval)
    def start(self):
        self.thread = threading.Thread(target=self._worker, daemon=True)
        self.thread.start()
    def stop(self):
        self._stop.set()
        if self.thread:
            self.thread.join(timeout=3)
        return self.values


def image_u8(x):
    return (torch.clamp(x, 0, 1) * 255).byte().contiguous().cpu().numpy()


def aggregate(rows, methods):
    out = []
    for method in methods:
        rr = [r for r in rows if r["method"] == method]
        def mean(k):
            vals = [float(r[k]) for r in rr if r.get(k) is not None]
            return float(np.mean(vals)) if vals else float("nan")
        out.append(dict(method=method, frames=len(rr), psnr_gt=mean("psnr_gt"), ssim_gt=mean("ssim_gt"),
                        psnr_vs_dense=mean("psnr_vs_dense"), ssim_vs_dense=mean("ssim_vs_dense")))
    return out


@torch.no_grad()
def run(args):
    started = time.time()
    repo = Path(args.repo_dir)
    exp = ensure_dir(Path(args.experiment_dir))
    results = ensure_dir(exp / "results")
    renders = ensure_dir(exp / "renders")
    logs = ensure_dir(exp / "logs")
    project = load_project(repo, exp)
    project["init_smpl_pose"]()
    torch.manual_seed(args.seed)
    np.random.seed(args.seed)
    torch.backends.cuda.matmul.allow_tf32 = True
    torch.backends.cudnn.benchmark = True

    cfg = project["OmegaConf"].load(args.config)
    cfg.data_dir = args.data_dir
    cfg.model_dir = args.model_dir
    model = project["load_model"](args.model_dir)
    model.is_test = True
    model.prepare_test()
    original_get = install_skinning_patch(project["GaussianModel"])
    weights = normalize_weights(model.get_weights.detach())
    n, joints = map(int, weights.shape)
    top_idx, top_val, top_dense = make_topk(weights, args.topk)
    retained = weights.gather(1, top_idx).sum(1)

    codebooks = {}
    codebook_rows = []
    for m in args.codebook_sizes:
        t0 = time.time()
        labels, centers, iters = fit_dense_codebook(
            weights, m, args.weight_bits, args.kmeans_iters, args.seed)
        name = f"shared_only_m{m}"
        recon = centers[labels]
        counts = torch.bincount(labels, minlength=m)
        codebooks[name] = dict(labels=labels, idx=None, val=centers, dense=centers)
        codebook_rows.append(dict(method=name, factor_a_sparse=0, factor_b_shared=1,
            codebook_size=m, iterations=iters, build_seconds=time.time()-t0,
            occupied=int((counts > 0).sum()), min_occupancy=int(counts.min()),
            max_occupancy=int(counts.max()), mean_occupancy=float(counts.float().mean()),
            weight_mae_vs_dense=float((recon-weights).abs().mean()),
            weight_rmse_vs_dense=float((recon-weights).square().mean().sqrt()),
            weight_max_abs_vs_dense=float((recon-weights).abs().max())))
        print(f"Built {name}: occupied={int((counts>0).sum())}/{m}, dense-RMSE={codebook_rows[-1]['weight_rmse_vs_dense']:.6g}", flush=True)

        t0 = time.time()
        labels, ci, cv, dense, iters = fit_sparse_codebook(
            top_dense, m, args.weight_bits, args.kmeans_iters, args.seed, args.topk)
        name = f"sparse_shared_m{m}"
        recon = dense[labels]
        counts = torch.bincount(labels, minlength=m)
        codebooks[name] = dict(labels=labels, idx=ci, val=cv, dense=dense)
        codebook_rows.append(dict(method=name, factor_a_sparse=1, factor_b_shared=1,
            codebook_size=m, iterations=iters, build_seconds=time.time()-t0,
            occupied=int((counts > 0).sum()), min_occupancy=int(counts.min()),
            max_occupancy=int(counts.max()), mean_occupancy=float(counts.float().mean()),
            weight_mae_vs_target=float((recon-top_dense).abs().mean()),
            weight_rmse_vs_target=float((recon-top_dense).square().mean().sqrt()),
            weight_mae_vs_dense=float((recon-weights).abs().mean()),
            weight_rmse_vs_dense=float((recon-weights).square().mean().sqrt()),
            weight_max_abs_vs_dense=float((recon-weights).abs().max())))
        print(f"Built {name}: occupied={int((counts>0).sum())}/{m}, dense-RMSE={codebook_rows[-1]['weight_rmse_vs_dense']:.6g}", flush=True)

    methods = ["dense", "sparse_only"]
    methods += [f"shared_only_m{m}" for m in args.codebook_sizes]
    methods += [f"sparse_shared_m{m}" for m in args.codebook_sizes]
    background = torch.as_tensor(np.array(cfg.background), dtype=torch.float32, device="cuda")
    frame_ids = np.linspace(0, int(cfg.test.num_frame)-1, args.quality_frames, dtype=int).tolist()
    DatasetType = project["get_dataset_type"](args.data_dir)
    dataset = DatasetType(datadir=args.data_dir, frame_ids=frame_ids, cam_ids=[args.cam_id],
                          background=np.array(cfg.background), image_scaling=cfg.test.image_scaling)
    loader = project["DataLoader"](dataset, batch_size=1, shuffle=False, num_workers=0, pin_memory=True)
    quality_rows = []
    representative = {0, len(frame_ids)//2, len(frame_ids)-1}
    for qidx, raw in enumerate(loader):
        cam = project["data_to_cam"](raw, non_blocking=False)
        frame_id = int(cam["frame_id"])
        model.smpl_poses = cam["pose"]
        model.Th, model.Rh = cam["Th"], cam["Rh"]
        gt = cam["image"].clone()
        gt[~cam["mask"]] = background
        baseline = None
        for method in methods:
            set_mode(model, method, top_idx, top_val, codebooks)
            model.smpl_poses = cam["pose"]
            model.Th, model.Rh = cam["Th"], cam["Rh"]
            torch.cuda.synchronize()
            ev0, ev1 = torch.cuda.Event(True), torch.cuda.Event(True)
            ev0.record()
            image, _, _ = model.render(cam, background=background)
            ev1.record(); torch.cuda.synchronize()
            image = torch.clamp(image, 0, 1)
            if method == "dense":
                baseline = image.detach().clone()
            quality_rows.append(dict(frame_index=qidx, frame_id=frame_id, method=method,
                render_ms=float(ev0.elapsed_time(ev1)), psnr_gt=psnr(image, gt), ssim_gt=ssim(image, gt),
                psnr_vs_dense=psnr(image, baseline), ssim_vs_dense=ssim(image, baseline)))
            if qidx in representative:
                import imageio.v3 as iio
                ensure_dir(renders / method)
                iio.imwrite(renders / method / f"{frame_id:08d}.png", image_u8(image))
        if qidx in representative:
            import imageio.v3 as iio
            iio.imwrite(ensure_dir(renders / "gt") / f"{frame_id:08d}.png", image_u8(gt))
        print(f"Quality {qidx+1}/{len(frame_ids)} frame={frame_id}", flush=True)

    quality_summary = aggregate(quality_rows, methods)
    dense_q = next(r for r in quality_summary if r["method"] == "dense")
    for r in quality_summary:
        r["psnr_drop_gt_vs_dense"] = dense_q["psnr_gt"] - r["psnr_gt"]
        r["ssim_drop_gt_vs_dense"] = dense_q["ssim_gt"] - r["ssim_gt"]

    # Pose-conditioned geometric error over real frames.
    geo_rows = []
    for qidx, raw in enumerate(loader):
        cam = project["data_to_cam"](raw, non_blocking=False)
        dense_xyz = None
        for method in methods:
            set_mode(model, method, top_idx, top_val, codebooks)
            model.smpl_poses = cam["pose"]; model.Th, model.Rh = cam["Th"], cam["Rh"]
            xyz = model.get_xyz.detach()
            if method == "dense": dense_xyz = xyz.clone()
            err = torch.linalg.vector_norm(xyz-dense_xyz, dim=1)
            geo_rows.append(dict(frame_index=qidx, frame_id=int(cam["frame_id"]), method=method,
                xyz_mean_mm=float(err.mean()*1000), xyz_rmse_mm=float(err.square().mean().sqrt()*1000),
                xyz_p95_mm=float(torch.quantile(err, .95)*1000), xyz_max_mm=float(err.max()*1000)))

    # Benchmark the real full renderer. Each sample includes pose setup, LBS, attributes and rasterization.
    first_raw = next(iter(project["DataLoader"](dataset, batch_size=1, shuffle=False, num_workers=0)))
    perf_cam = project["data_to_cam"](first_raw, non_blocking=False)
    poses_npz = np.load(str(Path(args.data_dir) / "smpl_params.npz"), allow_pickle=True)
    pose_count = len(poses_npz["global_orient"])
    perf_ids = np.linspace(0, pose_count-1, args.benchmark_frames, dtype=int)
    def pose_at(fid):
        pose = np.concatenate([poses_npz["global_orient"][fid], poses_npz["body_pose"][fid],
            np.zeros(3, np.float32), np.zeros(6, np.float32), poses_npz["left_hand_pose"][fid],
            poses_npz["right_hand_pose"][fid]], axis=0).astype(np.float32)
        return torch.from_numpy(pose), torch.from_numpy(poses_npz["transl"][fid].astype(np.float32)), torch.eye(3)
    perf_rows = []
    for method in methods:
        set_mode(model, method, top_idx, top_val, codebooks)
        for fid in perf_ids[:args.warmup_frames]:
            p, th, rh = pose_at(fid); model.smpl_poses=p; model.Th=th; model.Rh=rh
            model.render(perf_cam, background=background)
        torch.cuda.synchronize()
        sampler = PowerSampler(args.power_interval)
        sampler.start()
        t0 = time.perf_counter()
        ev0, ev1 = torch.cuda.Event(True), torch.cuda.Event(True)
        ev0.record()
        for repeat in range(args.benchmark_repeats):
            for fid in perf_ids:
                p, th, rh = pose_at(fid); model.smpl_poses=p; model.Th=th; model.Rh=rh
                image, _, _ = model.render(perf_cam, background=background)
                _ = image[0, 0, 0]
        ev1.record(); torch.cuda.synchronize()
        wall = time.perf_counter()-t0
        powers = sampler.stop()
        samples = args.benchmark_frames * args.benchmark_repeats
        gpu_ms = float(ev0.elapsed_time(ev1)) / samples
        fps = 1000.0/gpu_ms
        avg_power = float(np.mean(powers)) if powers else float("nan")
        perf_rows.append(dict(method=method, frames=samples, gpu_ms_per_frame=gpu_ms, fps=fps,
            wall_seconds=wall, power_samples=len(powers), avg_gpu_power_w=avg_power,
            energy_j_per_frame=avg_power/fps if math.isfinite(avg_power) else float("nan")))
        print(f"Perf {method}: {gpu_ms:.4f} ms, {fps:.2f} FPS, power={avg_power:.2f} W", flush=True)

    # Isolated transform-generation microbenchmark; cache is cleared every sample.
    transform_rows = []
    for method in methods:
        set_mode(model, method, top_idx, top_val, codebooks)
        for fid in perf_ids[:args.warmup_frames]:
            p, th, rh=pose_at(fid); model.smpl_poses=p; model.Th=th; model.Rh=rh; _=model.get_Gweights
        torch.cuda.synchronize()
        ev0, ev1 = torch.cuda.Event(True), torch.cuda.Event(True); ev0.record()
        for repeat in range(max(3, args.benchmark_repeats)):
            for fid in perf_ids:
                p, th, rh=pose_at(fid); model.smpl_poses=p; model.Th=th; model.Rh=rh; _=model.get_Gweights
        ev1.record(); torch.cuda.synchronize()
        samples=args.benchmark_frames*max(3,args.benchmark_repeats)
        ms=float(ev0.elapsed_time(ev1))/samples
        transform_rows.append(dict(method=method, transform_ms=ms, transforms_per_second=1000/ms))

    # Storage and arithmetic accounting, kept separate from measured runtime.
    storage_rows=[]
    baseline_bytes=n*joints*4
    storage_rows.append(dict(method="dense", factor_a_sparse=0, factor_b_shared=0,
        bytes=baseline_bytes, compression=1.0,
        blended_matrix_terms_per_frame=n*joints))
    top_bytes=n*args.topk*2
    storage_rows.append(dict(method="sparse_only", factor_a_sparse=1, factor_b_shared=0,
        bytes=top_bytes, compression=baseline_bytes/top_bytes,
        blended_matrix_terms_per_frame=n*args.topk))
    for m in args.codebook_sizes:
        id_bytes=1 if m<=256 else 2
        weight_bytes=max(1, math.ceil(args.weight_bits/8))
        dense_b=n*id_bytes+m*joints*weight_bytes
        storage_rows.append(dict(method=f"shared_only_m{m}", factor_a_sparse=0, factor_b_shared=1,
            bytes=dense_b, compression=baseline_bytes/dense_b,
            blended_matrix_terms_per_frame=m*joints, class_transform_gathers_per_frame=n))
        sparse_b=n*id_bytes+m*args.topk*(weight_bytes+1)
        storage_rows.append(dict(method=f"sparse_shared_m{m}", factor_a_sparse=1, factor_b_shared=1,
            bytes=sparse_b, compression=baseline_bytes/sparse_b,
            blended_matrix_terms_per_frame=m*args.topk, class_transform_gathers_per_frame=n))

    checkpoint=sorted(Path(args.model_dir).glob("chkpnt*.pth"), key=lambda p:(len(p.name),p.name))[-1]
    try:
        gpu_name=subprocess.check_output(["nvidia-smi","--query-gpu=name","--format=csv,noheader"],text=True).strip()
        driver=subprocess.check_output(["nvidia-smi","--query-gpu=driver_version","--format=csv,noheader"],text=True).strip()
    except Exception:
        gpu_name=driver="unavailable"
    provenance=dict(started_unix=started, finished_unix=time.time(), repo=str(repo), model_dir=args.model_dir,
        data_dir=args.data_dir, config=args.config, checkpoint=str(checkpoint), checkpoint_sha256=sha256(checkpoint),
        script_sha256=sha256(Path(__file__)), python=sys.version, platform=platform.platform(), torch=torch.__version__,
        cuda=torch.version.cuda, gpu=gpu_name, driver=driver, gaussian_count=n, joint_count=joints,
        quality_frame_ids=frame_ids, camera_id=args.cam_id, args=vars(args))
    weight_stats=dict(gaussian_count=n,joints=joints,topk=args.topk,
        retained_mass_mean=float(retained.mean()),retained_mass_min=float(retained.min()),
        retained_mass_p05=float(torch.quantile(retained,.05)),top4_vs_dense_mae=float((top_dense-weights).abs().mean()),
        top4_vs_dense_rmse=float((top_dense-weights).square().mean().sqrt()))

    write_csv(results/"quality_per_frame.csv",quality_rows)
    write_csv(results/"quality_summary.csv",quality_summary)
    write_csv(results/"geometry_per_frame.csv",geo_rows)
    write_csv(results/"runtime_power.csv",perf_rows)
    write_csv(results/"transform_microbenchmark.csv",transform_rows)
    write_csv(results/"codebook_build.csv",codebook_rows)
    write_csv(results/"storage_compute.csv",storage_rows)
    write_json(results/"all_results.json",dict(provenance=provenance,weight_stats=weight_stats,
        quality_summary=quality_summary,codebook=codebook_rows,runtime=perf_rows,
        transform=transform_rows,storage=storage_rows))
    write_report(exp/"S3TN_四项消融全流程实验报告.md",provenance,weight_stats,quality_summary,geo_rows,
                 perf_rows,transform_rows,codebook_rows,storage_rows)
    print("COMPLETE", exp/"S3TN_四项消融全流程实验报告.md", flush=True)


def fnum(v, digits=4):
    try:
        return f"{float(v):.{digits}f}"
    except Exception:
        return "N/A"


def write_report(path, prov, ws, quality, geo, perf, trans, cbs, storage):
    dense_perf=next(r for r in perf if r["method"]=="dense")
    dense_trans=next(r for r in trans if r["method"]=="dense")
    lines=["# S3TN 四项消融全流程实验报告","", "## 可审计实验口径","",
        f"- 真实 checkpoint：`{prov['checkpoint']}`（SHA-256 `{prov['checkpoint_sha256']}`）",
        f"- 真实数据：`{prov['data_dir']}`；相机 `{prov['camera_id']}`；全分辨率质量帧 `{len(prov['quality_frame_ids'])}` 帧。",
        f"- GPU：{prov['gpu']}；Driver {prov['driver']}；PyTorch {prov['torch']}；CUDA {prov['cuda']}。",
        "- dense、sparse-only、shared-only 与 sparse+shared 均逐帧独立调用同一个 GaussianModel.render 和 gsplat 光栅器；只替换 get_Gweights 的蒙皮变换生成路径。",
        "- 每种方法都独立执行质量渲染、几何误差、整帧计时、功耗采样和变换微基准；不复用其他方法或旧实验的结果。",
        "- FPS/功耗/能量均为本次运行实测。若功耗采样为空，对应项为 NaN，不以估算值代替。",
        "", "## 输入权重与码本", "",
        f"- Gaussian 数：{ws['gaussian_count']}；关节数：{ws['joints']}；Top-{ws['topk']} 保留质量均值 {ws['retained_mass_mean']:.6f}，5%分位 {ws['retained_mass_p05']:.6f}，最小值 {ws['retained_mass_min']:.6f}。",
        "", "| 方法 | 占用码字 | 相对Dense权重RMSE | 构建时间(s) |", "|---|---:|---:|---:|"]
    for r in cbs: lines.append(f"| {r['method']} | {r['occupied']}/{r['codebook_size']} | {r['weight_rmse_vs_dense']:.8f} | {r['build_seconds']:.2f} |")
    lines += ["", "## 真实渲染质量", "", "| 方法 | 帧数 | PSNR(GT) | SSIM(GT) | PSNR下降 | SSIM下降 | PSNR(vs dense) |",
              "|---|---:|---:|---:|---:|---:|---:|"]
    for r in quality: lines.append(f"| {r['method']} | {r['frames']} | {r['psnr_gt']:.4f} | {r['ssim_gt']:.6f} | {r['psnr_drop_gt_vs_dense']:.4f} | {r['ssim_drop_gt_vs_dense']:.6f} | {r['psnr_vs_dense']:.4f} |")
    lines += ["", "## 真实整帧性能与功耗", "", "| 方法 | ms/frame | FPS | 加速比 | 平均GPU功耗(W) | 能量(J/frame) | 能量下降 | 功耗样本 |",
              "|---|---:|---:|---:|---:|---:|---:|---:|"]
    for r in perf:
        speed=dense_perf['gpu_ms_per_frame']/r['gpu_ms_per_frame']
        esave=1-r['energy_j_per_frame']/dense_perf['energy_j_per_frame'] if math.isfinite(r['energy_j_per_frame']) and math.isfinite(dense_perf['energy_j_per_frame']) else float('nan')
        lines.append(f"| {r['method']} | {r['gpu_ms_per_frame']:.4f} | {r['fps']:.2f} | {speed:.4f}x | {fnum(r['avg_gpu_power_w'],2)} | {fnum(r['energy_j_per_frame'],6)} | {fnum(esave*100,2)}% | {r['power_samples']} |")
    lines += ["", "## 蒙皮变换子模块实测", "", "| 方法 | 变换生成(ms/frame) | 子模块加速比 |", "|---|---:|---:|"]
    for r in trans: lines.append(f"| {r['method']} | {r['transform_ms']:.6f} | {dense_trans['transform_ms']/r['transform_ms']:.4f}x |")
    lines += ["", "## 存储与算术计数", "", "| 方法 | 权重/索引存储(bytes) | 压缩比 | 每帧矩阵加权项 |", "|---|---:|---:|---:|"]
    for r in storage: lines.append(f"| {r['method']} | {r['bytes']} | {r['compression']:.2f}x | {r['blended_matrix_terms_per_frame']} |")
    lines += ["", "## 几何误差", "", "以下误差由真实姿态下全部 Gaussian 的变形后中心相对 dense 计算，逐帧原始值见 `results/geometry_per_frame.csv`。", "",
              "| 方法 | 平均中心误差(mm) | RMSE(mm) | P95(mm) | 最大值(mm) |", "|---|---:|---:|---:|---:|"]
    for method in [r['method'] for r in quality]:
        rr=[r for r in geo if r['method']==method]
        lines.append(f"| {method} | {np.mean([r['xyz_mean_mm'] for r in rr]):.6f} | {np.mean([r['xyz_rmse_mm'] for r in rr]):.6f} | {np.mean([r['xyz_p95_mm'] for r in rr]):.6f} | {np.max([r['xyz_max_mm'] for r in rr]):.6f} |")
    lines += ["", "## 结论边界", "", "- 本报告只陈述脚本记录的实测结果；码本为离线构建，构建时间不计入逐帧推理。",
              "- 当前实现以 FP32 执行矩阵运算，但码本权重先量化到低比特离散值再反量化；因此存储压缩是真实表示结果，不把 INT8 专用硬件吞吐当作已实现收益。",
              "- 四项消融构成同一 2x2 因子实验：A=骨骼连接稀疏化，B=跨高斯原型共享；完整方法为 A+B。",
              "- 低比特权重表示只计入逻辑存储；当前 CUDA 矩阵算术仍为 FP32，不伪装为 INT8 实测吞吐。",
              "- 所有逐帧数据、构建统计、脚本哈希和 checkpoint 哈希均保存在 `results/`，可重复核验。", ""]
    path.write_text("\n".join(lines),encoding="utf-8")


def parse_args():
    p=argparse.ArgumentParser()
    p.add_argument("--repo_dir",default="/root/autodl-tmp/mmlphuman")
    p.add_argument("--experiment_dir",default="/root/autodl-tmp/mmlphuman/experiments/schsc_shared_skinning_20261001")
    p.add_argument("--model_dir",default="/root/autodl-tmp/models/avrex_lbn1_eval120k")
    p.add_argument("--data_dir",default="/root/autodl-tmp/avatarrex_lbn1")
    p.add_argument("--config",default="/root/autodl-tmp/models/avrex_lbn1_eval120k/config.yaml")
    p.add_argument("--quality_frames",type=int,default=24)
    p.add_argument("--benchmark_frames",type=int,default=160)
    p.add_argument("--benchmark_repeats",type=int,default=8)
    p.add_argument("--warmup_frames",type=int,default=20)
    p.add_argument("--cam_id",type=int,default=1)
    p.add_argument("--topk",type=int,default=4)
    p.add_argument("--weight_bits",type=int,default=8)
    p.add_argument("--codebook_sizes",type=int,nargs="+",default=[64,128,256,512])
    p.add_argument("--kmeans_iters",type=int,default=15)
    p.add_argument("--power_interval",type=float,default=.05)
    p.add_argument("--seed",type=int,default=20261001)
    return p.parse_args()


if __name__=="__main__":
    run(parse_args())

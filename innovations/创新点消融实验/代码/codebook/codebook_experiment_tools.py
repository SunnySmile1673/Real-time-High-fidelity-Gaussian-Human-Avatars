"""Small, standalone tools for the Stage 5 basis codebook experiment.

This file does not import or change any project training code.  Think of it as
a careful lab notebook with Python helpers:

1. Open a saved checkpoint.
2. Find the Stage 5 basis tensors inside it.
3. Measure how big they are.
4. Replace selected tensors by a tiny "dictionary plus labels" version.
5. Save brand-new experiment files in a brand-new folder.

The comments are intentionally plain.  A codebook is like a box of colored
crayons: instead of storing one custom color for every pixel, we store a small
box of common colors and, for each pixel, a number saying which crayon to use.
"""

from __future__ import annotations

import csv
import json
import math
import os
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Sequence, Tuple

import numpy as np
import torch

try:
    from skimage.metrics import structural_similarity
except Exception:  # pragma: no cover - depends on server packages
    structural_similarity = None

try:
    import imageio.v3 as imageio
except Exception:  # pragma: no cover - depends on server packages
    imageio = None
    from PIL import Image


BASIS_NAMES = [
    "dxyz_bs",
    "sh0_bs",
    "shN_bs",
    "scaling_bs",
    "rotation_bs",
    "opacity_bs",
]


def ensure_dir(path: Path) -> Path:
    """Make a folder if it is not there yet, then return the folder path."""
    path.mkdir(parents=True, exist_ok=True)
    return path


def save_json(path: Path, data) -> None:
    """Save data as readable JSON, so humans and programs can both inspect it."""
    ensure_dir(path.parent)
    with path.open("w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)


def load_checkpoint(checkpoint_path: Path) -> Dict:
    """Load a checkpoint on CPU.

    Loading on CPU is slower than GPU, but it is safer for a measuring script:
    it avoids filling GPU memory before we decide what to compute.
    """
    # The checkpoint contains a tiny saved model description from the original
    # repository.  Python must know where that repository lives, otherwise it
    # cannot understand names like "scene.mlp.MLP" while opening the file.
    repo_dir = Path(os.environ.get("CODEBOOK_REPO_DIR", "/root/autodl-tmp/mmlphuman"))
    if str(repo_dir) not in sys.path:
        sys.path.insert(0, str(repo_dir))
    return torch.load(str(checkpoint_path), map_location="cpu", weights_only=False)


def plain_tensor(value: torch.Tensor) -> torch.Tensor:
    """Turn a Parameter into a normal Tensor without changing its numbers."""
    if isinstance(value, torch.nn.Parameter):
        value = value.detach()
    return value.detach().cpu()


def tensor_nbytes(tensor: torch.Tensor) -> int:
    """Count the real bytes used by a dense tensor."""
    return int(tensor.numel() * tensor.element_size())


def bytes_to_mb(num_bytes: int) -> float:
    """Convert bytes to MiB, the usual computer size unit."""
    return float(num_bytes) / (1024.0 * 1024.0)


def vector_view(tensor: torch.Tensor) -> Tuple[torch.Tensor, Tuple[int, ...], int]:
    """Flatten a basis tensor into many small vectors.

    Stage 5 basis tensors have shape like:
    - shN_bs: [gaussian, basis_id, 3, 3]
    - opacity_bs: [gaussian, basis_id]

    We keep the first two dimensions as "many entries".  Everything after that
    becomes one little vector.  For opacity there is no extra dimension, so the
    vector has length 1.
    """
    shape = tuple(tensor.shape)
    if tensor.ndim < 2:
        raise ValueError(f"Expected at least 2 dims, got {shape}")
    rows = int(shape[0] * shape[1])
    vector_dim = int(np.prod(shape[2:])) if len(shape) > 2 else 1
    return tensor.reshape(rows, vector_dim).float(), shape, vector_dim


def index_bytes_for_k(k: int) -> int:
    """Use the smallest ordinary integer size that can store codebook ids."""
    if k <= 256:
        return 1
    if k <= 65536:
        return 2
    return 4


def basis_size_table(checkpoint: Dict) -> List[Dict]:
    """Measure all Stage 5 basis tensors in a checkpoint."""
    rows = []
    for name in BASIS_NAMES:
        tensor = plain_tensor(checkpoint[name])
        dense_bytes = tensor_nbytes(tensor)
        rows.append(
            {
                "name": name,
                "shape": list(tensor.shape),
                "dtype": str(tensor.dtype),
                "numel": int(tensor.numel()),
                "bytes": dense_bytes,
                "mb": bytes_to_mb(dense_bytes),
            }
        )
    return rows


def write_markdown_table(path: Path, rows: Sequence[Dict], columns: Sequence[str], title: str) -> None:
    """Write a simple Markdown table."""
    ensure_dir(path.parent)
    with path.open("w", encoding="utf-8") as f:
        f.write(f"# {title}\n\n")
        f.write("| " + " | ".join(columns) + " |\n")
        f.write("| " + " | ".join(["---"] * len(columns)) + " |\n")
        for row in rows:
            f.write("| " + " | ".join(str(row.get(col, "")) for col in columns) + " |\n")


@dataclass
class CodebookResult:
    """Everything we need to describe one quantized tensor."""

    name: str
    k: int
    shape: Tuple[int, ...]
    vector_dim: int
    rows: int
    dense_bytes: int
    codebook_bytes: int
    index_bytes: int
    total_bytes: int
    compression_ratio: float
    mse: float
    mae: float
    max_abs: float
    reconstructed: Optional[torch.Tensor]

    def to_dict(self) -> Dict:
        """Drop the big tensor and keep only small report numbers."""
        return {
            "name": self.name,
            "k": self.k,
            "shape": list(self.shape),
            "vector_dim": self.vector_dim,
            "rows": self.rows,
            "dense_bytes": self.dense_bytes,
            "dense_mb": bytes_to_mb(self.dense_bytes),
            "codebook_bytes": self.codebook_bytes,
            "index_bytes": self.index_bytes,
            "total_bytes": self.total_bytes,
            "total_mb": bytes_to_mb(self.total_bytes),
            "compression_ratio": self.compression_ratio,
            "space_saved_percent": 100.0 * (1.0 - self.total_bytes / max(1, self.dense_bytes)),
            "mse": self.mse,
            "mae": self.mae,
            "max_abs": self.max_abs,
        }


def fit_kmeans(
    vectors: torch.Tensor,
    k: int,
    seed: int,
    iterations: int,
    train_sample: int,
    chunk_size: int,
    device: str,
) -> Tuple[torch.Tensor, torch.Tensor]:
    """Fit a small k-means codebook and return centers plus labels.

    This is intentionally a simple implementation.  It is good enough for this
    experiment because we only need to know whether codebooks are promising.

    The algorithm is like sorting beads into k bowls:
    1. Pick k starting bowls.
    2. Put each bead into the nearest bowl.
    3. Move each bowl to the average of its beads.
    4. Repeat a few times.
    """
    torch.manual_seed(seed)
    vectors = vectors.contiguous()
    n, dim = vectors.shape
    if k > n:
        raise ValueError(f"k={k} is larger than row count {n}")

    train_n = min(int(train_sample), n)
    perm = torch.randperm(n)[:train_n]
    train = vectors[perm].to(device)
    centers = train[torch.randperm(train_n, device=train.device)[:k]].clone()

    for _ in range(iterations):
        sums = torch.zeros((k, dim), dtype=torch.float32, device=train.device)
        counts = torch.zeros((k,), dtype=torch.float32, device=train.device)
        for start in range(0, train_n, chunk_size):
            batch = train[start : start + chunk_size]
            dist = torch.cdist(batch, centers)
            labels = torch.argmin(dist, dim=1)
            sums.index_add_(0, labels, batch)
            counts.index_add_(0, labels, torch.ones_like(labels, dtype=torch.float32))
        non_empty = counts > 0
        centers[non_empty] = sums[non_empty] / counts[non_empty, None]

    labels_cpu = torch.empty((n,), dtype=torch.long)
    centers_cpu = centers.detach().cpu()
    for start in range(0, n, chunk_size):
        batch = vectors[start : start + chunk_size].to(device)
        dist = torch.cdist(batch, centers)
        labels_cpu[start : start + len(batch)] = torch.argmin(dist, dim=1).cpu()
    return centers_cpu, labels_cpu


def quantize_tensor(
    name: str,
    tensor: torch.Tensor,
    k: int,
    seed: int = 2026,
    iterations: int = 24,
    train_sample: int = 80000,
    chunk_size: int = 65536,
    device: Optional[str] = None,
    keep_reconstruction: bool = False,
) -> CodebookResult:
    """Compress one tensor with k-means and measure the damage."""
    if device is None:
        device = "cuda" if torch.cuda.is_available() else "cpu"

    dense = plain_tensor(tensor)
    vectors, shape, vector_dim = vector_view(dense)
    centers, labels = fit_kmeans(vectors, k, seed, iterations, train_sample, chunk_size, device)
    reconstructed_vectors = centers[labels]
    diff = reconstructed_vectors - vectors

    rows = int(vectors.shape[0])
    dense_bytes = tensor_nbytes(dense)
    codebook_bytes = int(k * vector_dim * 4)
    index_bytes = int(rows * index_bytes_for_k(k))
    total_bytes = codebook_bytes + index_bytes
    reconstructed = reconstructed_vectors.reshape(shape).to(dtype=dense.dtype) if keep_reconstruction else None

    return CodebookResult(
        name=name,
        k=k,
        shape=shape,
        vector_dim=vector_dim,
        rows=rows,
        dense_bytes=dense_bytes,
        codebook_bytes=codebook_bytes,
        index_bytes=index_bytes,
        total_bytes=total_bytes,
        compression_ratio=float(dense_bytes) / float(max(1, total_bytes)),
        mse=float(torch.mean(diff * diff).item()),
        mae=float(torch.mean(torch.abs(diff)).item()),
        max_abs=float(torch.max(torch.abs(diff)).item()),
        reconstructed=reconstructed,
    )


def make_model_dir(source_model_dir: Path, out_model_dir: Path, checkpoint_name: str, checkpoint: Dict) -> None:
    """Create a new model directory for testing a new checkpoint.

    The existing model folder is left untouched.  We only copy the small files
    needed by test.py and save a brand-new checkpoint in the new folder.
    """
    ensure_dir(out_model_dir)
    for filename in ["config.yaml", "cameras.json", "poses.json"]:
        src = source_model_dir / filename
        if src.exists():
            shutil.copy2(src, out_model_dir / filename)
    torch.save(checkpoint_for_original_render_devices(checkpoint), str(out_model_dir / checkpoint_name))


def move_tensor_tree(value, device: str):
    """Move tensors inside nested containers while preserving Parameters.

    A checkpoint is like a suitcase with smaller bags inside.  This helper walks
    through every bag and moves tensor clothes to the requested device.
    """
    if isinstance(value, torch.nn.Parameter):
        moved = value.detach().to(device)
        return torch.nn.Parameter(moved, requires_grad=value.requires_grad)
    if torch.is_tensor(value):
        return value.detach().to(device)
    if isinstance(value, dict):
        return {k: move_tensor_tree(v, device) for k, v in value.items()}
    if isinstance(value, list):
        return [move_tensor_tree(v, device) for v in value]
    if isinstance(value, tuple):
        return tuple(move_tensor_tree(v, device) for v in value)
    return value


def checkpoint_for_original_render_devices(checkpoint: Dict) -> Dict:
    """Put checkpoint tensors on the same kind of devices as the original model.

    The original saved model expects render-time tensors on CUDA, but keeps
    pose history and skeleton metadata on CPU.  Because our analysis loads the
    checkpoint on CPU, we need to restore that device layout before saving a
    renderable experiment checkpoint.
    """
    if not torch.cuda.is_available():
        return checkpoint
    cpu_top_level = {"all_poses", "t_joints", "joint_parents"}
    out = {}
    for key, value in checkpoint.items():
        if key in cpu_top_level:
            out[key] = move_tensor_tree(value, "cpu")
        else:
            out[key] = move_tensor_tree(value, "cuda")
    return out


def quantize_checkpoint_variant(
    checkpoint: Dict,
    tensor_names: Sequence[str],
    k: int,
    seed: int,
    iterations: int,
    train_sample: int,
    chunk_size: int,
    device: Optional[str],
) -> Tuple[Dict, List[Dict]]:
    """Return a new checkpoint with selected basis tensors replaced."""
    new_checkpoint = dict(checkpoint)
    rows = []
    for name in tensor_names:
        result = quantize_tensor(
            name,
            checkpoint[name],
            k=k,
            seed=seed,
            iterations=iterations,
            train_sample=train_sample,
            chunk_size=chunk_size,
            device=device,
            keep_reconstruction=True,
        )
        new_checkpoint[name] = torch.nn.Parameter(result.reconstructed)
        rows.append(result.to_dict())
    return new_checkpoint, rows


def read_image(path: Path) -> np.ndarray:
    """Read an image as a numpy array."""
    if imageio is not None:
        return imageio.imread(path)
    return np.asarray(Image.open(path))


def psnr(pred: np.ndarray, gt: np.ndarray) -> float:
    """Peak signal-to-noise ratio.  Bigger usually means closer to ground truth."""
    pred_f = pred.astype(np.float32) / 255.0
    gt_f = gt.astype(np.float32) / 255.0
    mse = float(np.mean((pred_f - gt_f) ** 2))
    if mse <= 0:
        return float("inf")
    return -10.0 * math.log10(mse)


def ssim(pred: np.ndarray, gt: np.ndarray) -> float:
    """Structural similarity.  Bigger usually means structures look more alike."""
    if structural_similarity is None:
        return float("nan")
    return float(structural_similarity(gt, pred, channel_axis=-1, data_range=255))


def smaller_for_fast_ssim(pred: np.ndarray, gt: np.ndarray, max_pixels: int = 512 * 512) -> Tuple[np.ndarray, np.ndarray]:
    """Downsample large images by simple stepping before SSIM.

    Full-resolution SSIM can be very slow on large render frames.  For this
    experiment we keep PSNR on the full image, then estimate SSIM on a smaller
    evenly sampled image.  It is like checking every 4th tile on a big floor:
    not every tile, but enough to see whether the pattern changed.
    """
    h, w = pred.shape[:2]
    pixels = h * w
    if pixels <= max_pixels:
        return pred, gt
    step = int(math.ceil(math.sqrt(float(pixels) / float(max_pixels))))
    return pred[::step, ::step], gt[::step, ::step]


def image_metric_rows(render_dir: Path) -> List[Dict]:
    """Measure every result/gt image pair inside one render directory."""
    result_dir = render_dir / "result"
    gt_dir = render_dir / "gt"
    rows = []
    for name in sorted(set(os.listdir(result_dir)).intersection(os.listdir(gt_dir))):
        pred = read_image(result_dir / name)
        gt = read_image(gt_dir / name)
        if pred.ndim == 4:
            pred = pred[0]
        if gt.ndim == 4:
            gt = gt[0]
        pred_small, gt_small = smaller_for_fast_ssim(pred, gt)
        rows.append({"image": name, "psnr": psnr(pred, gt), "ssim": ssim(pred_small, gt_small)})
    return rows


def summarize_metric_rows(rows: Sequence[Dict]) -> Dict:
    """Average per-image metrics into one short row."""
    if not rows:
        return {"num_images": 0, "psnr": float("nan"), "ssim": float("nan"), "lpips": float("nan")}
    return {
        "num_images": len(rows),
        "psnr": float(np.mean([r["psnr"] for r in rows])),
        "ssim": float(np.nanmean([r["ssim"] for r in rows])),
        "lpips": float("nan"),
    }


def run_command(cmd: Sequence[str], cwd: Path, log_path: Path) -> int:
    """Run a command and save its screen text into a log file."""
    ensure_dir(log_path.parent)
    with log_path.open("w", encoding="utf-8") as log:
        log.write("$ " + " ".join(cmd) + "\n\n")
        log.flush()
        proc = subprocess.run(cmd, cwd=str(cwd), stdout=log, stderr=subprocess.STDOUT)
    return int(proc.returncode)


def write_csv(path: Path, rows: Sequence[Dict]) -> None:
    """Save rows as CSV."""
    ensure_dir(path.parent)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    fieldnames = list(rows[0].keys())
    with path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(rows)


def markdown_from_json_report(experiment_dir: Path, out_path: Path) -> None:
    """Combine experiment JSON files into a human-readable Markdown report."""
    baseline_path = experiment_dir / "results" / "basis_size_baseline.json"
    stats_path = experiment_dir / "results" / "codebook_stats.json"
    render_path = experiment_dir / "results" / "render_metrics_codebook.json"

    baseline = json.loads(baseline_path.read_text(encoding="utf-8")) if baseline_path.exists() else {}
    stats = json.loads(stats_path.read_text(encoding="utf-8")) if stats_path.exists() else {}
    render = json.loads(render_path.read_text(encoding="utf-8")) if render_path.exists() else {}

    lines = []
    lines.append("# Stage 5 Basis Codebook Compression Experiment Report")
    lines.append("")
    lines.append(f"- Generated at: {time.strftime('%Y-%m-%d %H:%M:%S')}")
    lines.append(f"- Experiment folder: `{experiment_dir}`")
    lines.append("- Rule followed: only new files were added; existing project code was not edited.")
    lines.append("")

    rows = baseline.get("rows", [])
    total_dense = sum(int(r["bytes"]) for r in rows)
    lines.append("## 1. Dense Stage 5 Basis Size")
    lines.append("")
    lines.append(f"Total Stage 5 basis size: **{bytes_to_mb(total_dense):.2f} MiB**.")
    lines.append("")
    lines.append("| Basis | Shape | Dense MiB |")
    lines.append("| --- | --- | ---: |")
    for r in rows:
        lines.append(f"| {r['name']} | {r['shape']} | {r['mb']:.3f} |")
    lines.append("")

    lines.append("## 2. Codebook Space Results")
    lines.append("")
    all_stats = stats.get("rows", [])
    lines.append("| Basis | K | Dense MiB | Codebook+Index MiB | Compression | MSE |")
    lines.append("| --- | ---: | ---: | ---: | ---: | ---: |")
    for r in all_stats:
        lines.append(
            f"| {r['name']} | {r['k']} | {r['dense_mb']:.3f} | {r['total_mb']:.3f} | "
            f"{r['compression_ratio']:.2f}x | {r['mse']:.6g} |"
        )
    lines.append("")

    variant_rows = stats.get("variant_rows", [])
    if variant_rows:
        lines.append("## 3. Generated Compressed Checkpoints")
        lines.append("")
        lines.append("| Variant | K | Compressed Basis | Dense MiB | Codebook+Index MiB | Compression |")
        lines.append("| --- | ---: | --- | ---: | ---: | ---: |")
        for r in variant_rows:
            lines.append(
                f"| {r['variant']} | {r['k']} | {', '.join(r['basis_names'])} | "
                f"{bytes_to_mb(r['dense_bytes']):.3f} | {bytes_to_mb(r['total_bytes']):.3f} | "
                f"{r['compression_ratio']:.2f}x |"
            )
        lines.append("")

    render_rows = render.get("rows", [])
    if render_rows:
        baseline_metric = next((r for r in render_rows if r["method"] == "baseline"), None)
        lines.append("## 4. Render Metrics")
        lines.append("")
        lines.append("LPIPS is reported as NaN because the server environment does not currently have the `lpips` package.")
        lines.append("")
        lines.append("| Method | Images | PSNR | Delta PSNR | SSIM | Delta SSIM | LPIPS |")
        lines.append("| --- | ---: | ---: | ---: | ---: | ---: | ---: |")
        for r in render_rows:
            d_psnr = r.get("psnr", float("nan")) - baseline_metric.get("psnr", float("nan")) if baseline_metric else float("nan")
            d_ssim = r.get("ssim", float("nan")) - baseline_metric.get("ssim", float("nan")) if baseline_metric else float("nan")
            lines.append(
                f"| {r['method']} | {r.get('num_images', 0)} | {r.get('psnr', float('nan')):.4f} | "
                f"{d_psnr:.4f} | {r.get('ssim', float('nan')):.4f} | {d_ssim:.4f} | {r.get('lpips', float('nan'))} |"
            )
        lines.append("")

    lines.append("## 5. Conclusion")
    lines.append("")
    lines.append(
        "The first-pass evidence should be read as a post-training compression test: "
        "it measures storage and direct rendering impact without fine-tuning. "
        "If SH-only keeps PSNR/SSIM close to baseline while saving clear space, "
        "then Stage 5 basis codebooks are a reasonable direction for later hardware-friendly lookup design."
    )
    lines.append("")

    out_path.write_text("\n".join(lines), encoding="utf-8")

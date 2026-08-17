"""Render a quantized checkpoint with fixed-point runtime simulation enabled."""

from __future__ import annotations

import os
import runpy
import sys
import types
from pathlib import Path

import torch


def install_pytorch3d_stub() -> None:
    try:
        import pytorch3d  # noqa: F401
        return
    except Exception:
        pass
    pytorch3d = types.ModuleType("pytorch3d")
    ops = types.ModuleType("pytorch3d.ops")

    def knn_points(*args, **kwargs):
        raise ImportError("pytorch3d.ops.knn_points is unavailable during render-only evaluation")

    ops.knn_points = knn_points
    pytorch3d.ops = ops
    sys.modules["pytorch3d"] = pytorch3d
    sys.modules["pytorch3d.ops"] = ops


def install_torch_pca_stub() -> None:
    try:
        import torch_pca  # noqa: F401
        return
    except Exception:
        pass
    torch_pca = types.ModuleType("torch_pca")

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

    torch_pca.PCA = PCA
    sys.modules["torch_pca"] = torch_pca


def main() -> None:
    repo_dir = Path("/root/autodl-tmp/mmlphuman")
    experiment_dir = Path("/root/autodl-tmp/mmlphuman/mixed_precision_fixed_point_experiment")
    if str(repo_dir) not in sys.path:
        sys.path.insert(0, str(repo_dir))
    if str(experiment_dir) not in sys.path:
        sys.path.insert(0, str(experiment_dir))
    private_deps = Path("/root/autodl-tmp/mmlphuman/codebook_experiment/deps/python")
    if private_deps.exists() and str(private_deps) not in sys.path:
        sys.path.insert(0, str(private_deps))
    private_bin = private_deps / "bin"
    if private_bin.exists():
        os.environ["PATH"] = str(private_bin) + os.pathsep + os.environ.get("PATH", "")
    os.environ.setdefault("TORCH_EXTENSIONS_DIR", str(experiment_dir / "torch_extensions"))

    install_pytorch3d_stub()
    install_torch_pca_stub()

    scheme = os.environ.get("FIXED_POINT_SCHEME", "baseline")
    if scheme != "baseline":
        from fixed_point_runtime_patch import patch_runtime

        patch_runtime(scheme)

    test_py = repo_dir / "test.py"
    sys.argv = [str(test_py)] + sys.argv[1:]
    runpy.run_path(str(test_py), run_name="__main__")


if __name__ == "__main__":
    main()

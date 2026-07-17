"""Run the original test.py even when pytorch3d is not installed.

The project imports `pytorch3d.ops.knn_points` near the top of
scene/gaussian_model.py.  That function is needed for some training/setup
paths, but this codebook experiment only loads an already trained checkpoint
and renders test frames.  Rendering does not call knn_points.

So this tiny launcher gives Python a harmless placeholder module before it
opens test.py.  It is like putting an empty chair at the table so the import
check is satisfied.  If the code ever truly tries to use knn_points, the
placeholder raises a clear error instead of silently doing the wrong thing.
"""

from __future__ import annotations

import runpy
import sys
import types
from pathlib import Path
import os

import torch


def install_pytorch3d_stub() -> None:
    """Create a tiny fake pytorch3d module only for this process."""
    try:
        import pytorch3d  # noqa: F401
        return
    except Exception:
        pass

    pytorch3d_module = types.ModuleType("pytorch3d")
    ops_module = types.ModuleType("pytorch3d.ops")

    def missing_knn_points(*args, **kwargs):
        raise ImportError("pytorch3d.ops.knn_points is unavailable; rendering should not call it")

    ops_module.knn_points = missing_knn_points
    pytorch3d_module.ops = ops_module
    sys.modules["pytorch3d"] = pytorch3d_module
    sys.modules["pytorch3d.ops"] = ops_module


def install_torch_pca_stub() -> None:
    """Create the small PCA class needed by GaussianModel.prepare_test.

    The missing package normally provides a PCA object.  The math is simple:
    subtract the average pose, find the strongest directions with SVD, project
    into those directions, and later project back.  It is a small calculator,
    not a learned network.
    """
    try:
        import torch_pca  # noqa: F401
        return
    except Exception:
        pass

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


def main() -> None:
    repo_dir = Path("/root/autodl-tmp/mmlphuman")
    experiment_dir = Path("/root/autodl-tmp/mmlphuman/codebook_experiment")
    if str(repo_dir) not in sys.path:
        sys.path.insert(0, str(repo_dir))

    # Keep any just-for-this-experiment Python packages and compiled CUDA
    # helpers inside the experiment folder.  This avoids changing the project
    # environment while still letting gsplat build what it needs.
    private_deps = experiment_dir / "deps" / "python"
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
    os.environ.setdefault("TORCH_EXTENSIONS_DIR", str(experiment_dir / "torch_extensions"))

    install_pytorch3d_stub()
    install_torch_pca_stub()

    test_py = repo_dir / "test.py"
    sys.argv = [str(test_py)] + sys.argv[1:]
    runpy.run_path(str(test_py), run_name="__main__")


if __name__ == "__main__":
    main()

from pathlib import Path

import numpy as np


ROOT = Path("/root/autodl-tmp/dataset/subject02/subject02")


def count_frames(kind: str, cam: int) -> int:
    folder = ROOT / kind / f"cam{cam:02d}"
    if not folder.is_dir():
        return 0
    return len(list(folder.glob("*.jpg")))


def main() -> None:
    print("data_root", ROOT)
    print("calibration", (ROOT / "calibration.json").exists())
    print("smpl_params", (ROOT / "smpl_params.npz").exists())
    grid_path = ROOT / "gaussian" / "lbs_weights_grid.npz"
    print("lbs_grid", grid_path.exists(), grid_path)
    if grid_path.exists():
        z = np.load(grid_path)
        print("grid_shape", z["grid"].shape)
        print("bbox_min", z["bbox_min"])
        print("bbox_max", z["bbox_max"])
    for cam in [0]:
        print(f"cam{cam:02d}", "images", count_frames("images", cam), "masks", count_frames("masks", cam))


if __name__ == "__main__":
    main()

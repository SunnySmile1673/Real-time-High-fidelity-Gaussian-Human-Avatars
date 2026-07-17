import argparse
import json
import math
import os
from os import path
import statistics
import sys
from typing import List

import imageio.v3 as iio
import numpy as np
import torch


ROOT = path.abspath(path.join(path.dirname(__file__), "..", "..", "mmlphuman-master"))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

from scene.gaussian_model import GaussianModel
from utils.smpl_utils import init_smpl_pose


def load_checkpoint(ckpt_path: str) -> GaussianModel:
    init_smpl_pose()
    gaussians = GaussianModel()
    load_data = torch.load(ckpt_path, weights_only=False)
    gaussians.restore(load_data)
    return gaussians


def find_image_shape(data_dir: str) -> tuple[int, int]:
    entries = [e for e in os.listdir(data_dir) if path.isdir(path.join(data_dir, e)) and e != "gaussian"]
    if not entries:
        raise FileNotFoundError(f"No camera folders found under {data_dir}")
    first_cam = sorted(entries)[0]
    first_image = sorted(os.listdir(path.join(data_dir, first_cam)))[0]
    img = iio.imread(path.join(data_dir, first_cam, first_image))
    if img.ndim == 4:
        img = img[0]
    height, width = img.shape[:2]
    return int(height), int(width)


def load_pose_list(pose_path: str, limit: int | None = None) -> List[dict]:
    smpl_params = dict(np.load(pose_path, allow_pickle=True))
    n = len(smpl_params["global_orient"])
    if limit is not None:
        n = min(n, limit)
    pose_list = []
    for frame_id in range(n):
        pose = np.concatenate(
            [
                smpl_params["global_orient"][frame_id],
                smpl_params["body_pose"][frame_id],
                np.zeros(3, dtype=np.float32),
                np.zeros(6, dtype=np.float32),
                smpl_params["left_hand_pose"][frame_id],
                smpl_params["right_hand_pose"][frame_id],
            ],
            axis=0,
        ).astype(np.float32)
        pose_list.append(
            dict(
                pose=pose,
                Th=smpl_params["transl"][frame_id].astype(np.float32),
                Rh=np.eye(3, dtype=np.float32),
            )
        )
    return pose_list


def load_cameras(cameras_json: str, width: int, height: int) -> List[dict]:
    with open(cameras_json, "r", encoding="utf-8") as f:
        cams = json.load(f)
    loaded = []
    for cam in cams:
        loaded.append(
            dict(
                cam_id=int(cam["cam_id"]),
                w2c=torch.as_tensor(np.array(cam["w2c"], dtype=np.float32)).cuda(),
                K=torch.as_tensor(np.array(cam["K"], dtype=np.float32)).cuda(),
                width=width,
                height=height,
            )
        )
    return loaded


@torch.no_grad()
def benchmark_camera(
    gaussians: GaussianModel,
    cam: dict,
    pose_list: List[dict],
    background: torch.Tensor,
    repeats: int,
    warmup_frames: int,
) -> dict:
    for pose in pose_list[:warmup_frames]:
        gaussians.smpl_poses = torch.as_tensor(pose["pose"])
        gaussians.Th = torch.as_tensor(pose["Th"])
        gaussians.Rh = torch.as_tensor(pose["Rh"])
        gaussians.render(cam, background=background)
    torch.cuda.synchronize()

    fps_runs = []
    ms_runs = []
    n_frames = len(pose_list)
    for _ in range(repeats):
        start = torch.cuda.Event(enable_timing=True)
        end = torch.cuda.Event(enable_timing=True)
        start.record()
        for pose in pose_list:
            gaussians.smpl_poses = torch.as_tensor(pose["pose"])
            gaussians.Th = torch.as_tensor(pose["Th"])
            gaussians.Rh = torch.as_tensor(pose["Rh"])
            image, _, _ = gaussians.render(cam, background=background)
            _ = (torch.clamp(image, min=0, max=1.0) * 255).byte().contiguous()
        end.record()
        torch.cuda.synchronize()
        elapsed_ms = float(start.elapsed_time(end))
        fps = n_frames / elapsed_ms * 1000.0
        ms_runs.append(elapsed_ms)
        fps_runs.append(fps)

    return {
        "cam_id": cam["cam_id"],
        "frames": n_frames,
        "warmup_frames": warmup_frames,
        "repeats": repeats,
        "elapsed_ms_runs": ms_runs,
        "fps_runs": fps_runs,
        "fps_mean": float(statistics.mean(fps_runs)),
        "fps_stdev": float(statistics.pstdev(fps_runs)) if len(fps_runs) > 1 else 0.0,
        "elapsed_ms_mean": float(statistics.mean(ms_runs)),
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--ckpt_path", required=True)
    parser.add_argument("--data_dir", required=True)
    parser.add_argument("--cameras_json", required=True)
    parser.add_argument("--pose_path", required=True)
    parser.add_argument("--frames", type=int, default=500)
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--warmup_frames", type=int, default=8)
    parser.add_argument("--cam_ids", type=int, nargs="*", default=[0])
    parser.add_argument("--use_test_pca", action="store_true")
    parser.add_argument("--out_json", required=True)
    args = parser.parse_args()

    torch.backends.cuda.matmul.allow_tf32 = True
    height, width = find_image_shape(args.data_dir)
    pose_list = load_pose_list(args.pose_path, limit=args.frames)
    cams = load_cameras(args.cameras_json, width=width, height=height)
    cam_map = {cam["cam_id"]: cam for cam in cams}

    gaussians = load_checkpoint(args.ckpt_path)
    gaussians.is_test = bool(args.use_test_pca)
    if gaussians.is_test:
        gaussians.prepare_test()
    background = torch.as_tensor(np.array([1.0, 1.0, 1.0], dtype=np.float32)).cuda()

    camera_results = []
    for cam_id in args.cam_ids:
        if cam_id not in cam_map:
            raise KeyError(f"Camera {cam_id} not found in {args.cameras_json}")
        result = benchmark_camera(
            gaussians=gaussians,
            cam=cam_map[cam_id],
            pose_list=pose_list,
            background=background,
            repeats=args.repeats,
            warmup_frames=args.warmup_frames,
        )
        camera_results.append(result)
        print(
            f"cam {cam_id}: fps_mean={result['fps_mean']:.3f}, "
            f"fps_stdev={result['fps_stdev']:.3f}, elapsed_ms_mean={result['elapsed_ms_mean']:.3f}"
        )

    summary = {
        "ckpt_path": path.abspath(args.ckpt_path),
        "data_dir": path.abspath(args.data_dir),
        "cameras_json": path.abspath(args.cameras_json),
        "pose_path": path.abspath(args.pose_path),
        "frames": len(pose_list),
        "repeats": args.repeats,
        "warmup_frames": args.warmup_frames,
        "image_width": width,
        "image_height": height,
        "device_name": torch.cuda.get_device_name(0) if torch.cuda.is_available() else "cpu",
        "torch_version": torch.__version__,
        "cuda_available": torch.cuda.is_available(),
        "use_test_pca": bool(args.use_test_pca),
        "camera_results": camera_results,
        "fps_mean_over_cameras": float(statistics.mean([r["fps_mean"] for r in camera_results])),
        "fps_min_over_cameras": float(min(r["fps_mean"] for r in camera_results)),
        "fps_max_over_cameras": float(max(r["fps_mean"] for r in camera_results)),
    }

    os.makedirs(path.dirname(args.out_json), exist_ok=True)
    with open(args.out_json, "w", encoding="utf-8") as f:
        json.dump(summary, f, ensure_ascii=False, indent=2)
    print(json.dumps(summary, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()

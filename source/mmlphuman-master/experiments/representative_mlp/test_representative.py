import json
import os
from argparse import ArgumentParser
from os import path
import sys
import time
import types

import numpy as np
from omegaconf import OmegaConf
import torch
from torch.utils.data import DataLoader
from tqdm import tqdm

try:
    import imageio.v3 as iio
except Exception:
    iio = None
    from PIL import Image

ROOT = path.abspath(path.join(path.dirname(__file__), "..", ".."))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

try:
    import pytorch3d  # noqa: F401
except Exception:
    pytorch3d_module = types.ModuleType("pytorch3d")
    ops_module = types.ModuleType("pytorch3d.ops")

    def _missing_knn_points(*args, **kwargs):
        raise ImportError("pytorch3d is required only for training/create_from_pcd, not representative inference tests")

    ops_module.knn_points = _missing_knn_points
    pytorch3d_module.ops = ops_module
    sys.modules["pytorch3d"] = pytorch3d_module
    sys.modules["pytorch3d.ops"] = ops_module

from scene.dataset import data_to_cam, get_dataset_type
from scene.net_vis import load_model
from utils.config_utils import Config
from utils.smpl_utils import init_smpl_pose
from experiments.representative_mlp.representative_inference import attach_representative_inference


def imwrite(file_path, image):
    if iio is not None:
        iio.imwrite(file_path, image)
    else:
        Image.fromarray(np.squeeze(image)).save(file_path)


def testing_dataset(gaussians, out_dir, dataset, background):
    test_dataloader = DataLoader(
        dataset=dataset,
        batch_size=1,
        shuffle=False,
        num_workers=8,
        pin_memory=True,
    )

    for k in ["gt", "result", "mask"]:
        os.makedirs(path.join(out_dir, k), exist_ok=True)

    torch.cuda.synchronize()
    tic = time.perf_counter()
    frame_count = 0
    for cam in tqdm(test_dataloader):
        cam = data_to_cam(cam, non_blocking=False)
        frame_id = cam["frame_id"]
        gaussians.smpl_poses = cam["pose"]
        gaussians.Th, gaussians.Rh = cam["Th"], cam["Rh"]

        image, alpha, info = gaussians.render(cam, background=background)
        torch.cuda.synchronize()
        frame_count += 1

        image = (torch.clamp(image, min=0, max=1.0) * 255).byte().contiguous().cpu().numpy()

        image_gt = cam["image"]
        image_gt[~cam["mask"]] = background
        image_gt = (image_gt * 255).byte().contiguous().cpu().numpy()
        mask = cam["mask"].byte().contiguous().cpu().numpy() * 255

        imwrite(path.join(out_dir, f"gt/{frame_id:08d}.png"), image_gt)
        imwrite(path.join(out_dir, f"result/{frame_id:08d}.png"), image)
        imwrite(path.join(out_dir, f"mask/{frame_id:08d}.png"), mask)

    torch.cuda.synchronize()
    elapsed = time.perf_counter() - tic
    fps = frame_count / elapsed if elapsed > 0 else 0.0
    fps_summary = {"frames": frame_count, "elapsed_sec": elapsed, "fps": fps}
    with open(path.join(out_dir, "fps_summary.json"), "w", encoding="utf-8") as f:
        json.dump(fps_summary, f, indent=2)
    print(f"Rendered {frame_count} frames in {elapsed:.3f}s, FPS={fps:.4f}")


@torch.no_grad()
def testing(args: Config, share_mode: str):
    init_smpl_pose()

    gaussians = load_model(args.model_dir)
    gaussians.is_test = args.test.is_test
    if gaussians.is_test:
        gaussians.prepare_test()
    attach_representative_inference(
        gaussians,
        data_dir=args.data_dir,
        share_mode=share_mode,
        metadata_path=path.join(args.out_dir, "representative_ids.json"),
    )
    background = torch.as_tensor(np.array(args.background)).float().cuda()

    test_frame_ids = np.arange(
        args.test.begin_ith_frame,
        args.test.begin_ith_frame + args.test.frame_interval * args.test.num_frame,
        args.test.frame_interval,
    ).tolist()
    test_cam_ids = np.array(args.test.cam_ids).tolist()

    if args.test.cam_path is not None or args.test.pose_path is not None:
        raise NotImplementedError("representative test script currently supports dataset evaluation only")

    DatasetType = get_dataset_type(args.data_dir)
    testset = DatasetType(
        datadir=args.data_dir,
        frame_ids=test_frame_ids,
        cam_ids=test_cam_ids,
        background=np.array(args.background),
        image_scaling=args.image_scaling,
    )
    testing_dataset(gaussians, args.out_dir, testset, background)


if __name__ == "__main__":
    parser = ArgumentParser(description="Representative MLP testing")
    parser.add_argument("--config", type=str, default="")
    parser.add_argument("--model_dir", type=str, default="")
    parser.add_argument("--out_dir", type=str, default="")
    parser.add_argument("--data_dir", type=str, default="")
    parser.add_argument("--share_mode", choices=["baseline", "medium", "aggressive"], required=True)
    parser.add_argument("--test", action="store_true")
    pargs = parser.parse_args(sys.argv[1:])

    args = OmegaConf.load(pargs.config)
    args.data_dir, args.out_dir, args.model_dir = pargs.data_dir, pargs.out_dir, pargs.model_dir
    args.test.cam_path, args.test.pose_path = None, None
    args.test.is_test, args.test.test_speed = pargs.test, False
    torch.backends.cuda.matmul.allow_tf32 = True
    testing(args, pargs.share_mode)

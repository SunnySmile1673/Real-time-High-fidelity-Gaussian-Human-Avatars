"""Prepare/validate ZZR baseline assets. Never runs training or optimizer steps."""
import argparse
import json
import re
from pathlib import Path
import shutil
import sys

import numpy as np
from omegaconf import OmegaConf

ROOT = Path('/root/autodl-tmp')
BASE = ROOT / 'code/baseline'
sys.path.insert(0, str(BASE))
CONFIG = BASE / 'avatarrex_22010710_20k/config.yaml'


def prepare(cfg):
    import open3d as o3d
    from utils.graphics_utils import rand_point_on_mesh
    from utils.general_utils import storePly, fetchPly
    data = Path(cfg.data_dir)
    folder = data / 'gaussian'
    folder.mkdir(exist_ok=True)
    target = folder / 'template.ply'
    if not target.exists():
        shutil.copy2(data / 'template.ply', target)
    target = folder / 'lbs_weights_grid.npz'
    if not target.exists():
        # Published AvatarReX diff_weight_volume is already in XYZ order;
        # preserve it and its canonical bounds, without re-interpolation.
        with np.load(data / 'cano_weight_volume.npz') as src:
            grid = src['diff_weight_volume'].astype(np.float32)
            bounds = src['volume_bounds'].astype(np.float32)
        assert grid.ndim == 4 and grid.shape[-1] == 55
        assert np.isfinite(grid).all() and np.all(bounds[1] > bounds[0])
        dims = np.array(grid.shape[:3], dtype=np.int64)
        tmp = folder / 'lbs_weights_grid.pending.npz'
        np.savez(tmp, grid=grid, bbox_min=bounds[0], bbox_max=bounds[1],
                 grid_dims=dims, grid_resolution=np.float32((bounds[1, 0]-bounds[0, 0])/(dims[0]-1)))
        tmp.rename(target)
    target = folder / 'init_body_points.ply'
    if not target.exists():
        np.random.seed(cfg.seed)
        o3d.utility.random.seed(cfg.seed)
        mesh = o3d.io.read_triangle_mesh(str(folder / 'template.ply'))
        assert len(mesh.vertices) and len(mesh.triangles)
        xyz = rand_point_on_mesh(np.asarray(mesh.vertices), np.asarray(mesh.triangles), pts_num=20000)
        assert xyz.shape == (20000, 3) and np.isfinite(xyz).all()
        storePly(str(target), xyz, np.zeros_like(xyz))
    xyz = np.asarray(fetchPly(str(target))[0])
    assert xyz.shape == (20000, 3), 'Existing point cache is not 20000; refusing to overwrite it.'
    assert np.isfinite(xyz).all()
    print('ASSETS_READY: 20000 points, template and canonical LBS volume', flush=True)


def check(cfg):
    from scene.dataset import AVRexDataset
    from utils.general_utils import fetchPly
    data = Path(cfg.data_dir)
    errors, stats = [], {}
    assert cfg.iterations == 120000 and cfg.init_num_gs == 20000
    assert cfg.num_verts == 10000 and cfg.num_features == 300
    for name in ['calibration_full.json', 'smpl_params.npz', 'gaussian/template.ply',
                 'gaussian/lbs_weights_grid.npz', 'gaussian/init_body_points.ply']:
        if not (data / name).is_file():
            errors.append('Missing: ' + str(data / name))
    if (data / 'gaussian/init_body_points.ply').is_file():
        xyz = np.asarray(fetchPly(str(data / 'gaussian/init_body_points.ply'))[0])
        if xyz.shape != (20000, 3) or not np.isfinite(xyz).all():
            errors.append('Invalid Gaussian point cache')
    if (data / 'calibration_full.json').is_file() and (data / 'smpl_params.npz').is_file():
        try:
            declared = set()
            for manifest in ['missing_img_files.txt', 'missing_msk_files.txt']:
                if (data / manifest).is_file():
                    text = (data / manifest).read_text().replace('\\', '/')
                    declared.update(re.findall(r'\d{8}/(?:mask/pha/)?\d{8}\.jpg', text))
            cams = AVRexDataset.load_cams_data(str(data))
            poses = AVRexDataset.load_pose_data(str(data))
            for split, ids, start, count, interval in [
                ('train', cfg.train_cam_ids, cfg.begin_ith_frame, cfg.num_train_frame, cfg.frame_interval),
                ('test', cfg.test.cam_ids, cfg.test.begin_ith_frame, cfg.test.num_frame, cfg.test.frame_interval)]:
                frames = list(range(start, start + count * interval, interval))
                if max(ids) >= len(cams):
                    errors.append(split + ': camera index outside calibration'); continue
                if max(frames) >= len(poses['pose']):
                    errors.append(split + ': insufficient SMPL pose frames'); continue
                missing, documented = [], []
                for camid in ids:
                    cam = cams[camid]
                    if not all(np.isfinite(cam[k]).all() for k in ['K', 'w2c', 'D']):
                        errors.append('Invalid calibration: ' + cam['name'])
                    for frame in frames:
                        image = f'{cam["name"]}/{frame:08d}.jpg'
                        mask = f'{cam["name"]}/mask/pha/{frame:08d}.jpg'
                        for rel in [image, mask]:
                            if not (data / rel).is_file():
                                (documented if rel in declared or image in declared else missing).append(rel)
                stats[split] = dict(expected_pairs=len(ids)*len(frames), missing_files=len(missing), documented_missing_files=len(documented), examples=missing[:10])
                if missing: errors.append(f'{split}: {len(missing)} missing RGB/mask files')
                else:
                    ds = AVRexDataset(str(data), frames, list(ids), image_scaling=cfg.image_scaling)
                    assert len(ds) > 0
                    assert set(cam for frame, cam in ds.indices) == set(ids), 'An entire camera is missing'
                    stats[split]['actual_pairs'] = len(ds)
                    for idx in sorted(set([0, len(ds)//2, len(ds)-1])):
                        row = ds[idx]
                        assert row['image'].shape[:2] == row['mask'].shape
                        assert row['mask'].any() and np.isfinite(row['image'].numpy()).all()
            for k, value in poses.items():
                if not np.isfinite(value).all(): errors.append('Invalid pose values: ' + k)
        except Exception as exc:
            errors.append(f'Dataset read failed: {exc}')
    report = dict(ready=not errors, training_started=False, data_dir=str(data), config=str(CONFIG), stats=stats, errors=errors)
    report_path = BASE / 'avatarrex_22010710_20k/preflight.json'
    report_path.write_text(json.dumps(report, indent=2))
    print(json.dumps(report, indent=2), flush=True)
    return not errors


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--check-only', action='store_true')
    args = parser.parse_args()
    cfg = OmegaConf.load(CONFIG)
    if not args.check_only: prepare(cfg)
    sys.exit(0 if check(cfg) else 2)

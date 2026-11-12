"""ZZR entry using the existing baseline's fixed-20k training and resume logic."""
import os
from pathlib import Path
import runpy
import sys

BASE = Path('/root/autodl-tmp/code/baseline')
os.chdir(BASE)
sys.path.insert(0, str(BASE))
from prepare_avatarrex_zzr import CONFIG, check
from omegaconf import OmegaConf

if __name__ == '__main__':
    cfg = OmegaConf.load(CONFIG)
    if not check(cfg):
        raise SystemExit('Dataset preflight failed; no training started.')
    output = Path(cfg.out_dir)
    if (output / 'config.yaml').exists():
        old = OmegaConf.load(output / 'config.yaml')
        for key in ['data_dir', 'iterations', 'init_num_gs', 'num_verts', 'num_features',
                    'train_cam_ids', 'num_train_frame', 'begin_ith_frame', 'frame_interval',
                    'image_scaling', 'seed', 'position_lr', 'encoder_lr', 'iteration_lpips']:
            if old[key] != cfg[key]:
                raise SystemExit(f'Resume configuration mismatch: {key}')
    sys.argv = ['train_white_jacket_20k.py', '--config', str(CONFIG),
                '--data_dir', cfg.data_dir, '--out_dir', cfg.out_dir,
                '--ip', cfg.ip, '--port', str(cfg.port)]
    runpy.run_path(str(BASE / 'train_white_jacket_20k.py'), run_name='__main__')

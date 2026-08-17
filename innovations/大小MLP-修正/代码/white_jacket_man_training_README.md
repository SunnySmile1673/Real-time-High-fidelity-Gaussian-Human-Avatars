# white jacket man training files

Server data root:

```text
/root/autodl-tmp/dataset/subject02/subject02
```

Training asset folder:

```text
/root/autodl-tmp/dataset/subject02/white_jacket_man_training
```

Checkpoint output folder:

```text
/root/autodl-tmp/models/white_jacket_man_full
```

The checkpoint folder is parallel to:

```text
/root/autodl-tmp/models/avrex_lbn1_full
```

## Important checks

Before training, the dataset must have:

```text
/root/autodl-tmp/dataset/subject02/subject02/calibration.json
/root/autodl-tmp/dataset/subject02/subject02/smpl_params.npz
/root/autodl-tmp/dataset/subject02/subject02/gaussian/lbs_weights_grid.npz
```

If `lbs_weights_grid.npz` is missing, generate it with:

```bash
cd /root/autodl-tmp/mmlphuman

/root/miniconda3/envs/mmlphuman/bin/python script/gen_weight_volume.py \
  --data_dir /root/autodl-tmp/dataset/subject02/subject02 \
  --smpl_path ./smpl_model/smplx/SMPLX_NEUTRAL.npz
```

## Current-server cam00-only training

This is runnable with the current server data, but it is not the recommended final model.

```bash
mkdir -p /root/autodl-tmp/models/white_jacket_man_full

cd /root/autodl-tmp/mmlphuman

nohup /root/miniconda3/envs/mmlphuman/bin/python train.py \
  --config /root/autodl-tmp/dataset/subject02/white_jacket_man_training/configs/white_jacket_man_120k_cam00.yaml \
  --data_dir /root/autodl-tmp/dataset/subject02/subject02 \
  --out_dir /root/autodl-tmp/models/white_jacket_man_full \
  --port 23666 \
  > /root/autodl-tmp/models/white_jacket_man_full/train_120k_cam00.log 2>&1 &
```

## Recommended multiview training

Use this after uploading at least these cameras for both `images` and `masks`:

```text
cam00, cam01, cam02, cam03, cam04, cam05, cam06, cam07,
cam09, cam10, cam11, cam12, cam14, cam15
```

```bash
mkdir -p /root/autodl-tmp/models/white_jacket_man_full

cd /root/autodl-tmp/mmlphuman

nohup /root/miniconda3/envs/mmlphuman/bin/python train.py \
  --config /root/autodl-tmp/dataset/subject02/white_jacket_man_training/configs/white_jacket_man_120k_multiview.yaml \
  --data_dir /root/autodl-tmp/dataset/subject02/subject02 \
  --out_dir /root/autodl-tmp/models/white_jacket_man_full \
  --port 23666 \
  > /root/autodl-tmp/models/white_jacket_man_full/train_120k_multiview.log 2>&1 &
```

Monitor:

```bash
tail -f /root/autodl-tmp/models/white_jacket_man_full/train_120k_multiview.log
```

Expected 120k checkpoint:

```text
/root/autodl-tmp/models/white_jacket_man_full/chkpnt120000.pth
```

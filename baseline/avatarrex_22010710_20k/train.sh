#!/usr/bin/env bash
set -euo pipefail
BASE=/root/autodl-tmp/code/baseline
TASK=$BASE/avatarrex_22010710_20k
OUT=/root/autodl-tmp/experiment_data/models/avatarrex_22010710_20k
cd "$BASE"
exec 9>"$OUT/.training.lock"
flock -n 9 || { echo 'Training already active'; exit 1; }
export PATH=/root/miniconda3/envs/mmlphuman/bin:$PATH
export CUDA_VISIBLE_DEVICES=0 OMP_NUM_THREADS=8 MKL_NUM_THREADS=8 MAX_JOBS=4
export TORCH_EXTENSIONS_DIR=/root/.cache/torch_extensions
export TORCH_HOME=/root/autodl-tmp/experiment_data/pretrained/torch
export PYTHONUNBUFFERED=1
trap 'rc=$?; echo "JOB_EXIT=$rc $(date -Is)"; exit "$rc"' EXIT
echo "JOB_START $(date -Is)"
python "$TASK/prepare_assets.py"
echo "TRAIN_START $(date -Is)"
python -u train_white_jacket_20k.py --config "$TASK/config.yaml" --data_dir /root/autodl-tmp/experiment_data/datasets/avatarrex_22010710 --out_dir "$OUT" --ip 127.0.0.1 --port 23669

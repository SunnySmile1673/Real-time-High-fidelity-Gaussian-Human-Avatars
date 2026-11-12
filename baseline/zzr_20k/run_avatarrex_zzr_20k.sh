#!/usr/bin/env bash
set -euo pipefail
BASE=/root/autodl-tmp/code/baseline
TASK="$BASE/zzr_20k"
OUT=/root/autodl-tmp/experiment_data/models/avatarrex_zzr_20k
source /root/miniconda3/etc/profile.d/conda.sh
conda activate mmlphuman
cd "$BASE"
export CUDA_VISIBLE_DEVICES="${CUDA_VISIBLE_DEVICES:-0}"
export OMP_NUM_THREADS=8 MKL_NUM_THREADS=8 MAX_JOBS=4
export TORCH_EXTENSIONS_DIR=/root/.cache/torch_extensions
export TORCH_HOME=/root/autodl-tmp/experiment_data/pretrained/torch
export PYTHONUNBUFFERED=1
case "${1:-check}" in
  prepare) exec python "$TASK/prepare_avatarrex_zzr.py" ;;
  check) exec python "$TASK/prepare_avatarrex_zzr.py" --check-only ;;
  train)
    mkdir -p "$OUT"
    exec 9>"$OUT/.training.lock"
    flock -n 9 || { echo 'Another ZZR training process holds the lock.'; exit 1; }
    exec python "$TASK/train_avatarrex_zzr_20k.py"
    ;;
  start)
    python "$TASK/prepare_avatarrex_zzr.py" --check-only
    mkdir -p "$OUT"
    LOG="$OUT/train_$(date +%Y%m%d_%H%M%S).log"
    nohup bash "$TASK/run_avatarrex_zzr_20k.sh" train >"$LOG" 2>&1 < /dev/null &
    echo "PID=$! LOG=$LOG"
    ;;
  *) echo "Usage: $0 {prepare|check|train|start}"; exit 1 ;;
esac

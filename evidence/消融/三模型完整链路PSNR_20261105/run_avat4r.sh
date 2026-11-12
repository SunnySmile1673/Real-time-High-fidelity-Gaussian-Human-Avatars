#!/bin/bash
set -euo pipefail
P=/root/autodl-tmp/avatar_frontend
export PYTHONPATH=/tmp/psnr_extra:/root/miniconda3/envs/mmlphuman/lib/python3.10/site-packages:$P/ours/render_deps/gt_eval
export PATH=$P/envs/ours/bin:/usr/local/cuda/bin:/usr/bin:/bin
export TORCH_CUDA_ARCH_LIST=8.9
export MAX_JOBS=2
export TORCH_EXTENSIONS_DIR=/tmp/psnr_torch_extensions
mkdir -p /tmp/full_psnr_20261105
$P/envs/ours/bin/python /tmp/prepare_avat4r.py
for subject in black white; do
  $P/envs/ours/bin/python -u /tmp/evaluate_full.py "$subject" > /tmp/full_psnr_20261105/$subject.log 2>&1
done
echo COMPLETE_AVAT4R

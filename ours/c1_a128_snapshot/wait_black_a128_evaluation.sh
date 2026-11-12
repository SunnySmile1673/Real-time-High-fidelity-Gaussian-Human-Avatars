#!/bin/bash
set -euo pipefail
LOG=/root/autodl-tmp/experiment_data/models/avrex_lbn1_full/a128_training_20261103/train.log
while ! grep -q FIXED_TRAINING_COMPLETE "$LOG"; do
 if ! pgrep -f '^/root/miniconda3/envs/mmlphuman/bin/python /tmp/black_a128_20261103/train_black_a128_fixed.py' > /dev/null; then
  echo TRAINING_STOPPED_BEFORE_COMPLETION
  exit 1
 fi
 sleep 5
done
bash /tmp/black_a128_20261103/run_black_a128_evaluation.sh

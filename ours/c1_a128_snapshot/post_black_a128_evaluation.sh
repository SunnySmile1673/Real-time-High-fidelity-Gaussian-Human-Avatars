#!/bin/bash
set -euo pipefail
cd /tmp/black_a128_20261103
LOG=/root/autodl-tmp/experiment_data/models/avrex_lbn1_full/a128_training_20261103/evaluation_pipeline.log
while ! grep -q BLACK_A128_ALL_SOFTWARE_COMPLETE "$LOG"; do
 if ! pgrep -f '^bash /tmp/black_a128_20261103/run_black_a128_evaluation.sh' > /dev/null; then
  echo MAIN_EVALUATION_STOPPED_BEFORE_COMPLETION
  exit 1
 fi
 sleep 5
done
PY=/root/miniconda3/envs/mmlphuman/bin/python
for config in Full_K4 Full_K2 Full_K8 Temporal_only; do
 "$PY" diagnose_black_a128_quantization.py --case "$config" > "results/${config}_quantization.log" 2>&1
done
"$PY" capture_black_a128_environment.py
echo BLACK_A128_POST_DIAGNOSTICS_COMPLETE

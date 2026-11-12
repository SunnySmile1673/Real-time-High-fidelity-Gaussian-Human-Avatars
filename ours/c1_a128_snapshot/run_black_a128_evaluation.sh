#!/bin/bash
set -euo pipefail
cd /tmp/black_a128_20261103
PY=/root/miniconda3/envs/mmlphuman/bin/python
"$PY" freeze_black_a128.py
for config in Original Compact Gate_q0 Gate_q25 Compact_Gate Gate_q70 Gate_q475 Hold_K4 Bone_K4 Full_K4 Full_K2 Full_K8 Temporal_only; do
 "$PY" evaluate_black_a128.py --case "$config" > "results/${config}.log" 2>&1
done
"$PY" -c "from pathlib import Path; import shutil; shutil.copy2('results/Full_K4_bank8.pt.gz','/root/autodl-tmp/experiment_data/models/avrex_lbn1_full/v11_K4_a128_bank8.pt.gz')"
echo BLACK_A128_ALL_SOFTWARE_COMPLETE

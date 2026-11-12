#!/bin/bash
set -euo pipefail
cd /tmp/black_a128_20261103
PY=/root/miniconda3/envs/mmlphuman/bin/python
for config in Original Compact Gate_q0 Gate_q25 Compact_Gate Gate_q70 Gate_q475 Hold_K4 Bone_K4 Full_K4 Full_K2 Full_K8 Temporal_only; do
 "$PY" retime_black_a128_rgb.py --case "$config" > "results/${config}_rgb_r4.log" 2>&1
done
echo ALL_RGB_R4_COMPLETE

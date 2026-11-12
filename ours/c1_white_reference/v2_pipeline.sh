#!/bin/bash
set -e
cd /tmp/v2_eval_20261101
while kill -0 8303 2>/dev/null; do sleep 5; done
PY=/root/miniconda3/envs/mmlphuman/bin/python
$PY v2_runner_final.py --section b1 > b1_final.log 2>&1
$PY v2_runner_final.py --section b1 --model white_jacket_a40 --retime --configs Original Compact > retime.log 2>&1
$PY v2_share_baseline.py
$PY v2_runner_final.py --section b2 > b2.log 2>&1
echo ALL_SOFTWARE_SECTIONS_COMPLETE

#!/usr/bin/env bash
set -euo pipefail

cd /root/autodl-tmp/mmlphuman
export PATH=/root/miniconda3/bin:$PATH
PY=/root/miniconda3/bin/python
EXP=experiments/representative_mlp
MODEL=./exp_baseline
DATA=../avatarrex_lbn1

rm -rf render_baseline render_representative_medium render_representative_aggressive

$PY $EXP/test_representative.py \
  --config config/avrex_lbn1.yaml \
  --model_dir "$MODEL" \
  --out_dir ./render_baseline \
  --data_dir "$DATA" \
  --share_mode baseline

$PY $EXP/test_representative.py \
  --config $EXP/config_representative_medium.yaml \
  --model_dir "$MODEL" \
  --out_dir ./render_representative_medium \
  --data_dir "$DATA" \
  --share_mode medium

$PY $EXP/test_representative.py \
  --config $EXP/config_representative_aggressive.yaml \
  --model_dir "$MODEL" \
  --out_dir ./render_representative_aggressive \
  --data_dir "$DATA" \
  --share_mode aggressive

$PY $EXP/count_representative_params.py --out_csv $EXP/param_counts.csv
$PY $EXP/eval_render_metrics.py \
  --model_dir "$MODEL" \
  --data_dir "$DATA" \
  --baseline_dir ./render_baseline \
  --medium_dir ./render_representative_medium \
  --aggressive_dir ./render_representative_aggressive \
  --out_csv $EXP/render_metrics.csv

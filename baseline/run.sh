#!/bin/bash
set -e
cd /root/autodl-tmp/code/baseline
export TORCH_HOME=/root/autodl-tmp/experiment_data/pretrained/torch
export TORCH_EXTENSIONS_DIR=/root/.cache/torch_extensions
export PATH=/root/miniconda3/envs/mmlphuman/bin:$PATH
exec /root/miniconda3/envs/mmlphuman/bin/python "$@"

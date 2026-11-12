#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
train_pid=$1
python=/root/miniconda3/envs/mmlphuman/bin/python
for suffix in 0714 0716; do
    until grep -qx "TRAIN_DONE 2201${suffix}" train_queue.log; do
        if ! kill -0 "$train_pid" 2>/dev/null; then
            grep -qx "TRAIN_DONE 2201${suffix}" train_queue.log && break
            echo "Training stopped before 2201${suffix} completed."
            exit 1
        fi
        sleep 10
    done
    "$python" -u evaluate_zzr.py "$suffix" > "eval_${suffix}.log" 2>&1
done
echo EVALUATION_QUEUE_COMPLETE

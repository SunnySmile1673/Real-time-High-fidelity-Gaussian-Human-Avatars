#!/bin/bash
set -e
cd /tmp/v2_eval_20261101
while kill -0 12490 2>/dev/null; do sleep 5; done
PY=/root/miniconda3/envs/mmlphuman/bin/python
$PY v2_production_timing.py > production.log 2>&1
$PY v2_test_diagnostics.py --section b2 > diagnostic_b2.log 2>&1
$PY v2_parity.py > parity.log 2>&1
$PY v2_environment.py > environment.log 2>&1
tar -czf v2_sources.tar.gz -- *.py *.sh
echo SERVER_MEASUREMENTS_COMPLETE

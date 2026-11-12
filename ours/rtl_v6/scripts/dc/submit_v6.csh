#!/bin/csh -f
set here = `dirname "$0"`
cd "$here/../.."
if ($status != 0) exit 2
mkdir -p build/dc
bsub -q centos8 -n 1 -oo "build/dc/lsf_%J.log" csh scripts/dc/run_v6.csh
exit $status

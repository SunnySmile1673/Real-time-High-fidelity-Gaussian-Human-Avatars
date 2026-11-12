#!/bin/csh -f
set here = `dirname "$0"`
cd "$here/../.."
if ($status != 0) exit 2
module load syn/202009
if ($status != 0) exit 3
mkdir -p build/dc
set stamp = `date +%Y%m%dT%H%M%S`
/usr/bin/time -v -o "build/dc/resources_${stamp}_$$.txt" dc_shell -f 0412DGStop_syn_v6_sram.tcl
set rc = $status
exit $rc

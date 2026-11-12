#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
launch_dir="build/dc/launcher_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$launch_dir"
/usr/bin/time -v -o "$launch_dir/process_resources.txt" \
  dc_shell -f ./0412DGStop_syn_v5_sram.tcl 2>&1 | tee "$launch_dir/console.log"

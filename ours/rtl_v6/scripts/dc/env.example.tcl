# Copy to env.tcl; all paths must refer to licensed compatible real libraries.
set STD_DBS {} ;# required target standard cell DBs
set SRAM_DBS {} ;# required two memory DBs at selected compatible corner
set ENV_SDC {} ;# required IO delay/load/transition/uncertainty file, core clock is 2ns
set ENABLE_CLOCK_GATING 0 ;# baseline comparison with previous server run; set 1 for a separate gated run
set ICG_SETUP {} ;# required only when ENABLE_CLOCK_GATING=1
set MAX_CORES 1 ;# match the resources allocated by the scheduler
set POWER_ACTIVITY_TCL {} ;# optional reviewed SAIF/activity annotation script for the current mapped design
set LIB_CORNER {} ;# required process / voltage / temperature description
# Optional sampled GLS: TOP_PARAMETERS must match executed-case top parameters.

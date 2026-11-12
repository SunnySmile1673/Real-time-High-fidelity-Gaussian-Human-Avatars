# From the project root: dc_shell -f 0412DGStop_syn_v6_sram.tcl
set project_root [file dirname [file normalize [info script]]]
# Production entry: use this package's server configuration and full-chip top.
set env(SKEGS_DC_ENV) [file join $project_root scripts dc env.tcl]
unset -nocomplain env(SKEGS_DC_TOP) env(SKEGS_DC_SAMPLED_GLS)
source [file join $project_root scripts dc run_synth.tcl]

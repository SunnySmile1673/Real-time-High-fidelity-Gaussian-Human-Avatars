# External ModelSim. Run in an ASCII staged executed-case workspace.
onerror {quit -code 1 -f}
transcript file gls_sdf.log
transcript on
foreach n {SRAM_MODELS CASE_TB CASE_INCLUDES CASE_DEFINES NETLIST STD_MODELS SDF_FILE} {
 if {![info exists env($n)] || $env($n) eq ""} {error "Missing $n"}
}
if {[string match *SKEGS_SRAM_BEHAVIORAL* $env(CASE_DEFINES)]} {error "Behavioral SRAM forbidden"}
if {[string match *TSMC_CM_UNIT_DELAY* $env(CASE_DEFINES)]} {error "Unit delay forbidden in SDF"}
vlib work
eval vlog -vlog01compat  $env(CASE_DEFINES) $env(CASE_INCLUDES) $env(SRAM_MODELS) $env(STD_MODELS) $env(NETLIST) $env(CASE_TB)
vsim -sdfmax /tb_full_chain/dut=$env(SDF_FILE) work.tb_full_chain
run -all
quit -f

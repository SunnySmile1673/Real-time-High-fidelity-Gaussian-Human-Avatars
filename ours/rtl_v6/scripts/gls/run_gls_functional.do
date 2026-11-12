# External ModelSim. Run in an ASCII staged executed-case workspace.
onerror {quit -code 1 -f}
transcript file gls_functional.log
transcript on
foreach n {SRAM_MODELS CASE_TB CASE_INCLUDES CASE_DEFINES NETLIST STD_MODELS } {
 if {![info exists env($n)] || $env($n) eq ""} {error "Missing $n"}
}
if {[string match *SKEGS_SRAM_BEHAVIORAL* $env(CASE_DEFINES)]} {error "Behavioral SRAM forbidden"}

vlib work
eval vlog -vlog01compat +define+TSMC_CM_UNIT_DELAY $env(CASE_DEFINES) $env(CASE_INCLUDES) $env(SRAM_MODELS) $env(STD_MODELS) $env(NETLIST) $env(CASE_TB)
vsim  work.tb_full_chain
run -all
quit -f

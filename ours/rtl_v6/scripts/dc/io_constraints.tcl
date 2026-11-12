# Preserve the v4 initial IO budget; core_clk is created at 2 ns by run_synth.tcl.
# Time and load values use the selected libraries' units.
set_dont_touch_network [get_clocks core_clk]
set_clock_uncertainty -setup 0.10 [get_clocks core_clk]
set_clock_transition 0.10 [get_clocks core_clk]

# Synchronous reset: retain timing checks and the original IO delay budget.
set_drive 0 [get_ports rst_n]
set_ideal_network [get_ports rst_n]
set_max_fanout 32 [current_design]

set pure_inputs [remove_from_collection [all_inputs] [get_ports clk]]
set pure_outputs [all_outputs]
set_input_delay -clock core_clk -max 0.40 $pure_inputs
set_input_delay -clock core_clk -min 0.20 $pure_inputs
set_output_delay -clock core_clk -max 0.40 $pure_outputs
set_output_delay -clock core_clk -min 0.20 $pure_outputs
set_load 0.05 $pure_outputs

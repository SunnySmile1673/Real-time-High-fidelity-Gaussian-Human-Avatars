# Catch all configuration/tool-stage errors and propagate a nonzero DC exit.
if {[catch {
# External DC only; never read vendor simulation .v or interface stubs.
set root [file normalize [file join [file dirname [info script]] ../..]]
source [file join $root scripts dc env.tcl]
foreach name {STD_DBS SRAM_DBS ENV_SDC LIB_CORNER} {
 if {![info exists $name] || [set $name] eq ""} {error "Missing external configuration: $name"}
}
if {![info exists ENABLE_CLOCK_GATING]} {set ENABLE_CLOCK_GATING 0}
if {$ENABLE_CLOCK_GATING ni {0 1}} {error "ENABLE_CLOCK_GATING must be 0 or 1"}
if {![info exists MAX_CORES]} {set MAX_CORES 1}
if {![string is integer -strict $MAX_CORES] || $MAX_CORES < 1} {error "MAX_CORES must be a positive integer"}
if {![info exists POWER_ACTIVITY_TCL]} {set POWER_ACTIVITY_TCL ""}
set required_files [concat $STD_DBS $SRAM_DBS [list $ENV_SDC]]
if {$ENABLE_CLOCK_GATING} {
 if {![info exists ICG_SETUP] || $ICG_SETUP eq ""} {error "Clock gating requires ICG_SETUP"}
 lappend required_files $ICG_SETUP
}
if {$POWER_ACTIVITY_TCL ne ""} {lappend required_files $POWER_ACTIVITY_TCL}
foreach f $required_files {if {![file isfile $f] || ![file readable $f]} {error "Missing/unreadable file: $f"}}
if {[llength $SRAM_DBS]!=2} {error "Need one compatible DB per SRAM cell"}
set out [file join $root build dc];file mkdir $out
set_host_options -max_cores $MAX_CORES
set_app_var target_library $STD_DBS
set_app_var synthetic_library [list dw_foundation.sldb]
set_app_var link_library [concat [list *] $STD_DBS $SRAM_DBS [list dw_foundation.sldb]]
set_app_var search_path [concat $search_path [glob -types d [file join $root M*]]]
set fp [open [file join $root profiles asic_design.f]];set files {}
while {[gets $fp line]>=0} {if {[string trim $line] ne ""} {lappend files [file join $root $line]}}
close $fp
# Every stage is separately timed; an error aborts instead of printing PASS.
proc stage {name body} {
 global out
 set begin [clock seconds]
 set f [open [file join $out stages.log] a]
 puts $f "START $name [clock format $begin]";flush $f
 set rc [catch {uplevel 1 $body} result options]
 puts $f "END $name [clock format [clock seconds]] elapsed_s=[expr {[clock seconds]-$begin}] rc=$rc $result";close $f
 if {$rc} {return -options $options $result}
}
set top skegs_top
set out [file join $out $top "[clock format [clock seconds] -format %Y%m%dT%H%M%S]_[pid]"];file mkdir $out
puts "SKEGS_DC_OUTPUT $out"
define_design_lib WORK -path [file join $out WORK]
stage analyze {if {[analyze -format verilog $files] eq "0"} {error "RTL analyze failed"}}
stage elaborate {
 if {[elaborate $top] eq "0"} {error "Elaborate failed"}
 current_design $top
}
stage link {if {![link]} {error "Link failed"}}
write -format ddc -hierarchy -output [file join $out elaborated.ddc]
stage constraints {
 create_clock -name core_clk -period 2.0 [get_ports clk]
 source $ENV_SDC
 if {$ENABLE_CLOCK_GATING} {source $ICG_SETUP}
 # Module diagnostics require their own reviewed IO SDC, no black boxes.
 if {[get_attribute [get_clocks core_clk] period] != 2.0} {error "Clock target must remain 2 ns"}
}
stage design_check {redirect [file join $out design_pre.rpt] {if {![check_design]} {error "Design check failed"}}}
stage timing_check_pre {redirect [file join $out check_timing_pre.rpt] {check_timing}}
if {$top eq "skegs_top"} {stage macro_pre {source [file join $root scripts dc check_macros.tcl]}}
# Use exactly the same threshold on v4/v5. Run the same procedure on frozen v4 server netlist.
proc report_fanout {filename} {
 global SKEGS_FANOUT_LIMIT
 set f [open $filename w];set count 0
 foreach_in_collection n [get_nets -hierarchical *] {
  set loads [sizeof_collection [filter_collection [all_connected -leaf $n] {direction == in}]]
  if {$loads >= $SKEGS_FANOUT_LIMIT} {puts $f "[get_object_name $n] $loads";incr count}
 }
 puts $f "COUNT $count THRESHOLD $SKEGS_FANOUT_LIMIT";close $f
}
set SKEGS_FANOUT_LIMIT 1000
# Expensive per-net connectivity traversal is diagnostic-only, off in production.
# Preserve RTL hierarchy; use ordinary medium-effort technology mapping.
# This is a real complete-design compile, without automatic ungrouping.
set_ungroup [get_cells -hierarchical -filter {is_hierarchical == true}] false
stage compile {
 if {[compile -map_effort medium -area_effort low] eq "0"} {error "compile failed"}
}
stage mapped_checkpoint {
 if {[write -format ddc -hierarchy -output [file join $out mapped.ddc]] eq "0"} {error "Mapped DDC write failed"}
}
if {$top eq "skegs_top"} {stage macro_post {source [file join $root scripts dc check_macros.tcl]}}
# Preserve mapped artifacts before any optional analysis/license failure.
stage mapped_exports {
 if {[write -format verilog -hierarchy -output [file join $out ${top}_mapped.v]] eq "0"} {error "Mapped netlist write failed"}
 write_sdc [file join $out ${top}.sdc]
 write_sdf [file join $out ${top}.sdf]
 foreach f [list mapped.ddc ${top}_mapped.v ${top}.sdc ${top}.sdf] {
  if {![file exists [file join $out $f]] || [file size [file join $out $f]] == 0} {error "Missing mapped artifact $f"}
 }
}
stage area_reports {
 redirect [file join $out area_summary.rpt] {
  if {[report_area] eq "0"} {error "Area summary failed"}
 }
 redirect [file join $out area.rpt] {
  if {[report_area -hierarchy] eq "0"} {error "Hierarchical area report failed"}
 }
}
stage power_activity {
 set note [open [file join $out power_assumptions.txt] w]
 puts $note "TOP=$top LIB_CORNER=$LIB_CORNER CLOCK_PERIOD_NS=2.0"
 puts $note "ENABLE_CLOCK_GATING=$ENABLE_CLOCK_GATING MAX_CORES=$MAX_CORES"
 puts $note "STD_DBS=$STD_DBS"
 puts $note "SRAM_DBS=$SRAM_DBS"
 if {$POWER_ACTIVITY_TCL eq ""} {
  puts $note "ACTIVITY_MODE=DEFAULT_OR_EXISTING_ANNOTATIONS"
  puts $note "No dedicated activity script supplied. Estimates use existing annotations and tool defaults/propagation."
 } else {
  puts $note "ACTIVITY_MODE=EXTERNAL_SCRIPT POWER_ACTIVITY_TCL=$POWER_ACTIVITY_TCL"
  puts $note "The external script must annotate the current mapped design, check annotation coverage, and fail on errors."
 }
 puts $note "Pre-layout estimate only; not measured power or physical signoff."
 puts $note "SRAM_POWER_MODEL_COVERAGE=UNVERIFIED; missing macro contributions must not be interpreted as zero power."
 puts $note "SRAM contributions depend on the supplied macro library power models; inspect coverage and warnings."
 close $note
 if {$POWER_ACTIVITY_TCL ne ""} {source $POWER_ACTIVITY_TCL}
}
stage power_reports {
 redirect [file join $out power_summary.rpt] {
  if {[report_power] eq "0"} {error "Power summary failed; check license, library models and activity"}
 }
 redirect [file join $out power.rpt] {
  if {[report_power -hierarchy] eq "0"} {error "Hierarchical power report failed"}
 }
 foreach filename {area_summary.rpt area.rpt power_summary.rpt power.rpt} {
  set report_path [file join $out $filename]
  if {![file isfile $report_path] || [file size $report_path] == 0} {error "Missing/empty required report: $filename"}
 }
}
stage reports {
 redirect [file join $out timing.rpt] {if {[report_timing -max_paths 100] eq "0"} {error "Timing report failed"}}
 redirect [file join $out constraints.rpt] {if {[report_constraint -all_violators] eq "0"} {error "Constraint report failed"}}
 redirect [file join $out references.rpt] {report_reference -hierarchy}
 set candidates [get_cells -hierarchical -quiet -filter {is_unmapped == true && is_hierarchical == false}]
 redirect [file join $out unmapped.rpt] {
  puts "UNMAPPED_LEAF_COUNT [sizeof_collection $candidates]"
  if {[sizeof_collection $candidates]} {report_cell $candidates}
 }
 # Full per-net fanout enumeration omitted to reserve memory for mapping.
 redirect [file join $out resources.rpt] {report_resources -hierarchy}
 redirect [file join $out final_design.rpt] {if {![check_design]} {error "Final check_design failed"}}
 redirect [file join $out final_timing.rpt] {check_timing}
 if {$ENABLE_CLOCK_GATING} {redirect [file join $out clock_gating.rpt] {report_clock_gating}}
}
stage report_content {
 foreach {filename token} {area_summary.rpt {Total cell area:} area.rpt {Hierarchical} power_summary.rpt {Total} power.rpt {Power}} {
  set f [open [file join $out $filename]];set content [read $f];close $f
  if {![regexp {Design\s*:\s*skegs_top} $content]} {error "Wrong/missing design in $filename"}
  if {![string match -nocase "*$token*" $content]} {error "Missing report content $token in $filename"}
  if {[regexp -nocase {(^|\n)\s*(Error:|Fatal:)} $content]} {error "Tool error in $filename"}
 }
}
stage mapped_coverage {
 set unresolved [get_designs -quiet -filter {is_black_box == true}]
 set unmapped [get_cells -hierarchical -quiet -filter {is_unmapped == true && is_hierarchical == false}]
 redirect [file join $out coverage.rpt] {
  puts "UNMAPPED_LEAF_COUNT [sizeof_collection $unmapped]"
  puts "BLACKBOX_DESIGN_COUNT [sizeof_collection $unresolved]"
  if {[sizeof_collection $unmapped]} {report_cell $unmapped}
 }
 if {[sizeof_collection $unresolved] || [sizeof_collection $unmapped]} {error "Incomplete mapped coverage"}
 if {![link]} {error "Final link failed"}
}
set finish [open [file join $out FLOW_COMPLETE.txt] w]
puts $finish "Complete production mapping and reports. Timing closure and power model coverage require review."
close $finish
puts "COMPLETED_SYNTHESIS $top; area and power reports generated in $out; evaluate assumptions, no automatic PPA signoff"

} SKEGS_DC_ERROR SKEGS_DC_OPTIONS]} {
 puts stderr "V6_DC_FAILED: $SKEGS_DC_ERROR"
 if {[dict exists $SKEGS_DC_OPTIONS -errorinfo]} {puts stderr [dict get $SKEGS_DC_OPTIONS -errorinfo]}
 exit 1
}
exit 0

source [file join $root scripts dc expected_macros.tcl]
foreach {ref count} $EXPECTED_MACROS {
 set cells [get_cells -hierarchical -filter "ref_name == $ref"]
 if {[sizeof_collection $cells] != $count} {error "SRAM count mismatch $ref: expected $count actual [sizeof_collection $cells]"}
 redirect -append [file join $out macros.rpt] {report_cell $cells}
}
if {[sizeof_collection [get_designs -filter "is_black_box == true"]] > 0} {error "Black-box design remains"}

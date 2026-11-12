from pathlib import Path
r=Path(__file__).resolve().parents[1];p=r/'scripts/dc/run_synth.tcl';s=p.read_text();s=s.replace('redirect [file join $out coverage.rpt] {report_cell $unmapped}','''redirect [file join $out coverage.rpt] {
  puts "UNMAPPED_LEAF_COUNT [sizeof_collection $unmapped]"
  puts "BLACKBOX_DESIGN_COUNT [sizeof_collection $unresolved]"
  if {[sizeof_collection $unmapped]} {report_cell $unmapped}
 }''').replace('redirect [file join $out unmapped.rpt] {report_cell [get_cells -hierarchical -filter {is_unmapped == true}]}','''set candidates [get_cells -hierarchical -quiet -filter {is_unmapped == true && is_hierarchical == false}]
 redirect [file join $out unmapped.rpt] {
  puts "UNMAPPED_LEAF_COUNT [sizeof_collection $candidates]"
  if {[sizeof_collection $candidates]} {report_cell $candidates}
 }''').replace('redirect [file join $out timing.rpt] {report_timing -max_paths 100}','redirect [file join $out timing.rpt] {if {[report_timing -max_paths 100] eq "0"} {error "Timing report failed"}}').replace('redirect [file join $out constraints.rpt] {report_constraint -all_violators}','redirect [file join $out constraints.rpt] {if {[report_constraint -all_violators] eq "0"} {error "Constraint report failed"}}')
p.write_text(s,newline='\n')

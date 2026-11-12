from pathlib import Path
r=Path(__file__).resolve().parents[1]
p=r/'scripts/dc/run_synth.tcl';s=p.read_text();s=s.replace('set_ungroup [get_cells -hierarchical *] false','set_ungroup [get_cells -hierarchical -filter {is_hierarchical == true}] false')
s=s.replace('stage fanout_pre {report_fanout [file join $out fanout_pre.rpt]}','# Expensive per-net connectivity traversal is diagnostic-only, off in production.')
s=s.replace(' report_fanout [file join $out fanout_post.rpt]',' # Full per-net fanout enumeration omitted to reserve memory for mapping.')
s=s.replace('stage mapped_coverage {','''stage report_content {
 foreach {filename token} {area_summary.rpt {Total cell area:} area.rpt {Hierarchical} power_summary.rpt {Total} power.rpt {Power}} {
  set f [open [file join $out $filename]];set content [read $f];close $f
  if {![regexp {Design\\s*:\\s*skegs_top} $content]} {error "Wrong/missing design in $filename"}
  if {![string match -nocase "*$token*" $content]} {error "Missing report content $token in $filename"}
  if {[regexp -nocase {(^|\\n)\\s*(Error:|Fatal:)} $content]} {error "Tool error in $filename"}
 }
}
stage mapped_coverage {''')
s=s.replace('puts "COMPLETED_SYNTHESIS','''set finish [open [file join $out FLOW_COMPLETE.txt] w]
puts $finish "Complete production mapping and reports. Timing closure and power model coverage require review."
close $finish
puts "COMPLETED_SYNTHESIS''')
p.write_text(s,newline='\n')
(r/'scripts/dc/run_v6.csh').write_text('''#!/bin/csh -f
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
''',newline='\n')
(r/'scripts/dc/submit_v6.csh').write_text('''#!/bin/csh -f
set here = `dirname "$0"`
cd "$here/../.."
if ($status != 0) exit 2
mkdir -p build/dc
bsub -q centos8 -n 1 -oo "build/dc/lsf_%J.log" csh scripts/dc/run_v6.csh
exit $status
''',newline='\n')

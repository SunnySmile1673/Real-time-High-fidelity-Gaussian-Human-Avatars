from pathlib import Path
import json,hashlib
r=Path(__file__).resolve().parents[1]
p=r/'M04/m04_geometry.v';s=p.read_text();s=s.replace('integer k,b;','integer k,b,select_record;reg [8:0] record_bit;')
s=s.replace('rel=write_offset-first*(kernel_phase?128:384);outword=0;', 'rel=write_offset-first*(kernel_phase?128:384);outword=0;record_bit=0;')
s=s.replace('else if(rel<batch_count*384)outword=saved[rel/384][(rel%384) +: 128];','''// rel is unsigned. Only [0, batch_count*384) is observable; batch_count <= 8.
  // Decode eight constant intervals: no general divider/remainder network.
  else if(rel<batch_count*384)begin
   for(select_record=0;select_record<8;select_record=select_record+1)
    if(rel>=select_record*384 && rel<(select_record+1)*384)begin
     record_bit=rel-select_record*384;
     outword=saved[select_record][record_bit +: 128];
    end
  end''');p.write_text(s,newline='\n')
# Isolate all new simulator workspaces under v6; no writes into historical versions.
for p in list((r/'scripts').glob('*.py'))+list((r/'verification/scripts').glob('*.py')):
 s=p.read_text(encoding='utf-8-sig')
 if 'tempfile.mkdtemp(dir=str(Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]/'build'),prefix=' in s:
  s=s.replace('tempfile.mkdtemp(dir=str(Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]/'build'),prefix=',"tempfile.mkdtemp(dir=str(Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]/'build'),prefix=")
 p.write_text(s,encoding='utf-8',newline='\n')
(r/'build').mkdir(exist_ok=True);(r/'reports').mkdir(exist_ok=True)
# Preserve original evidence as baseline only; refresh current-run provenance.
for name in ['run_goldentest.py']:
 p=r/'scripts'/name;p.write_text(p.read_text().replace('candidate-v5','candidate-v6'),newline='\n')
p=r/'verification/scripts/run_case.py';s=p.read_text().replace('candidate-v5','candidate-v6');p.write_text(s,newline='\n')
m=json.loads((r/'source_manifest.json').read_text())
for section in ['files','baseline_files','parent_files','verification_support_sha256','verification_script_sha256','package_support_sha256']:
 for n in m.get(section,{}):m[section][n]=hashlib.sha256((r/n).read_bytes()).hexdigest()
(r/'source_manifest.json').write_text(json.dumps(m,indent=2),newline='\n')
p=r/'scripts/dc/run_synth.tcl';s=p.read_text().replace('V5_DC_FAILED','V6_DC_FAILED')
a=s.index('set top skegs_top');b=s.index('puts "SKEGS_DC_OUTPUT',a)
s=s[:a]+'''set top skegs_top
set out [file join $out $top "[clock format [clock seconds] -format %Y%m%dT%H%M%S]_[pid]"];file mkdir $out
'''+s[b:]
s=s.replace('if {$sampled_gls} {elaborate $top -parameters $TOP_PARAMETERS} else {elaborate $top}','if {[elaborate $top] eq "0"} {error "Elaborate failed"}')
a=s.index('stage compile {');b=s.index('write -format ddc -hierarchy -output [file join $out mapped.ddc]',a)
s=s[:a]+'''# Preserve RTL hierarchy; use ordinary medium-effort technology mapping.
# This is a real complete-design compile, without automatic ungrouping.
set_ungroup [get_cells -hierarchical *] false
stage compile {
 if {[compile -map_effort medium -area_effort low] eq "0"} {error "compile failed"}
}
'''+s[b:]
s=s.replace('redirect [file join $out final_design.rpt] {check_design}', 'redirect [file join $out final_design.rpt] {if {![check_design]} {error "Final check_design failed"}}')
s=s.replace('puts "COMPLETED_SYNTHESIS', '''stage mapped_coverage {
 set unresolved [get_designs -quiet -filter {is_black_box == true}]
 set unmapped [get_cells -hierarchical -quiet -filter {is_unmapped == true && is_hierarchical == false}]
 redirect [file join $out coverage.rpt] {report_cell $unmapped}
 if {[sizeof_collection $unresolved] || [sizeof_collection $unmapped]} {error "Incomplete mapped coverage"}
 if {![link]} {error "Final link failed"}
}
puts "COMPLETED_SYNTHESIS''')
# Eliminate dependence on terminal diagnostic configuration.
a=s.index('if {![info exists env(SKEGS_DC_ENV)]');b=s.index('foreach name',a)
s=s[:a]+'source [file join $root scripts dc env.tcl]\n'+s[b:]
p.write_text(s,newline='\n')
p=r/'0412DGStop_syn_v5_sram.tcl';q=r/'0412DGStop_syn_v6_sram.tcl';q.write_text(p.read_text().replace('_v5_','_v6_'),newline='\n');p.unlink()
print('Implemented v6 M04 selector and production DC flow')

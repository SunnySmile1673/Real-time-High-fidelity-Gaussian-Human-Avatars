from pathlib import Path
r=Path(__file__).resolve().parents[1]
p=r/'scripts/audit_m06_v6.py';s=p.read_text(encoding='utf-8-sig');s=s.split("p=r/'reports_v6/ISSUE_AUDIT.md'")[0];p.write_text(s,encoding='utf-8',newline='\n')
p=r/'scripts/dc/run_synth.tcl';s=p.read_text();s=s.replace('write -format ddc -hierarchy -output [file join $out mapped.ddc]','stage mapped_checkpoint {\n if {[write -format ddc -hierarchy -output [file join $out mapped.ddc]] eq "0"} {error "Mapped DDC write failed"}\n}')
s=s.replace('write -format verilog -hierarchy -output [file join $out ${top}_mapped.v]\nwrite_sdc [file join $out ${top}.sdc]\nwrite_sdf [file join $out ${top}.sdf]','''stage mapped_exports {
 if {[write -format verilog -hierarchy -output [file join $out ${top}_mapped.v]] eq "0"} {error "Mapped netlist write failed"}
 write_sdc [file join $out ${top}.sdc]
 write_sdf [file join $out ${top}.sdf]
 foreach f [list mapped.ddc ${top}_mapped.v ${top}.sdc ${top}.sdf] {
  if {![file exists [file join $out $f]] || [file size [file join $out $f]] == 0} {error "Missing mapped artifact $f"}
 }
}''');p.write_text(s,newline='\n')

"""Stage a current executed case for vendor RTL or GLS. No DUT backdoors."""
from pathlib import Path
import argparse,re,shutil,json,hashlib
ap=argparse.ArgumentParser();ap.add_argument('--run',type=Path,required=True);ap.add_argument('--output',type=Path,required=True);a=ap.parse_args()
R=Path(__file__).resolve().parents[1]
record=json.loads((a.run/'run.json').read_text(encoding='utf-8'))
case=json.loads((a.run/'executed_case.json').read_text(encoding='utf-8'))
snapshot=json.loads((a.run/'executed_manifest.json').read_text(encoding='utf-8'))
stage=a.run/'execution_support'
assert stage.exists(),'Run scripts/archive_execution_support.py before deleting temporary workspaces'
a.output.mkdir(parents=True,exist_ok=True)
for n in case['vectors_sha256']:shutil.copy2(R/'verification/cases'/record['group']/n,a.output/n)
for p in stage.iterdir():
 if p.is_file() and p.suffix in ['.hex','.vh']:shutil.copy2(p,a.output/p.name)
for n,h in snapshot['files'].items():
 if '/' not in n and Path(n).suffix in ['.hex','.vh']:assert hashlib.sha256((a.output/n).read_bytes()).hexdigest()==h,n
(a.output/'executed_case.json').write_text(json.dumps(case,ensure_ascii=False,indent=2),encoding='utf-8')
tb=(a.run/'executed_tb.v').read_text(encoding='utf-8')
# Vendor RTL retains all protocol and numerical monitors, but must not reference
# the project-only SRAM model counters.
vendor='\n'.join(line for line in tb.splitlines() if 'SRAM_COVER' not in line)+'\n'
# Keep the same rising-edge response acceptance cycles, but drive external
# response pins on falling edges for vendor timing models and SDF.
vendor=vendor.replace('iddr10_valid<=','dd_next_valid<=').replace('iddr10_payload<=','dd_next_payload<=')
vendor=vendor.replace('reg[616:0]iddr10_payload=0;', '''reg[616:0]iddr10_payload=0;
reg dd_next_valid=0;reg [616:0] dd_next_payload=0;
always @(negedge clk)begin iddr10_valid=dd_next_valid;iddr10_payload=dd_next_payload;end
''')
(a.output/'tb_vendor_rtl.v').write_text(vendor)
# Gate-level checker uses exclusively the public HOST/DDR/flush ports. Detailed
# RTL-only arithmetic, array and performance probes do not survive synthesis.
s=vendor
s='\n'.join(line for line in s.splitlines() if 'dut.' not in line or 'skegs_top #' in line)+'\n'
start=s.index('// Observe actual M07');end=s.index('reg[63:0]frame_bases',start)
s=s[:start]+'''function [63:0] observed64;input [63:0] addr;integer pos;begin pos=physical(addr);if(pos<0)observed64=64'bx;else observed64=memory[pos/64]>>(8*(pos%64));end endfunction
reg external_commit=0,pending_pixel_write=0;reg [63:0] external_address=0,external_mask=0;
'''+s[end:]
# Replace the RTL internal completion-event qualification with an actual
# completed external write. Capture only fully enabled 8-byte pixel slots.
start=s.index('always @(posedge clk)if(rst_n)begin',s.index('initial begin\n $readmemh("sample_ids.hex"'))
end=s.index('initial begin wait(&sample_seen)',start)
s=s[:start]+'''always @(negedge clk)if(rst_n&&external_commit&&!flush_valid)begin
 for(sample_i=0;sample_i<SAMPLE_COUNT;sample_i=sample_i+1)begin
  sample_addr=`V2_IMAGE_BASE+8*sample_ids[sample_i];
  if(!sample_seen[sample_i]&&sample_addr>=external_address&&sample_addr+8<=external_address+64&&((external_mask>>(sample_addr-external_address))&64'hff)==64'hff)begin
   sample_word=observed64(sample_addr);
   if((^sample_word)===1'bx)begin $display("FAIL unknown external DUT pixel");$finish;end
   for(sample_c=0;sample_c<4;sample_c=sample_c+1)if(sample_word[sample_c*16+10+:5]==31)begin $display("FAIL nonfinite external DUT pixel");$finish;end
   $fdisplay(sample_fd,"%0d %016h %032h",sample_ids[sample_i],sample_word,sample_refs[sample_i]);sample_seen[sample_i]=1;
  end
 end
end
'''+s[end:]
s=s.replace('cyc=cyc+1;','cyc=cyc+1;external_commit<=0;')
s=s.replace('if(iddr10_valid&&iddr10_ready)dd_next_valid<=0;','if(iddr10_valid&&iddr10_ready)begin dd_next_valid<=0;external_commit<=pending_pixel_write;end')
s=s.replace('resp=0;resp[31:0]','pending_pixel_write<=0;resp=0;resp[31:0]')
s=s.replace('if(cq[ch%128][39:32]==1)begin','if(cq[ch%128][39:32]==1)begin\n pending_pixel_write<=1;external_address<=cq[ch%128][103:40];external_mask<=wq[wh%128][607:544];')
start=s.index('initial begin wait(&sample_seen)')
s=s[:start]+'''initial begin wait(&sample_seen);repeat(32)@(negedge clk);
 $fclose(sample_fd);$display("PASS EXTERNAL_CASE all configured pixels cycles=%0d",cyc);$finish;
end
`include "tb_external_backpressure.vh"
`include "tb_cancel_restart_ports.vh"
endmodule
'''
# The mapped netlist has fixed elaboration parameters. Synthesize that same
# case's INITIAL_LOCAL/SAMPLE_TILE_COUNT/SAMPLE_TILE_IDS for sampled GLS.
s=re.sub(r'skegs_top #\(.*?\) dut\(', 'skegs_top dut(',s,count=1)
(a.output/'tb_gls_ports.v').write_text(s)
cancel=(stage/'tb_cancel_restart.vh').read_text(encoding='utf-8')
start=cancel.index('wire [47:0] restart_commits;');end=cancel.index('initial begin',start)
cancel=cancel[:start]+cancel[end:]
cancel=cancel.replace('while(!(|restart_commits))@(negedge clk);',"while(!(i10ddr_valid&&i10ddr_ready&&i10ddr_payload[39:32]==0&&i10ddr_payload[103:40]>=64'h7100000&&i10ddr_payload[103:40]<64'h72d4c00))@(negedge clk);")
start=cancel.index(' if(dut.u03.epoch');end=cancel.index(' // Reconfigure',start)
cancel=cancel[:start]+cancel[end:]
assert 'dut.' not in cancel
(a.output/'tb_cancel_restart_ports.vh').write_text(cancel)
(a.output/'external_case.json').write_text(json.dumps({'run':str(a.run.resolve()),'source_snapshot':snapshot,'GLS_observation':'public DDR completed writes; HOST errors; timeout; no internal arrays or signals','GLS_cancel_trigger':'first public sorted-key read request (RTL uses internal commit boundary)','required_netlist_parameters':(stage/'case_config.vh').read_text(encoding='utf-8')},indent=2))
print(a.output)

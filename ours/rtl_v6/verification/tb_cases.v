`timescale 1ns/1ps
`include "case_config.vh"
module tb_full_chain;
localparam SAMPLE_COUNT=`V2_SAMPLE_COUNT;
reg clk=0;always #1 clk=~clk;
reg rst_n=0,flush_valid=0;reg[31:0]flush_epoch=0;wire flush_ack;
reg ih10c_valid=0,ih10_valid=0;wire ih10c_ready,ih10_ready;
reg[167:0]ih10c_payload=0;reg[184:0]ih10_payload=0;
wire i10host_valid;reg i10host_ready=1;wire[231:0]i10host_payload;
wire i10ddr_valid,i10ddrw_valid,iddr10_ready;reg i10ddr_ready=1,i10ddrw_ready=1,iddr10_valid=0;
wire[167:0]i10ddr_payload;wire[616:0]i10ddrw_payload;reg[616:0]iddr10_payload=0;
skegs_top #(.INITIAL_LOCAL(`V2_CASE_LOCAL),.SAMPLE_TILE_COUNT(`V2_TILE_COUNT),.SAMPLE_TILE_IDS(`V2_TILE_IDS)) dut(.clk(clk),.rst_n(rst_n),.flush_valid(flush_valid),.flush_epoch(flush_epoch),.flush_ack(flush_ack),.ih10c_valid(ih10c_valid),.ih10c_ready(ih10c_ready),.ih10c_payload(ih10c_payload),.ih10_valid(ih10_valid),.ih10_ready(ih10_ready),.ih10_payload(ih10_payload),.i10host_valid(i10host_valid),.i10host_ready(i10host_ready),.i10host_payload(i10host_payload),.i10ddr_valid(i10ddr_valid),.i10ddr_ready(i10ddr_ready),.i10ddr_payload(i10ddr_payload),.i10ddrw_valid(i10ddrw_valid),.i10ddrw_ready(i10ddrw_ready),.i10ddrw_payload(i10ddrw_payload),.iddr10_valid(iddr10_valid),.iddr10_ready(iddr10_ready),.iddr10_payload(iddr10_payload));
initial begin if(dut.u10.regions.READY_BANKS!=32)begin $display("FAIL production bank count");$finish;end $display("PRODUCTION_READY_BANKS=32 NO_OVERRIDE");end
reg[511:0]memory[0:762351];
reg[127:0]controls[0:`V2_CONTROL_COUNT*4-1],frame[0:`V2_FRAME_COUNT*30-1];
function integer physical;input[63:0]addr;begin physical=-1;
if(addr>=64'h100000&&addr<64'h100898)physical=0+addr-64'h100000;
if(addr>=64'h200000&&addr<64'h200d40)physical=2240+addr-64'h200000;
if(addr>=64'h300000&&addr<64'h300dc0)physical=5632+addr-64'h300000;
if(addr>=64'h400000&&addr<64'h4001e0)physical=9152+addr-64'h400000;
if(addr>=64'h1000000&&addr<64'h1001000)physical=9664+addr-64'h1000000;
if(addr>=64'h1001000&&addr<64'h1434420)physical=13760+addr-64'h1001000;
if(addr>=64'h2000000&&addr<64'h28339c0)physical=4418048+addr-64'h2000000;
if(addr>=64'h3900000&&addr<64'h390afc8)physical=13018048+addr-64'h3900000;
if(addr>=64'h3000000&&addr<64'h3003057)physical=13063104+addr-64'h3000000;
if(addr>=64'h4000000&&addr<64'h4001200)physical=13075520+addr-64'h4000000;
if(addr>=64'h4100000&&addr<64'h41445c0)physical=13080128+addr-64'h4100000;
if(addr>=64'h4200000&&addr<64'h4200bd0)physical=13360128+addr-64'h4200000;
if(addr>=64'h4210000&&addr<64'h4210030)physical=13363200+addr-64'h4210000;
if(addr>=64'h4220000&&addr<64'h4224e20)physical=13363264+addr-64'h4220000;
if(addr>=64'h4300000&&addr<64'h45bf200)physical=13383296+addr-64'h4300000;
if(addr>=64'h5000000&&addr<64'h507ef40)physical=16263296+addr-64'h5000000;
if(addr>=64'h5100000&&addr<64'h525f900)physical=16783296+addr-64'h5100000;
if(addr>=64'h5300000&&addr<64'h53006e0)physical=18223296+addr-64'h5300000;
if(addr>=64'h5400000&&addr<64'h5427100)physical=18225088+addr-64'h5400000;
if(addr>=64'h5500000&&addr<64'h5502400)physical=18385088+addr-64'h5500000;
if(addr>=`V2_SCREEN_BASE&&addr<(`V2_SCREEN_BASE+64'd960000))physical=18394304+addr-`V2_SCREEN_BASE;
if(addr>=64'h6100000&&addr<64'h614e200)physical=19354304+addr-64'h6100000;
if(addr>=64'h7000000&&addr<64'h700bc00)physical=19674304+addr-64'h7000000;
if(addr>=64'h7010000&&addr<64'h701bc04)physical=19722432+addr-64'h7010000;
if(addr>=64'h7100000&&addr<64'h72d4c00)physical=19770624+addr-64'h7100000;
if(addr>=64'h8100000&&addr<64'h82d4c00)physical=21690624+addr-64'h8100000;
if(addr>=64'h9100000&&addr<64'h9117800)physical=23610624+addr-64'h9100000;
if(addr>=64'h9120000&&addr<64'h9137800)physical=23706880+addr-64'h9120000;
if(addr>=64'h9140000&&addr<64'h9145e00)physical=23803136+addr-64'h9140000;
if(addr>=64'h9160000&&addr<64'h91be000)physical=23827200+addr-64'h9160000;
if(addr>=64'ha000000&&addr<64'hb770000)physical=24212224+addr-64'ha000000;
if(addr>=64'hc000000&&addr<64'hc000050)physical=48788224+addr-64'hc000000;
if(addr>=64'hc000100&&addr<64'hc000150)physical=48788352+addr-64'hc000100;
if(addr>=64'hc000200&&addr<64'hc000300)physical=48788480+addr-64'hc000200;
if(addr>=64'hc000300&&addr<64'hc000400)physical=48788736+addr-64'hc000300;
if(addr>=64'hc000400&&addr<64'hc000500)physical=48788992+addr-64'hc000400;
if(addr>=64'hc000500&&addr<64'hc000540)physical=48789248+addr-64'hc000500;
if(addr>=64'hc000600&&addr<64'hc0006c0)physical=48789312+addr-64'hc000600;
if(addr>=64'h10000&&addr<64'h10400)physical=48789504+addr-64'h10000;
end endfunction
`ifndef V3_DDR_LATENCY
`define V3_DDR_LATENCY 0
`endif
integer ddr_admit_cycle[0:127];
reg[167:0]cq[0:127];reg[616:0]wq[0:127];integer ch=0,ct=0,wh=0,wt=0;
integer rf,scan_count,pixel_no,colorch,idx_image;
reg[127:0]reference_pixel;
reg[31:0]ref_bits;reg[15:0]dut_bits;
real abs_sum[0:3],rel_sum[0:3],max_abs[0:3],max_rel[0:3];integer nonzero[0:3],zero_bad[0:3];
real gv,dvreal,ae,re;
function real decode32;input[31:0]b;real v;integer ex;begin
 ex=b[30:23];if(ex==0)v=b[22:0]*2.0**(-149);else v=(1.0+b[22:0]/8388608.0)*2.0**(ex-127);
 decode32=b[31]?-v:v;end endfunction
function real decode16;input[15:0]b;real v;integer ex;begin
 ex=b[14:10];if(ex==0)v=b[9:0]*2.0**(-24);else v=(1.0+b[9:0]/1024.0)*2.0**(ex-15);
 decode16=b[15]?-v:v;end endfunction
reg [31:0] test_epoch=0;
reg image_captured=0;integer max_cycles=300000000;
// Observe actual M07 keys before M08 can overwrite A; no Golden keys enter here.
reg [63:0] scatter_keys[0:239999];reg scatter_seen[0:239999];reg tile_checked[0:16383];
integer scatter_count=0,sort_checked_count=0,sort_checked_tiles=0,sc,st,sj,ss,match_index;
reg scatter_captured=0;reg [63:0] sort_desc_base,sort_input_base,sort_offset_base,td0,td1,td2,key_observed,previous_key;
function [63:0] observed64;input [63:0] addr;integer pos;begin pos=physical(addr);if(pos<0)observed64=64'bx;else observed64=memory[pos/64]>>(8*(pos%64));end endfunction
always @(posedge clk)if(rst_n)begin
 if(dut.m08_sort_valid&&dut.m08_sort_ready&&dut.m08_sort_payload[127:96]==9&&dut.m08_sort_payload[135:128]==0)begin
  if(scatter_captured)begin $display("FAIL duplicate scatter seal");$finish;end
  sort_desc_base=dut.m08_sort_payload[231:168];td0=observed64(sort_desc_base+16);scatter_count=td0[31:0];
  sort_input_base=observed64(sort_desc_base+56);sort_offset_base=observed64(sort_desc_base+40);
  if(scatter_count<1||scatter_count>240000)begin $display("FAIL actual scatter capacity");$finish;end
  for(sc=0;sc<scatter_count;sc=sc+1)begin scatter_keys[sc]=observed64(sort_input_base+8*sc);scatter_seen[sc]=0;if((^scatter_keys[sc])===1'bx)begin $display("FAIL unknown actual scatter key");$finish;end end
  for(sc=0;sc<16384;sc=sc+1)tile_checked[sc]=0;
  scatter_captured=1;$display("ACTUAL_SCATTER captured=%d",scatter_count);
 end
 if(dut.i0809_valid&&dut.i0809_ready&&dut.i0809_payload[127:96]==17&&dut.i0809_payload[135:128]==0)begin
  if(!scatter_captured)begin $display("FAIL tile published before actual scatter seal");$finish;end
  td0=observed64(dut.i0809_payload[231:168]);td1=observed64(dut.i0809_payload[231:168]+8);td2=observed64(dut.i0809_payload[231:168]+16);
  st=td0[15:0];sc=td0[63:32];ss=td2[31:0];
  if(st>=12032||tile_checked[st]||ss+sc>scatter_count)begin $display("FAIL published tile identity/range/duplicate");$finish;end
  key_observed=observed64(sort_offset_base+4*st);if(td2[31:0]!=key_observed[31:0])begin $display("FAIL published logical offset differs from actual M07 offset");$finish;end
  diag_capture_tile(st,sc,td1);
  previous_key=0;
  for(sj=0;sj<sc;sj=sj+1)begin
   key_observed=observed64(td1+8*sj);
   if((^key_observed)===1'bx||key_observed[63:50]!=st||key_observed[17:0]>=20000||(sj>0&&key_observed<previous_key))begin $display("FAIL actual sorted key value/order");$finish;end
   match_index=-1;
   for(match_index=ss;match_index<ss+sc;match_index=match_index+1)begin
    if(!scatter_seen[match_index]&&scatter_keys[match_index]==key_observed)begin scatter_seen[match_index]=1;match_index=ss+sc+1;end
   end
   if(match_index==ss+sc)begin $display("FAIL actual per-tile reference multiset changed");$finish;end
   previous_key=key_observed;sort_checked_count=sort_checked_count+1;
  end
  tile_checked[st]=1;sort_checked_tiles=sort_checked_tiles+1;
 end
end
reg[63:0]frame_bases[0:`V2_FRAME_COUNT-1];
integer frame_no;
integer cyc=0,host_count=0,fd,ix,n,txn=1;integer pa,k;reg[616:0]resp;
always @(posedge clk)if(rst_n)begin
 cyc=cyc+1;
 if(cyc%100000==0)$display("PROGRESS cycle=%d m03=%d m02=%d m04=%d/%d m05=%d m06=%d m07=%d m08=%d m09=%d",cyc,dut.u03.state,dut.u02.state,dut.u04.ctx_state[0],dut.u04.ctx_state[1],dut.u05.state,dut.u06.state,dut.u07.state,dut.u08.state,dut.u09.state);
 if(cyc%100000==0)$display("PRE state=%d gaussian=%b base=%d item=%d M06gid=%d",dut.u05.pre.state,dut.u05.pre.gaussian,dut.u05.pre.block_base,dut.u05.pre.item,dut.u06.gid_base);
 if(cyc%1000000==0)$display("RENDER tile_seen=%d written=%d image_confirmed=%d refs=%d sort_dispatch=%d",dut.u09.tile_seen[0],dut.u09.written[0],dut.u10.image_store.confirmed[0],dut.u09.frame_refs[0],dut.u08.tiles_accepted);
 if(cyc>max_cycles)begin $display("FAIL full chain cycle timeout");$finish;end
 if(dut.i1001e_valid&&dut.i1001e_ready&&dut.i1001e_payload[135:128]!=0&&!flush_valid&&dut.i1001e_payload[31:0]==test_epoch)$display("ERROR i1001e %h",dut.i1001e_payload);
 if(dut.i1002e_valid&&dut.i1002e_ready&&dut.i1002e_payload[135:128]!=0&&!flush_valid&&dut.i1002e_payload[31:0]==test_epoch)$display("ERROR i1002e %h",dut.i1002e_payload);
 if(dut.i1004e_valid&&dut.i1004e_ready&&dut.i1004e_payload[135:128]!=0&&!flush_valid&&dut.i1004e_payload[31:0]==test_epoch)$display("ERROR i1004e %h",dut.i1004e_payload);
 if(dut.i1005e_valid&&dut.i1005e_ready&&dut.i1005e_payload[135:128]!=0&&!flush_valid&&dut.i1005e_payload[31:0]==test_epoch)$display("ERROR i1005e %h",dut.i1005e_payload);
 if(dut.i1006e_valid&&dut.i1006e_ready&&dut.i1006e_payload[135:128]!=0&&!flush_valid&&dut.i1006e_payload[31:0]==test_epoch)$display("ERROR i1006e %h",dut.i1006e_payload);
 if(dut.i1007e_valid&&dut.i1007e_ready&&dut.i1007e_payload[135:128]!=0&&!flush_valid&&dut.i1007e_payload[31:0]==test_epoch)$display("ERROR i1007e %h",dut.i1007e_payload);
 if(dut.i1008e_valid&&dut.i1008e_ready&&dut.i1008e_payload[135:128]!=0&&!flush_valid&&dut.i1008e_payload[31:0]==test_epoch)$display("ERROR i1008e %h",dut.i1008e_payload);
 if(dut.i1009e_valid&&dut.i1009e_ready&&dut.i1009e_payload[135:128]!=0&&!flush_valid&&dut.i1009e_payload[31:0]==test_epoch)$display("ERROR i1009e %h",dut.i1009e_payload);
 if(dut.i0910r_valid&&dut.i0910r_ready&&dut.i0910r_payload[151:136]==8&& (dut.i0910r_payload[215:152]<`V2_SCREEN_BASE||dut.i0910r_payload[215:152]+dut.i0910r_payload[247:216]>(`V2_SCREEN_BASE+64'd960000)))$display("BAD_SCREEN request=%h fs=%h gid=%d buffer=%h",dut.i0910r_payload,dut.u09.fs[dut.u09.job_frame],dut.u09.key_gid,dut.u09.buffer);
 if(dut.i0510e_valid&&dut.i0510e_ready&&dut.i0510e_payload[135:128]!=0&&!flush_valid&&dut.i0510e_payload[31:0]==test_epoch)$display("ERROR i0510e %h",dut.i0510e_payload);
 if(dut.i0910e_valid&&dut.i0910e_ready&&dut.i0910e_payload[135:128]!=0&&!flush_valid&&dut.i0910e_payload[31:0]==test_epoch)$display("ERROR i0910e %h",dut.i0910e_payload);
 if(dut.i1003_valid&&dut.i1003_ready)$display("M10_M03 %h",dut.i1003_payload);
 if(dut.i0203_valid&&dut.i0203_ready)$display("M02_EVENT %h",dut.i0203_payload);
 if(dut.u10.image_cfg_valid&&dut.u10.image_cfg_ready)$display("IMAGE_CFG %h auth=%b",dut.u10.image_cfg,dut.u10.image_region_valid);
 if(i10host_valid&&i10host_ready)begin
  $display("HOST %h cycle=%d",i10host_payload,cyc);host_count=host_count+1;
  if(i10host_payload[135:128]!=0&&!flush_valid&&i10host_payload[31:0]==test_epoch)begin $display("FAIL HOST error");$finish;end

 end
 if(i10ddr_valid&&i10ddr_ready)begin cq[ct%128]=i10ddr_payload;ddr_admit_cycle[ct%128]=cyc;ct=ct+1;end
 if(i10ddrw_valid&&i10ddrw_ready)begin wq[wt%128]=i10ddrw_payload;wt=wt+1;end
 if(iddr10_valid&&iddr10_ready)iddr10_valid<=0;
 if(!iddr10_valid&&ch<ct&&cyc>=ddr_admit_cycle[ch%128]+`V3_DDR_LATENCY&&(cq[ch%128][39:32]==0||wh<wt))begin
  resp=0;resp[31:0]=cq[ch%128][31:0];resp[608]=1;resp[607:544]=64'hffffffffffffffff;
  pa=physical(cq[ch%128][103:40]);if(pa<0)begin $display("FAIL DDR unmapped addr=%h",cq[ch%128][103:40]);$finish;end
  if(cq[ch%128][39:32]==1)begin
   if(wq[wh%128][31:0]!=cq[ch%128][31:0])begin $display("FAIL DDR txn mismatch");$finish;end
   for(k=0;k<64;k=k+1)if(wq[wh%128][544+k])memory[pa/64][k*8+:8]=wq[wh%128][32+k*8+:8];wh=wh+1;
  end else resp[543:32]=memory[pa/64];
  iddr10_payload<=resp;iddr10_valid<=1;ch=ch+1;
 end
 if(dut.i0410e_valid&&dut.i0410e_ready)$display("M04 EVENT %h",dut.i0410e_payload);
 if(dut.i0603_valid&&dut.i0603_ready)$display("M06 EVENT %h",dut.i0603_payload);
end
 task send_record;input integer rec;integer z,before_h;begin
 before_h=host_count;@(negedge clk);ih10c_payload={32'd0,32'd64,64'd0,8'd2,txn};ih10c_valid=1;
`ifdef TEST_CANCEL_RESTART
 ih10c_payload[167:136]=test_epoch;
`endif
 @(posedge clk);while(!ih10c_ready)@(posedge clk);@(negedge clk);ih10c_valid=0;
 for(z=0;z<4;z=z+1)begin ih10_payload={8'd0,(z==3),16'hffff,controls[rec*4+z],txn};ih10_valid=1;
 @(posedge clk);while(!ih10_ready)@(posedge clk);@(negedge clk);ih10_valid=0;end
 while(host_count==before_h)@(negedge clk);txn=txn+1;
 end endtask
initial begin
 $readmemh("memory.hex",memory);$readmemh("controls.hex",controls);$readmemh("frame.hex",frame);$readmemh("frame_bases.hex",frame_bases);
 repeat(5)@(negedge clk);rst_n=1;
for(n=0;n<`V2_CONTROL_COUNT;n=n+1)send_record(n);
for(frame_no=0;frame_no<`V2_FRAME_COUNT;frame_no=frame_no+1)begin
@(negedge clk);ih10c_payload={32'd0,32'd478,frame_bases[frame_no],8'd1,txn};ih10c_valid=1;
 @(posedge clk);while(!ih10c_ready)@(posedge clk);@(negedge clk);ih10c_valid=0;
 for(n=0;n<30;n=n+1)begin ih10_payload={8'd0,(n==29),(n==29?16'h3fff:16'hffff),frame[frame_no*30+n],txn};ih10_valid=1;
 @(posedge clk);while(!ih10_ready)@(posedge clk);@(negedge clk);ih10_valid=0;end
txn=txn+1;
end
end
// Testbench-only observation: collect actual DDR words only after M10 confirms them.
reg[31:0]sample_ids[0:SAMPLE_COUNT-1];reg[127:0]sample_refs[0:SAMPLE_COUNT-1];reg[SAMPLE_COUNT-1:0]sample_seen=0;
integer sample_fd,sample_i,sample_c;reg[63:0]sample_word,sample_addr;
initial begin
 $readmemh("sample_ids.hex",sample_ids);$readmemh("sample_refs.hex",sample_refs);
 sample_fd=$fopen("actual_samples.txt","w");if(sample_fd==0)begin $display("FAIL sample output file");$finish;end
end
always @(posedge clk)if(rst_n)begin
 if(dut.i1009e_valid&&dut.i1009e_ready&&dut.i1009e_payload[127:96]==13&&dut.i1009e_payload[95:0]=={32'd`V2_CASE_TASK,32'd`V2_CASE_LOCAL,test_epoch})begin
  if(dut.i1009e_payload[135:128]!=0)begin $display("FAIL sample write failed");$finish;end
  for(sample_i=0;sample_i<SAMPLE_COUNT;sample_i=sample_i+1)begin
   sample_addr=`V2_IMAGE_BASE+8*sample_ids[sample_i];
   if(!sample_seen[sample_i]&&sample_addr>=dut.i1009e_payload[231:168]&&sample_addr<dut.i1009e_payload[231:168]+8*dut.i1009e_payload[167:136])begin
    sample_word=observed64(sample_addr);
    if((^sample_word)===1'bx)begin $display("FAIL unknown actual sample output");$finish;end
    for(sample_c=0;sample_c<4;sample_c=sample_c+1)begin
     dut_bits=sample_word[sample_c*16+:16];if(dut_bits[14:10]==31)begin $display("FAIL nonfinite sample");$finish;end
     ref_bits=sample_refs[sample_i][sample_c*32+:32];gv=decode32(ref_bits);dvreal=decode16(dut_bits);ae=dvreal-gv;if(ae<0)ae=-ae;
     if(gv!=0)re=ae/(gv<0?-gv:gv);else re=-1;
     $display("SAMPLE_ERROR id=%d channel=%d abs=%e rel=%e",sample_ids[sample_i],sample_c,ae,re);
    end
    $fdisplay(sample_fd,"%0d %016h %032h",sample_ids[sample_i],sample_word,sample_refs[sample_i]);sample_seen[sample_i]=1;
    perf_note_sample;
    $display("SAMPLE_COMMITTED id=%d cycle=%d",sample_ids[sample_i],cyc);
   end
  end
 end
end
initial begin wait(&sample_seen);repeat(32)@(posedge clk);
 if(dut.u01.protocol_errors!=0||dut.u03.protocol_errors!=0||dut.u07.protocol_errors!=0||dut.u10.protocol_errors!=0)begin $display("FAIL sample protocol errors");$finish;end
 diag_finish;
 $fclose(sample_fd);$display("PASS CASE_CHAIN real10 confirmed all configured outputs cycles=%d sorted_refs_checked=%d",cyc,sort_checked_count);$finish;
end


 `include "tb_performance.vh"
 `include "tb_m05_origin_checks.vh"
 `include "tb_external_backpressure.vh"
 `include "tb_precision_diagnostics.vh"
 `include "tb_v3_performance.vh"
 `include "tb_cancel_restart.vh"
integer adapter_fd,adapter_i;
initial adapter_fd=$fopen("actual_adapter_gate.txt","w");
always @(posedge clk)if(rst_n&&dut.u04.net.done)begin
 $fdisplay(adapter_fd,"frame %0d epoch %0d threshold %04h active %0d total 300",`V2_CASE_LOCAL,test_epoch,dut.u04.net.threshold,dut.u04.net.active_count);
 for(adapter_i=0;adapter_i<300;adapter_i=adapter_i+1)$fdisplay(adapter_fd,"anchor %0d score %08h active %0d",adapter_i,dut.u04.net.scores[adapter_i],dut.u04.net.active[adapter_i]);
 $fflush(adapter_fd);
end
endmodule


`timescale 1ns/1ps
module tb_pixel_banks;
reg clk=0;always #5 clk=~clk;reg rst_n=0;reg[7:0]ready=0;wire[7:0]valid;wire[1607:0]payload;
reg[47:0]wpv=0;reg[3071:0]wpd=0;reg[383:0]wpi=0;reg[2047:0]seen=0;
reg[7:0]held_valid=0;reg[1607:0]held_data;integer i,j,p,n=0,cycles=0;reg reading=0;
function[63:0]pattern;input integer slot,pixel;begin pattern=64'h3c00380034003000^(slot<<8)^pixel;end endfunction
m09_raster dut(.clk(clk),.rst_n(rst_n),.flush_valid(1'b0),.flush_epoch(32'b0),
 .i1009c_valid(1'b0),.i1009c_payload(410'b0),.i0809_valid(1'b0),.i0809_payload(232'b0),
 .i0910r_ready(1'b1),.i1009d_valid(1'b0),.i1009d_payload(322'b0),.i1009e_valid(1'b0),.i1009e_payload(232'b0),
 .i0910p_valid(valid),.i0910p_ready(ready),.i0910p_payload(payload),.i0910e_ready(1'b1),
 .i0905_ready(48'b0),.i0509_valid(48'b0),.i0509_payload(10464'b0));
always @(posedge clk)if(reading)begin
 cycles=cycles+1;
 for(j=0;j<8;j=j+1)begin
  if(held_valid[j]&&(!valid[j]||payload[j*201+:201]!==held_data[j*201+:201]))begin $display("FAIL pixel hold port=%d",j);$finish;end
  if(valid[j]&&ready[j])begin
   p=payload[j*201+96+:32];
   if(p<0||p>=2048||seen[p]||payload[j*201+128+:64]!==pattern(p/256,p%256))begin $display("FAIL pixel data addr=%d port=%d data=%h",p,j,payload[j*201+128+:64]);$finish;end
   if(payload[j*201+:96]!=={32'd2,32'd1,32'd7})begin $display("FAIL pixel tags");$finish;end
   seen[p]=1;n=n+1;
  end
 end
 held_valid=valid&~ready;held_data=payload;
 if(cycles==40&&n<288)begin $display("FAIL pixel throughput outputs=%d in40cycles",n);$finish;end
 if(n==2048)begin $display("PASS PIXEL BANKS all2048, full-rate window, random backpressure, held payload cycles=%0d",cycles);$finish;end
 if(cycles>3000)begin $display("FAIL pixel timeout n=%d",n);$finish;end
end
always @(negedge clk)if(reading)begin
 if(cycles<40)ready=255;else for(i=0;i<8;i=i+1)ready[i]=((cycles+i*3)%11)>=4;
end
initial begin
 repeat(3)@(negedge clk);rst_n=1;
 force dut.pixel_valid=wpv;force dut.pixel_data=wpd;force dut.pixel_index=wpi;force dut.lane_done=48'b0;force dut.finish_request=48'b0;
 dut.slot_valid=255;dut.slot_complete=0;dut.fe[0]=7;dut.fl[0]=1;dut.ft[0]=2;dut.fw[0]=16;dut.fh[0]=128;
 for(i=0;i<8;i=i+1)begin
  dut.slot_frame[i]=0;dut.slot_tile[i]=i;dut.slot_lane[i]=i;dut.lane_slot[i]=i;
  dut.slot_origin_x[i]=0;dut.slot_origin_y[i]=i*16;
  dut.slot_visible[i]=0;dut.slot_sent[i]=0;dut.slot_ack[i]=0;dut.slot_reserved[i]=0;dut.slot_expected[i]=0;dut.slot_acked[i]=0;
 end
 wpv=48'hff;
 for(i=0;i<256;i=i+1)begin
  for(j=0;j<8;j=j+1)begin wpi[j*8+:8]=i;wpd[j*64+:64]=pattern(j,i);end
  @(negedge clk);
 end
 wpv=0;dut.slot_complete=255;reading=1;ready=255;
end
endmodule

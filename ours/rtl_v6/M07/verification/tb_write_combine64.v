`timescale 1ns/1ps
module tb_write_combine64;
 reg clk=0;always #1 clk=~clk;reg rst_n=0,cancel=0,drain=0,iv=0,ready=0;
 reg [63:0] addr,key;wire ir,ov,empty,dup;wire [63:0] oa;wire [511:0] od;wire [9:0] nb;
 m07_write_combine64 dut(clk,rst_n,cancel,drain,iv,ir,addr,key,ov,ready,oa,od,nb,empty,dup);
 reg [63:0] expected[0:4095];reg [4095:0] valid=0,seen=0;
 integer tick=0,received=0,sent=0,transactions=0,full=0,i,j,p,seed=19,phase=0;
 task send;input integer id;begin
  @(negedge clk);addr=64'h100000+id*8;key=64'h5633000000000000+id;iv=1;
  @(posedge clk);while(!ir)@(posedge clk);
  if(phase==0)begin expected[id]=key;valid[id]=1;sent=sent+1;end
  @(negedge clk);iv=0;
 end endtask
 always @(negedge clk)if(rst_n)ready=($random(seed)&7)!=0;
 always @(posedge clk)if(rst_n)begin
  tick=tick+1;if(tick>25000)begin $display("FAIL combiner timeout");$finish;end
  if(ov&&ready&&phase==0)begin
   if(nb==0||nb>512||nb%64!=0||oa[2:0]!=0)begin $display("FAIL output envelope");$finish;end
   transactions=transactions+1;if(nb==512)full=full+1;
   for(j=0;j<8;j=j+1)if(j<nb/64)begin
    p=(oa-64'h100000)/8+j;
    if(p<0||p>=4096||!valid[p]||seen[p]||od[j*64+:64]!==expected[p])begin
     $display("FAIL hole/duplicate/data id=%0d data=%h",p,od[j*64+:64]);$finish;
    end
    seen[p]=1;received=received+1;
   end
  end
 end
 initial begin
  repeat(4)@(negedge clk);rst_n=1;
  // Fully populated lines, holes at both ends, disjoint runs and collisions.
  for(i=0;i<128;i=i+1)send(i);
  send(256);send(263);send(260);send(261);send(1024+256);send(2048+263);
  for(i=0;i<200;i=i+1)send(512+i*3);
  @(negedge clk);drain=1;wait(empty);@(negedge clk);
  if(sent!=received||valid!==seen||full<16||dup)begin $display("FAIL conservation %d/%d full=%d",sent,received,full);$finish;end
  // Duplicate is detected, then cancellation clears partial/blocked eviction.
  phase=1;drain=0;send(0);send(0);repeat(4)@(negedge clk);
  if(!dup)begin $display("FAIL duplicate not detected");$finish;end
  cancel=1;@(negedge clk);cancel=0;
  if(!empty||dup)begin $display("FAIL cancel did not clear");$finish;end
  // New legal traffic after cancellation is checked, not just idle ACK.
  phase=0;valid=0;seen=0;sent=0;received=0;send(1300);send(1301);
  drain=1;wait(empty);@(negedge clk);
  if(sent!=received||valid!==seen)begin $display("FAIL recovery");$finish;end
  $display("PASS WRITE_COMBINE64 full=%0d transactions=%0d sparse/collision/backpressure/cancel/recovery",full,transactions);$finish;
 end
endmodule

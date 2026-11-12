`timescale 1ns/1ps
// Exercise genuine same-row SRAM read/write collisions with continuous input.
// The SRAM model poisons its read output; only valid forwarding may recover it.
module tb_combine_forwarding;
 reg clk=0; always #1 clk=~clk;
 reg rst_n=0,drain=0,iv=0,ready=0;
 reg [63:0] addr=0,key=0;
 wire ir,ov,empty,dup; wire [63:0] oa; wire [511:0] od; wire [9:0] nb;
 m07_write_combine64 dut(clk,rst_n,1'b0,drain,iv,ir,addr,key,ov,ready,oa,od,nb,empty,dup);
 integer tick=0,sent=0,received=0,i,j,p;
 reg [127:0] seen=0;
 reg stalled=0; reg [63:0] held_addr; reg [511:0] held_data; reg [9:0] held_bits;
 always @(negedge clk) ready=(tick%7!=2 && tick%7!=3);
 always @(posedge clk) if(rst_n)begin
  tick=tick+1;
  if(tick>2000)begin $display("FAIL forwarding timeout");$finish;end
  if(stalled && (!ov || oa!==held_addr || od!==held_data || nb!==held_bits))begin
   $display("FAIL stalled output changed");$finish;
  end
  stalled=ov&&!ready;held_addr=oa;held_data=od;held_bits=nb;
  if(iv&&ir)sent=sent+1;
  if(ov&&ready)begin
   if(nb!==10'd512)begin $display("FAIL incomplete continuous line");$finish;end
   for(j=0;j<8;j=j+1)begin
    p=(oa-64'h100000)/8+j;
    if(p<0 || p>=128)begin $display("FAIL output address");$finish;end
    if(seen[p] || od[j*64+:64] !== (64'h5633000000000000+p))begin
     $display("FAIL forwarding data id=%0d",p);$finish;
    end
    seen[p]=1;received=received+1;
   end
  end
 end
 initial begin
  repeat(4)@(negedge clk);rst_n=1;
  for(i=0;i<128;i=i+1)begin
   @(negedge clk);iv=1;addr=64'h100000+i*8;key=64'h5633000000000000+i;
   @(posedge clk);while(!ir)@(posedge clk);
  end
  @(negedge clk);iv=0;drain=1;
  wait(empty);@(negedge clk);
  if(sent!=128 || received!=128 || seen!=={128{1'b1}} || dup)begin
   $display("FAIL forwarding conservation");$finish;
  end
  if(dut.payload_sram.banks[0].slices[0].mem.collisions==0)begin
   $display("FAIL collision scenario not exercised");$finish;
  end
  $display("PASS COMBINE_FORWARDING records=%0d collisions_per_slice=%0d",received,dut.payload_sram.banks[0].slices[0].mem.collisions);
  $finish;
 end
endmodule

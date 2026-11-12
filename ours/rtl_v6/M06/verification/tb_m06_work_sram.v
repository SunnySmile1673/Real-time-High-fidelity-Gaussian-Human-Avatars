`timescale 1ns/1ps
// Compare the byte-addressed work scratchpad against a byte scoreboard.
module tb_m06_work_sram;
 reg clk=0;always #5 clk=~clk;
 reg re=0,we=0;
 reg [13:0] ra=0,wa=0;
 reg [15:0] mask=0;
 reg [127:0] d=0;
 wire [223:0] q;
 reg [223:0] held;
 reg [7:0] reference[0:16383];
 m06_work_sram dut(clk,re,ra,q,we,wa,mask,d);
 task put;
  input [13:0] address;
  input [15:0] enabled;
  input [7:0] value;
  integer i;
  begin
   @(negedge clk);we=1;wa=address;mask=enabled;
   for(i=0;i<16;i=i+1)begin
    d[i*8+:8]=value+i;
    if(enabled[i])reference[address+i]=value+i;
   end
   @(posedge clk);#2;
   if(q!==held)begin $display("FAIL hold during write");$finish;end
   @(negedge clk);we=0;
  end
 endtask
 task get;
  input [13:0] address;
  integer i;
  begin
   @(negedge clk);re=1;ra=address;
   @(posedge clk);#2;
   for(i=0;i<28;i=i+1)
    if(q[i*8+:8]!==reference[address+i])begin
     $display("FAIL read address %d byte %d got %h want %h",address,i,q[i*8+:8],reference[address+i]);
     $finish;
    end
   held=q;
   @(negedge clk);re=0;
  end
 endtask
 integer i;
 initial begin
  repeat(2)@(negedge clk);held=q;
  for(i=0;i<4;i=i+1)put(i*16,16'hffff,16+i*19);
  get(0);get(1);get(2);get(3);get(28);get(29);get(30);get(31);
  put(31,16'h55aa,8'hb0);
  get(20);get(31);get(36);
  put(16352,16'hffff,8'h22);put(16368,16'hffff,8'h55);
  put(16367,16'h8001,8'hb3);
  get(16356);
  $display("PASS scratchpad vendor byte masks, bank crossing, output hold, last row");
  $finish;
 end
endmodule

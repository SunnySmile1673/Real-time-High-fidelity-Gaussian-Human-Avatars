`timescale 1ns/1ps
module visibility_boundary_case #(parameter BANKS=8,WORDS=7500)(output reg done);
 reg clk=0;always #5 clk=~clk;
 reg re=0,we=0;reg [3:0] rb=0,wb=0;reg [31:0] ri=0,wi=0,wd=0;
 wire [31:0] q;integer b,i,checks=0;reg [31:0] held;
 m10_visibility_words #(.BANKS(BANKS),.WORDS(WORDS)) dut(clk,re,rb,ri,q,we,wb,wi,wd);
 task check;input [31:0] expected;begin
  checks=checks+1;if(q!==expected)begin $display("FAIL VIS bank=%0d index=%0d expected=%h actual=%h",rb,ri,expected,q);$finish;end
 end endtask
 initial begin
  done=0;
  for(b=0;b<BANKS;b=b+1)begin
   for(i=0;i<WORDS;i=i+1)begin
    @(negedge clk);we=1;wb=b;wi=i;wd=(b<<24)^i^32'h12345678;
   end
  end
  @(negedge clk);we=0;
  for(b=BANKS-1;b>=0;b=b-1)begin
   for(i=0;i<WORDS;i=i+1)begin
    @(negedge clk);re=1;rb=b;ri=i;@(posedge clk);#1;check((b<<24)^i^32'h12345678);
   end
  end
  held=q;
  // Nonexistent word 7500 / 512 holds previous read and cannot change tail.
  @(negedge clk);we=1;wb=0;wi=WORDS;wd=0;rb=0;ri=WORDS;
  @(posedge clk);#1;check(held);
  @(negedge clk);we=0;rb=0;ri=WORDS-1;@(posedge clk);#1;check((WORDS-1)^32'h12345678);
  held=q;@(negedge clk);re=0;rb=1;ri=0;@(posedge clk);#1;check(held);
  if(BANKS<16)begin
   @(negedge clk);re=1;rb=BANKS;ri=0;we=1;wb=BANKS;wi=0;wd=0;
   @(posedge clk);#1;check(held);
  end
  $display("PASS VIS_BOUNDARY BANKS=%0d WORDS=%0d checks=%0d seed=directed",BANKS,WORDS,checks);done=1;
 end
endmodule
module tb_visibility_boundaries;
 wire a,b;
 visibility_boundary_case x(a);
 visibility_boundary_case #(.BANKS(16),.WORDS(512)) y(b);
 initial begin wait(a&&b);$display("PASS VIS ALL");$finish;end
 initial begin #2000000;$display("FAIL timeout");$finish;end
endmodule

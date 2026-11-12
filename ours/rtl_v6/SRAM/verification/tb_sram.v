`timescale 1ns/1ps
module sram_case #(parameter W=32,D=12288,A=14,PW=32,PD=512,PA=9)(output reg done);
 reg clk=0;always #5 clk=~clk;
 reg re=0,we=0;reg [A-1:0] ra=0,wa=0;reg [W-1:0] d=0;
 wire [W-1:0] q;reg [W-1:0] expect_data,held;integer i,checks=0,seed=29;
 skegs_sram #(.WIDTH(W),.DEPTH(D),.AW(A),.PW(PW),.PD(PD),.PA(PA)) dut(clk,re,ra,q,we,wa,d);
 task check;input [W-1:0] expected;begin
  checks=checks+1;if(q!==expected)begin $display("FAIL SRAM D=%0d address=%0d expected=%h actual=%h",D,ra,expected,q);$finish;end
 end endtask
 initial begin
  done=0;
  // Uninitialized output and first unprogrammed read must stay unknown.
  @(negedge clk);re=1;ra=0;@(posedge clk);#1;check({W{1'bx}});
  // Every logical address: includes every physical bank's first/last words.
  for(i=0;i<D;i=i+1)begin
   @(negedge clk);re=0;we=1;wa=i;d=i^32'h9abc1234;
  end
  @(negedge clk);we=0;
  for(i=0;i<D;i=i+1)begin
   @(negedge clk);re=1;ra=i;@(posedge clk);#1;check(i^32'h9abc1234);
  end
  held=q;@(negedge clk);re=0;ra=0;repeat(3)begin @(posedge clk);#1;check(held);end
  // Distinct-address simultaneous access and continued writes while read disabled.
  @(negedge clk);re=1;ra=D-1;we=1;wa=0;d=123;
  @(posedge clk);#1;check((D-1)^32'h9abc1234);
  @(negedge clk);we=0;ra=0;@(posedge clk);#1;check(123);
  // Deliberate collision must poison read, but commit write.
  @(negedge clk);we=1;wa=0;d=456;@(posedge clk);#1;check({W{1'bx}});
  @(negedge clk);we=0;@(posedge clk);#1;check(456);
  if(D==1125)begin
   held=q;@(negedge clk);re=1;ra=D;we=1;wa=D;d=777;
   @(posedge clk);#1;check(held);
   @(negedge clk);we=0;ra=0;@(posedge clk);#1;check(456);
  end
  for(i=0;i<200;i=i+1)begin
   @(negedge clk);re=0;we=1;wa=($random(seed)&32'h7fffffff)%D;d=$random(seed);expect_data=d;
   @(negedge clk);we=0;re=1;ra=wa;@(posedge clk);#1;check(expect_data);
  end
  $display("PASS SRAM W=%0d D=%0d checks=%0d seed=29",W,D,checks);done=1;
 end
endmodule
module tb_sram;
 wire a,b,c,d,e,f,g;
 sram_case x(a);
 sram_case #(.D(7500),.A(32)) y(b);
 sram_case #(.W(128),.D(128),.A(7),.PW(64),.PD(128),.PA(7)) z(c);
 sram_case #(.W(512),.D(128),.A(7),.PW(64),.PD(128),.PA(7)) u(d);
 sram_case #(.W(11),.D(1125),.A(11)) coeff(e);
 sram_case #(.W(128),.D(256),.A(8),.PW(64),.PD(128),.PA(7)) ct(f);
 sram_case #(.W(64),.D(256),.A(8),.PW(64),.PD(128),.PA(7)) pixel(g);
 initial begin wait(a&&b&&c&&d&&e&&f&&g);$display("PASS ALL SRAM");$finish;end
 initial begin #1000000;$display("FAIL timeout");$finish;end
endmodule

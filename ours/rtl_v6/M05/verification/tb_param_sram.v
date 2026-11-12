`timescale 1ns/1ps
module tb_param_sram;
reg clk=0;always #5 clk=~clk;
reg rst_n=0,clear=0,lookup=0,fill=0;reg[175:0]key=0,fill_key=0;reg[127:0]fill_data=0;
wire hit;wire[127:0]data;
m05_param_cache dut(clk,rst_n,clear,lookup,key,hit,data,fill,fill_key,fill_data);
integer i;
task check;input ok;begin if(ok!==1'b1)begin $display("FAIL param SRAM time=%0t",$time);$finish;end end endtask
task step;begin @(posedge clk);#1;end endtask
initial begin
 step;@(negedge clk);rst_n=1;
 for(i=0;i<128;i=i+1)begin fill=1;fill_key=i;fill_data=128'h100000000+i;step;@(negedge clk);end
 fill=0;
 for(i=0;i<128;i=i+1)begin lookup=1;key=i;step;check(hit&&data==128'h100000000+i);@(negedge clk);end
 key=176'd256;step;check(!hit);@(negedge clk);
 fill=1;fill_key=key;fill_data=128'habcdef;step;check(hit&&data==128'habcdef);@(negedge clk);
 fill=0;lookup=0;step;check(!hit&&data==128'habcdef);@(negedge clk);
 lookup=1;step;check(hit&&data==128'habcdef);@(negedge clk);
 clear=1;step;check(!hit);@(negedge clk);clear=0;step;check(!hit);
 $display("PASS PARAM CACHE boundary, collision bypass, hold, clear");$finish;
end
endmodule

`timescale 1ns/1ps
module tb_local_writeback;
reg clk=0;always #5 clk=~clk;
reg rst_n=0,start=0,load_valid=0;reg[3:0]program=0;reg[9:0]load_addr=0,observe_addr=0;reg[31:0]load_data=0;
wire[31:0]a,b;wire busy_a,done_a,err_a,busy_b,done_b,err_b;
m06_cluster dut(clk,rst_n,start,program,load_valid,load_addr,load_data,observe_addr,a,busy_a,done_a,err_a);
m06_cluster_v4_reference refdut(clk,rst_n,start,program,load_valid,load_addr,load_data,observe_addr,b,busy_b,done_b,err_b);
integer p,i,cycles;reg[31:0]rng=32'h8971;
initial begin
 repeat(2)@(negedge clk);rst_n=1;
 for(p=0;p<13;p=p+1)begin
  program=p;load_valid=1;
  for(i=0;i<128;i=i+1)begin
   rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
   load_addr=i;load_data={1'b0,8'h3e,rng[22:0]};@(negedge clk);
  end
  load_valid=0;start=1;@(negedge clk);start=0;cycles=0;
  while(!done_a&&cycles<100000)begin @(negedge clk);cycles=cycles+1;end
  if(!done_a||busy_b||err_a!==err_b)begin $display("FAIL timeout");$finish;end
  for(i=0;i<544;i=i+1)begin observe_addr=i;@(negedge clk);#1;
   if(a!==b)begin $display("FAIL data p=%0d word=%0d a=%h b=%h",p,i,a,b);$finish;end
  end
  $display("CHECK program=%0d cycles=%0d",p,cycles);
 end
 $display("PASS LOCAL WRITEBACK programs 0..12, all 544 words and terminal status");$finish;
end
endmodule

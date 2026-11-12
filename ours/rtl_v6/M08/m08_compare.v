// Fixed V7 T3_Q500 production module; see external release documentation.
module m08_compare(
 input clk,input rst_n,input clear,
 input in_valid,output in_ready,input [63:0] key_a,key_b,
 input [131:0] in_tag,
 output reg out_valid,input out_ready,output reg [131:0] out_tag,
 output reg lt,eq,gt);
 wire less=key_a<key_b,equal=key_a==key_b;
 assign in_ready=!out_valid||out_ready;
 always @(posedge clk)begin
  if(!rst_n||clear)out_valid<=0;
  else if(in_ready)begin
   out_valid<=in_valid;
   if(in_valid)begin out_tag<=in_tag;lt<=less;eq<=equal;gt<=!(less||equal);end
  end
 end
endmodule

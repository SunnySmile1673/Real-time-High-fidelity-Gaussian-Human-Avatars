// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_visibility_words #(parameter BANKS=8,WORDS=7500)(
 input clk,read_enable,input [3:0] read_bank,input [31:0] read_index,
 output reg [31:0] read_data,
 input write_enable,input [3:0] write_bank,input [31:0] write_index,
 input [31:0] write_data);
 reg [31:0] memory[0:BANKS*WORDS-1];
 always @(posedge clk)begin
  if(read_enable&&read_bank<BANKS&&read_index<WORDS)
   read_data<=memory[read_bank*WORDS+read_index];
  if(write_enable&&write_bank<BANKS&&write_index<WORDS)
   memory[write_bank*WORDS+write_index]<=write_data;
 end
endmodule

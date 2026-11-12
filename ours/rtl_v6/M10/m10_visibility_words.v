// Logical bank validity and disabled-read hold match v3.
module m10_visibility_words #(parameter BANKS=8,WORDS=7500)(
 input clk,read_enable,input [3:0] read_bank,input [31:0] read_index,
 output [31:0] read_data,
 input write_enable,input [3:0] write_bank,input [31:0] write_index,
 input [31:0] write_data);
 wire re=read_enable&&read_bank<BANKS&&read_index<WORDS;
 wire we=write_enable&&write_bank<BANKS&&write_index<WORDS;
 reg [3:0] selected;
 wire [BANKS*32-1:0] returns;
 always @(posedge clk)if(re)selected<=read_bank;
 assign read_data=returns[selected*32+:32];
 genvar b;
 generate for(b=0;b<BANKS;b=b+1)begin:logical_banks
  skegs_sram #(.WIDTH(32),.DEPTH(WORDS),.AW(32)) words(
   .clk(clk),.re(re&&read_bank==b),.ra(read_index),.q(returns[b*32+:32]),
   .we(we&&write_bank==b),.wa(write_index),.d(write_data));
 end endgenerate
endmodule

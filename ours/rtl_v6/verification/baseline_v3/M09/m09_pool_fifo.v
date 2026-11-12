// Fixed V7 T3_Q500 production module; see external release documentation.
module m09_pool_fifo #(parameter W=204,DEPTH=8)(
 input clk,rst_n,in_valid,output in_ready,input [W-1:0] in_data,
 output out_valid,input out_ready,output [W-1:0] out_data);
 reg [W-1:0] memory[0:DEPTH-1];reg [2:0] rd,wr;reg [3:0] used;
 assign in_ready=used<DEPTH;assign out_valid=used!=0;assign out_data=memory[rd];
 always @(posedge clk)begin
  if(!rst_n)begin rd<=0;wr<=0;used<=0;end
  else begin
   if(in_valid&&in_ready)begin memory[wr]<=in_data;wr<=wr+1'b1;end
   if(out_valid&&out_ready)rd<=rd+1'b1;
   case({in_valid&&in_ready,out_valid&&out_ready})
    2'b10:used<=used+1'b1;2'b01:used<=used-1'b1;default:;
   endcase
  end
 end
 generate if(DEPTH!=8)begin:unsupported
  M09_POOL_FIFO_REQUIRES_DEPTH_8 unsupported_configuration();
 end endgenerate
endmodule

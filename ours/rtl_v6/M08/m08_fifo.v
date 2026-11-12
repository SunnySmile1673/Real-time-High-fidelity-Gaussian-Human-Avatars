// Fixed V7 T3_Q500 production module; see external release documentation.
module m08_fifo #(parameter WIDTH=232, DEPTH=8, AW=3)(
 input clk,input rst_n,input clear,
 input in_valid,output in_ready,input [WIDTH-1:0] in_data,
 output out_valid,input out_ready,output [WIDTH-1:0] out_data,
 output [AW:0] occupancy);
 reg [WIDTH-1:0] mem[0:DEPTH-1];
 reg [AW-1:0] rd,wr;reg [AW:0] used;
 assign in_ready=used<DEPTH;assign out_valid=used!=0;
 assign out_data=mem[rd];assign occupancy=used;
 always @(posedge clk) begin
  if(!rst_n||clear)begin rd<=0;wr<=0;used<=0;end
  else begin
   if(in_valid&&in_ready)begin mem[wr]<=in_data;wr<=wr+1'b1;end
   if(out_valid&&out_ready)rd<=rd+1'b1;
   case({in_valid&&in_ready,out_valid&&out_ready})
    2'b10:used<=used+1'b1;2'b01:used<=used-1'b1;default:used<=used;
   endcase
  end
 end
endmodule

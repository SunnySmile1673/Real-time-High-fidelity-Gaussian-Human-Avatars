// Fixed V7 T3_Q500 production module; see external release documentation.
module m06_fifo #(parameter W=32, DEPTH=8, AW=clog2(DEPTH),
 parameter RAM_STYLE="auto") (
 input wire clk, rst_n, clear,
 input wire in_valid, output wire in_ready, input wire [W-1:0] in_data,
 output wire out_valid, input wire out_ready, output wire [W-1:0] out_data,
 output reg [AW:0] level
);
 function integer clog2;
  input integer value;
  integer remaining;
  begin
   remaining=value-1;clog2=0;
   while(remaining>0)begin remaining=remaining>>1;clog2=clog2+1;end
  end
 endfunction

 reg [W-1:0] mem [0:DEPTH-1];
 reg [W-1:0] ram_head, bypass_head;reg use_ram;
 reg [AW-1:0] rd, wr;
 assign in_ready=level<DEPTH;
 assign out_valid=level!=0;
 wire push=in_valid&&in_ready, pop=out_valid&&out_ready;
 wire [AW-1:0] next_rd=rd==DEPTH-1?0:rd+1'b1;
 assign out_data=use_ram?ram_head:bypass_head;
 always @(posedge clk) begin
  if(push)mem[wr]<=in_data;
  if(pop&&level>1)ram_head<=mem[next_rd];
  if(push&&(level==0||(pop&&level==1)))bypass_head<=in_data;
  if(pop&&level>1)use_ram<=1;
  else if(push&&(level==0||(pop&&level==1)))use_ram<=0;
 end
 always @(posedge clk) begin
  if (!rst_n||clear) begin rd<=0;wr<=0;level<=0; end
  else begin
   if(push) begin wr<=wr==DEPTH-1?0:wr+1'b1;end
   if(pop) rd<=rd==DEPTH-1?0:rd+1'b1;
   case ({push,pop}) 2'b10:level<=level+1'b1;2'b01:level<=level-1'b1;default:;endcase
  end
 end
endmodule

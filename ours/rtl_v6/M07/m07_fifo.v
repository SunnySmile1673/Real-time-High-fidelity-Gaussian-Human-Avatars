// Fixed V7 T3_Q500 production module; see external release documentation.
module m07_fifo #(parameter W=32, DEPTH=8, AW=clog2(DEPTH), USE_SRAM=0) (
 input wire clk,rst_n,clear,input wire in_valid,output wire in_ready,input wire [W-1:0] in_data,
 output wire out_valid,input wire out_ready,output wire [W-1:0] out_data,output reg [AW:0] level
);
 function integer clog2;
  input integer value;
  integer remaining;
  begin
   remaining=value-1;clog2=0;
   while(remaining>0)begin remaining=remaining>>1;clog2=clog2+1;end
  end
 endfunction

 reg [AW-1:0] rd,wr;
 wire [W-1:0] ram_head;reg [W-1:0] bypass_head;reg use_ram;
 assign in_ready=level<DEPTH; assign out_valid=level!=0;
 wire push=in_valid&&in_ready,pop=out_valid&&out_ready;
 wire [AW-1:0] next_rd=rd==DEPTH-1?0:rd+1'b1;
 assign out_data=use_ram?ram_head:bypass_head;
 generate if(USE_SRAM)begin:payload_sram
  skegs_sram #(.WIDTH(W),.DEPTH(DEPTH),.AW(AW),.PW(64),.PD(128),.PA(7)) storage(
   .clk(clk),.re(rst_n&&!clear&&pop&&level>1),.ra(next_rd),.q(ram_head),
   .we(rst_n&&!clear&&push),.wa(wr),.d(in_data));
 end else begin:payload_registers
  reg [W-1:0] mem[0:DEPTH-1];
  reg [W-1:0] q;
  assign ram_head=q;
  always @(posedge clk)begin
   if(push)mem[wr]<=in_data;
   if(pop&&level>1)q<=mem[next_rd];
  end
 end endgenerate
 always @(posedge clk)begin
  if(push&&(level==0||(pop&&level==1)))bypass_head<=in_data;
  if(pop&&level>1)use_ram<=1;
  else if(push&&(level==0||(pop&&level==1)))use_ram<=0;
 end
 always @(posedge clk)begin
  if(!rst_n||clear)begin rd<=0;wr<=0;level<=0;end
  else begin
   if(push)begin wr<=wr==DEPTH-1?0:wr+1'b1;end
   if(pop)rd<=rd==DEPTH-1?0:rd+1'b1;
   case({push,pop})2'b10:level<=level+1'b1;2'b01:level<=level-1'b1;default:;endcase
  end
 end
endmodule

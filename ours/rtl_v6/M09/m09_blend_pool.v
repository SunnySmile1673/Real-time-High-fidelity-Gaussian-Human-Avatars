// Fixed V7 T3_Q500 production module; see external release documentation.
module m09_blend_pool #(parameter LANES=48,PHYSICAL_BLENDS=24,DEPTH=8,ALPHA_FORMAT=1,
 parameter CTW=96+12+9,REQUEST_W=CTW+75,RESPONSE_W=CTW+76)(
 input clk,rst_n,input [LANES-1:0] in_valid,output [LANES-1:0] in_ready,
 input [LANES*REQUEST_W-1:0] requests,
 output [LANES-1:0] out_valid,input [LANES-1:0] out_ready,
 output [LANES*RESPONSE_W-1:0] responses,output [LANES-1:0] empty);
 generate if(LANES!=48||PHYSICAL_BLENDS!=24)begin:unsupported
  M09_POOL_REQUIRES_48_LOGICAL_24_PHYSICAL unsupported_profile();
 end endgenerate
 genvar g;
 generate for(g=0;g<PHYSICAL_BLENDS;g=g+1)begin:physical
  localparam L0=g*2,L1=g*2+1;
  reg rr;reg [3:0] credit0,credit1;
  wire eligible0=in_valid[L0]&&credit0<DEPTH;
  wire eligible1=in_valid[L1]&&credit1<DEPTH;
  wire select1=eligible1&&(!eligible0||rr);
  wire [5:0] sel=select1?L1:L0;
  wire iv=eligible0||eligible1;wire ir,ov;wire [8:0] ot;
  wire [REQUEST_W-1:0] request=(select1?requests[L1*REQUEST_W+:REQUEST_W]:requests[L0*REQUEST_W+:REQUEST_W]);
  wire [CTW-1:0] oc;wire [63:0] rgba;wire stop,skip,error,finish,pipe_empty;
  wire fire=iv&&ir;
  wire pop0=out_valid[L0]&&out_ready[L0],pop1=out_valid[L1]&&out_ready[L1];
  assign in_ready[L0]=iv&&ir&&!select1;assign in_ready[L1]=iv&&ir&&select1;
  assign empty[L0]=credit0==0;assign empty[L1]=credit1==0;
  always @(posedge clk)begin
   if(!rst_n)begin rr<=0;credit0<=0;credit1<=0;end
   else begin
    if(fire)rr<=!select1;
    credit0<=credit0+(fire&&!select1?4'd1:4'd0)-(pop0?4'd1:4'd0);
    credit1<=credit1+(fire&&select1?4'd1:4'd0)-(pop1?4'd1:4'd0);
   end
  end
  m09_blend #(.TAG(9),.ALPHA_FORMAT(ALPHA_FORMAT)) blend(.clk(clk),.rst_n(rst_n),
   .in_valid(iv),.in_ready(ir),.in_tag({select1,request[7:0]}),
   .finish(request[REQUEST_W-1]),.negative_q(request[REQUEST_W-2]),.low_alpha(request[REQUEST_W-3]),
   .alpha(request[REQUEST_W-4-:16]),.rgb(request[CTW+8+:48]),.ct(request[8+:CTW]),
   .out_valid(ov),.out_ready(1'b1),.out_tag(ot),.out_ct(oc),.rgba(rgba),
   .out_stop(stop),.out_skip(skip),.out_error(error),.out_finish(finish),.empty(pipe_empty));
  wire space0,space1;
  m09_pool_fifo #(.W(RESPONSE_W),.DEPTH(DEPTH)) return0(.clk(clk),.rst_n(rst_n),
   .in_valid(ov&&!ot[8]),.in_ready(space0),.in_data({finish,error,skip,stop,rgba,oc,ot[7:0]}),
   .out_valid(out_valid[L0]),.out_ready(out_ready[L0]),.out_data(responses[L0*RESPONSE_W+:RESPONSE_W]));
  m09_pool_fifo #(.W(RESPONSE_W),.DEPTH(DEPTH)) return1(.clk(clk),.rst_n(rst_n),
   .in_valid(ov&&ot[8]),.in_ready(space1),.in_data({finish,error,skip,stop,rgba,oc,ot[7:0]}),
   .out_valid(out_valid[L1]),.out_ready(out_ready[L1]),.out_data(responses[L1*RESPONSE_W+:RESPONSE_W]));
 end endgenerate
endmodule

// Fixed V7 T3_Q500 production module; see external release documentation.
module m05_kernel_pool #(parameter LANES=48,PHYSICAL_KERNELS=24,RETURN_DEPTH=8)(
 input clk,rst_n,flush,enable,pre_active,pmce,pace,
 input [LANES-1:0] in_valid,output [LANES-1:0] in_ready,
 input [LANES*224-1:0] requests,input [LANES*128-1:0] parameters,
 input [LANES*16-1:0] origin_x,origin_y,width,height,
 input [LANES*8-1:0] status,
 output [LANES-1:0] out_valid,input [LANES-1:0] out_ready,
 output [LANES*218-1:0] responses,
 output [LANES*32-1:0] debug_q,debug_exp,debug_alpha,
 output [LANES-1:0] empty,
 input [2303:0] pma,pmb,input [1919:0] paa,pab,
 output [LANES*288-1:0] my,output [LANES*192-1:0] ay);
 generate if(LANES!=48||PHYSICAL_KERNELS!=24)begin:unsupported
  M05_POOL_REQUIRES_48_LOGICAL_24_PHYSICAL unsupported_profile();
 end endgenerate
 genvar g,k;
 generate for(g=0;g<PHYSICAL_KERNELS;g=g+1)begin:physical
  localparam L0=g*2,L1=g*2+1;
  reg rr;reg [3:0] credit0,credit1;
  wire eligible0=in_valid[L0]&&credit0<RETURN_DEPTH;
  wire eligible1=in_valid[L1]&&credit1<RETURN_DEPTH;
  wire select1=eligible1&&(!eligible0||rr);
  wire [5:0] sel=select1?L1:L0;
  wire iv=enable&&(eligible0||eligible1)&&!flush;
  wire ir,ov,kernel_ce,pipe_empty;
  wire [217:0] response;wire [31:0] dq,de,da;
  wire [287:0] ma,mb;wire [191:0] aa,ab;
  reg [37:0] owner;
  wire fire=iv&&ir;
  assign in_ready[L0]=iv&&ir&&!select1;
  assign in_ready[L1]=iv&&ir&&select1;
  wire pop0=out_valid[L0]&&out_ready[L0],pop1=out_valid[L1]&&out_ready[L1];
  assign empty[L0]=credit0==0;assign empty[L1]=credit1==0;
  always @(posedge clk)begin
   if(!rst_n||flush)begin rr<=0;credit0<=0;credit1<=0;owner<=0;end
   else begin
    if(fire)rr<=!select1;
    credit0<=credit0+(fire&&!select1?4'd1:4'd0)-(pop0?4'd1:4'd0);
    credit1<=credit1+(fire&&select1?4'd1:4'd0)-(pop1?4'd1:4'd0);
    if(kernel_ce)owner<={owner[36:0],select1};
   end
  end
  m05_lane kernel(.clk(clk),.rst_n(rst_n),.enable(enable),.flush(flush),
   .in_valid(iv),.in_ready(ir),.request((select1?requests[L1*224+:224]:requests[L0*224+:224])),
   .param_data((select1?parameters[L1*128+:128]:parameters[L0*128+:128])),.origin_x((select1?origin_x[L1*16+:16]:origin_x[L0*16+:16])),.origin_y((select1?origin_y[L1*16+:16]:origin_y[L0*16+:16])),
   .width((select1?width[L1*16+:16]:width[L0*16+:16])),.height((select1?height[L1*16+:16]:height[L0*16+:16])),.input_status((select1?status[L1*8+:8]:status[L0*8+:8])),
   .out_valid(ov),.out_ready(1'b1),.response(response),.debug_q(dq),.debug_exp(de),.debug_alpha(da),
   .ce(kernel_ce),.empty(pipe_empty),.mul_a(ma),.mul_b(mb),.mul_y(my[g*288+:288]),
   .add_a(aa),.add_b(ab),.add_y(ay[g*192+:192]));
  wire [313:0] result0,result1;wire space0,space1;
  m05_fifo #(.W(314),.DEPTH(RETURN_DEPTH)) return0(.clk(clk),.rst_n(rst_n),.clear(flush),
   .in_valid(ov&&!owner[37]&&!flush),.in_ready(space0),.in_data({dq,de,da,response}),
   .out_valid(out_valid[L0]),.out_ready(out_ready[L0]),.out_data(result0),.level());
  m05_fifo #(.W(314),.DEPTH(RETURN_DEPTH)) return1(.clk(clk),.rst_n(rst_n),.clear(flush),
   .in_valid(ov&&owner[37]&&!flush),.in_ready(space1),.in_data({dq,de,da,response}),
   .out_valid(out_valid[L1]),.out_ready(out_ready[L1]),.out_data(result1),.level());
  assign {debug_q[L0*32+:32],debug_exp[L0*32+:32],debug_alpha[L0*32+:32],responses[L0*218+:218]}=result0;
  assign {debug_q[L1*32+:32],debug_exp[L1*32+:32],debug_alpha[L1*32+:32],responses[L1*218+:218]}=result1;
  for(k=0;k<9;k=k+1)begin:mults
   wire [31:0] a,b;wire ce;
   if(g*9+k<72)begin
    assign a=pre_active?pma[(g*9+k)*32+:32]:ma[k*32+:32];
    assign b=pre_active?pmb[(g*9+k)*32+:32]:mb[k*32+:32];
   end else begin assign a=ma[k*32+:32];assign b=mb[k*32+:32];end
   assign ce=pre_active?((g*9+k<72)&&pmce):(kernel_ce&&(fire||!pipe_empty));
   if(k<6&&10<23)begin:narrow_q
    m05_precision_mul #(.M(10),.SHARED(g*9+k<72)) mul(.clk(clk),.rst_n(rst_n),.ce(ce),.kernel_mode(!pre_active),.a(a),.b(b),.y(my[(g*9+k)*32+:32]));
   end else if(k>=7&&12<23)begin:narrow_alpha
    m05_precision_mul #(.M(12),.SHARED(g*9+k<72)) mul(.clk(clk),.rst_n(rst_n),.ce(ce),.kernel_mode(!pre_active),.a(a),.b(b),.y(my[(g*9+k)*32+:32]));
   end else begin:full_precision
    m05_mul mul(.clk(clk),.rst_n(rst_n),.ce(ce),.a(a),.b(b),.y(my[(g*9+k)*32+:32]));
   end
  end
  for(k=0;k<6;k=k+1)begin:adds
   wire [31:0] a,b;wire ce,unused;
   if(g*6+k<60)begin
    assign a=pre_active?paa[(g*6+k)*32+:32]:aa[k*32+:32];
    assign b=pre_active?pab[(g*6+k)*32+:32]:ab[k*32+:32];
   end else begin assign a=aa[k*32+:32];assign b=ab[k*32+:32];end
   assign ce=pre_active?((g*6+k<60)&&pace):(kernel_ce&&(fire||!pipe_empty));
   m05_fp32_add add(.clk(clk),.rst_n(rst_n),.ce(ce),.valid(1'b1),.a(a),.b(b),.y(ay[(g*6+k)*32+:32]),.out_valid(unused));
  end
 end endgenerate
 assign my[LANES*288-1:PHYSICAL_KERNELS*288]=0;
 assign ay[LANES*192-1:PHYSICAL_KERNELS*192]=0;
endmodule

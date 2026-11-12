// Fixed V7 T3_Q500 production module; see external release documentation.
module m09_blend #(parameter TAG=8, parameter ALPHA_FORMAT=1)(
 input clk,rst_n,input in_valid,output in_ready,input [TAG-1:0] in_tag,
 input finish,negative_q,low_alpha,input [15:0] alpha,
 input [47:0] rgb,input [12+9+96-1:0] ct,
 output out_valid,input out_ready,output [TAG-1:0] out_tag,
 output [12+9+96-1:0] out_ct,output [63:0] rgba,output out_stop,output out_skip,output out_error,
 output out_finish,output empty);
 generate if(23!=23)begin:unsupported_rgb_accumulator
  V2_RGB_ACCUMULATOR_REQUIRES_SEPARATE_IMPLEMENTATION invalid_precision();
 end endgenerate
// Binary32 integer datapath helpers; RNE, gradual underflow.
function automatic [27:0] m09_jam;
 input [27:0] a; input integer n;
 integer k; reg sticky; reg [27:0] v;
 begin
  sticky=0; v=0;
  if(n<=0) v=a;
  else if(n>=28) v={27'b0,|a};
  else begin
   v=a>>n;
   for(k=0;k<28;k=k+1) if(k<n) sticky=sticky|a[k];
   v[0]=v[0]|sticky;
  end
  m09_jam=v;
 end
endfunction
function automatic [31:0] m09_pack;
 input s; input integer exponent; input [27:0] sig;
 reg [27:0] v; reg [24:0] rounded; integer e,k,top,n;
 begin
  v=sig; e=exponent;
  if(v[27]) begin v=m09_jam(v,1); e=e+1; end
  // Priority leading-one encoder + one barrel shift, rather than 27 serial shifts.
  top=0;for(k=0;k<27;k=k+1)if(v[k])top=k;
  n=26-top;
  if(n>e-1)n=e-1;
  if(v!=0&&e>1)begin v=v<<n;e=e-n;end
  if(e<1) begin v=m09_jam(v,1-e); e=1; end
  rounded={1'b0,v[26:3]}+(v[2]&&(v[1]||v[0]||v[3]));
  if(rounded[24]) begin rounded=rounded>>1; e=e+1; end
  if(e>=255) m09_pack={s,8'hff,23'b0};
  else if(rounded==0) m09_pack={s,31'b0};
  else if(!rounded[23]) m09_pack={s,8'b0,rounded[22:0]};
  else m09_pack={s,8'b0,rounded[22:0]} | (e<<23);
 end
endfunction
function automatic [31:0] m09_half;
 input [15:0] h; integer e,k; reg [23:0] m;
 begin
  e=h[14:10];m={14'b0,h[9:0]};
  if(e==0) begin
   e=113;
   for(k=0;k<10;k=k+1) if(m!=0&&!m[10]) begin m=m<<1;e=e-1;end
   m09_half=m==0?{h[15],31'b0}:({h[15],8'b0,m[9:0],13'b0}|(e<<23));
  end else if(e==31) m09_half={h[15],8'hff,h[9:0],13'b0};
  else m09_half={h[15],8'b0,h[9:0],13'b0}|((e+112)<<23);
 end
endfunction
function automatic [15:0] m09_to_half;
 input [31:0] a;
 reg [63:0] m,v;reg guard,sticky;integer e,n,k;
 begin
  e=a[30:23]-112;m={40'b0,(a[30:23]!=0),a[22:0]};
  n=e>0?13:14-e;v=0;guard=0;sticky=0;
  if(n<64)v=m>>n;
  for(k=0;k<64;k=k+1)begin if(k==n-1)guard=m[k];if(k<n-1)sticky=sticky|m[k];end
  v=v+(guard&&(sticky||v[0]));
  if(e<=0)begin e=0;if(v[10])e=1;end
  else if(v[11])begin v=v>>1;e=e+1;end
  if(a[30:23]==255)m09_to_half={a[31],5'h1f,(a[22:0]!=0?10'h200:10'b0)};
  else if(e>=31)m09_to_half={a[31],5'h1f,10'b0};
  else m09_to_half={a[31],5'b0,v[9:0]}|(e<<10);
 end
endfunction
function automatic m09_lt;
 input [31:0] a,b;
 begin
  if(a[30:0]==0&&b[30:0]==0)m09_lt=0;
  else if(a[31]!=b[31])m09_lt=a[31];
  else m09_lt=a[31]?(a[30:0]>b[30:0]):(a[30:0]<b[30:0]);
 end
endfunction
function automatic [31:0] m09_max;
 input [31:0] a,b;begin m09_max=m09_lt(a,b)?b:a;end
endfunction
function automatic [31:0] m09_min;
 input [31:0] a,b;begin m09_min=m09_lt(a,b)?a:b;end
endfunction
// Alpha R3: unsigned finite E11M5 bias2047; code0=0, cap=0xffdf (0.984375).
// Encode unscaled FP32 product * 2^(-shift); never materialize tiny alpha in FP32.
function automatic [15:0] m09_alpha_e11_encode;
 input [31:0] product,shift;
 reg [63:0] m,v;reg guard,sticky;integer e,n,k;reg [31:0] code;
 begin
  e=product[30:23]+1920-shift;m={40'b0,(product[30:23]!=0),product[22:0]};
  n=e>0 ? 18:19-e;v=0;guard=0;sticky=0;
  if(n>=0&&n<64)v=m>>n;
  for(k=0;k<64;k=k+1)begin if(k==n-1)guard=m[k];if(k<n-1)sticky=sticky|m[k];end
  v=v+(guard&&(sticky||v[0]));
  if(e<=0)begin e=0;if(v[5])e=1;end
  else if(v[6])begin v=v>>1;e=e+1;end
  code=(e<<5)|(v&31);
  if(product[30:0]==0||shift>4096)m09_alpha_e11_encode=0;
  else if(code>32'hffdf)m09_alpha_e11_encode=16'hffdf;
  else m09_alpha_e11_encode=code[15:0];
 end
endfunction
// Rendering decoder rounds tiny values to binary32; the wire code retains full range.
function automatic [31:0] m09_alpha_e11_decode;
 input [15:0] code;integer e;reg [27:0] sig;
 begin
  e=code[15:5]-1920;sig={2'b01,code[4:0],21'b0};
  if(code[15:5]==0)m09_alpha_e11_decode=0;
  else m09_alpha_e11_decode=m09_pack(1'b0,e,sig);
 end
endfunction
 reg [14:0] v;
 wire ce=(!out_valid||out_ready)&&(in_valid||v!=0);
 wire space=!out_valid||out_ready;
 reg [TAG-1:0] tags[0:14];
 localparam TW=12+9,CTW=TW+96;
 reg [CTW-1:0] old[0:14];reg [95:0] colors[0:14];reg [31:0] a[0:6];
 reg [14:0] fin,sk,st,err;
 reg [TW-1:0] trial[0:14],weight7;
 wire [31:0] difference,w,nt,pr,pg,pb,cr,cg,cb;
 wire unused0,unused1,unused2,unused3;
 function automatic [TW-1:0] t_compact;
 input[31:0]x;
 begin t_compact={x[31:23],x[22-:12]};end
 endfunction
 function automatic [31:0] t_expand;
 input[TW-1:0]x;
 begin t_expand={x,{(23-12){1'b0}}};end
 endfunction
 integer i;
 m09_fp32_add subtract(.clk(clk),.rst_n(rst_n),.ce(ce),.valid(v[0]),
  .a(32'h3f800000),.b({1'b1,a[0][30:0]}),.out_valid(unused0),.y(difference));
 generate if(12<23)begin:narrow_transmittance
 m09_precision_mul #(.M(12),.SHARED(0),.TOKEN_CE(1)) weight(.clk(clk),.rst_n(rst_n),.ce(ce),.token_valid(v[3]),.kernel_mode(1'b1),.a(t_expand(old[3][CTW-1:96])),.b(a[3]),.y(w));
 m09_precision_mul #(.M(12),.SHARED(0),.TOKEN_CE(1)) transmittance(.clk(clk),.rst_n(rst_n),.ce(ce),.token_valid(v[3]),.kernel_mode(1'b1),.a(t_expand(old[3][CTW-1:96])),.b(difference),.y(nt));
 end else begin:full_transmittance
 m09_mul weight(.clk(clk),.rst_n(rst_n),.ce(ce),.a(t_expand(old[3][CTW-1:96])),.b(a[3]),.y(w));
 m09_mul transmittance(.clk(clk),.rst_n(rst_n),.ce(ce),.a(t_expand(old[3][CTW-1:96])),.b(difference),.y(nt));
 end endgenerate
 generate if(1&&12==12)begin:exact_rgb
 m09_rgb_mul #(.TOKEN_CE(1)) red(.clk(clk),.rst_n(rst_n),.ce(ce),.in_valid(v[7]),.a(t_expand(weight7)),.b(colors[7][31:0]),.y(pr));
 m09_rgb_mul #(.TOKEN_CE(1)) green(.clk(clk),.rst_n(rst_n),.ce(ce),.in_valid(v[7]),.a(t_expand(weight7)),.b(colors[7][63:32]),.y(pg));
 m09_rgb_mul #(.TOKEN_CE(1)) blue(.clk(clk),.rst_n(rst_n),.ce(ce),.in_valid(v[7]),.a(t_expand(weight7)),.b(colors[7][95:64]),.y(pb));
 end else begin:original_rgb
 m09_mul red(.clk(clk),.rst_n(rst_n),.ce(ce),.a(t_expand(weight7)),.b(colors[7][31:0]),.y(pr));
 m09_mul green(.clk(clk),.rst_n(rst_n),.ce(ce),.a(t_expand(weight7)),.b(colors[7][63:32]),.y(pg));
 m09_mul blue(.clk(clk),.rst_n(rst_n),.ce(ce),.a(t_expand(weight7)),.b(colors[7][95:64]),.y(pb));
 end endgenerate
 m09_fp32_add ar(.clk(clk),.rst_n(rst_n),.ce(ce),.valid(v[10]),.a(old[10][31:0]),.b(pr),.out_valid(unused1),.y(cr));
 m09_fp32_add ag(.clk(clk),.rst_n(rst_n),.ce(ce),.valid(v[10]),.a(old[10][63:32]),.b(pg),.out_valid(unused2),.y(cg));
 m09_fp32_add ab(.clk(clk),.rst_n(rst_n),.ce(ce),.valid(v[10]),.a(old[10][95:64]),.b(pb),.out_valid(unused3),.y(cb));
 reg [CTW-1:0] result;reg [63:0] image;
 reg [31:0] rc,gc,bc;reg [31:0] complement[0:14];
 always @*begin
  rc=m09_min(m09_max(cr,32'b0),32'h3f800000);
  gc=m09_min(m09_max(cg,32'b0),32'h3f800000);
  bc=m09_min(m09_max(cb,32'b0),32'h3f800000);
 end
 assign in_ready=space;assign out_valid=v[14];assign out_tag=tags[14];
 assign out_ct=result;assign rgba=image;assign out_stop=st[14];assign out_skip=sk[14];assign out_error=err[14];
 assign out_finish=fin[14];assign empty=v==0;
 always @(posedge clk)begin
  if(!rst_n)begin v<=0;fin<=0;sk<=0;st<=0;err<=0;end
  else if(ce)begin
   v<={v[13:0],in_valid};fin<={fin[13:0],finish&&(!1||in_valid)};
   sk<={sk[13:0],(!1||in_valid)&&!finish&&(negative_q||low_alpha)};
   st<={st[13:0],1'b0};
   err<={err[13:0],(ALPHA_FORMAT==1 ? alpha>16'hffdf:(alpha[15]||alpha>16'h3f7f))&&!finish&&(!1||in_valid)};
   if(!1||in_valid)begin tags[0]<=in_tag;old[0]<=ct;
   colors[0]<={m09_half(rgb[47:32]),m09_half(rgb[31:16]),m09_half(rgb[15:0])};
   a[0]<=finish?t_expand(ct[CTW-1:96]):(ALPHA_FORMAT==1 ? m09_alpha_e11_decode(alpha):{alpha,16'b0});end
   for(i=1;i<15;i=i+1)if(!1||v[i-1])begin tags[i]<=tags[i-1];old[i]<=old[i-1];colors[i]<=colors[i-1];
    trial[i]<=trial[i-1];complement[i]<=complement[i-1];end
   for(i=1;i<7;i=i+1)if(!1||v[i-1])a[i]<=a[i-1];
   if(!1||v[3])complement[4]<=difference;
   if(!1||v[6])begin trial[7]<=t_compact(nt);weight7<=fin[6]?old[6][CTW-1:96]:t_compact(w);end
   st[7]<=(!1||v[6])&&!fin[6]&&!sk[6]&&!m09_lt(32'h3a83126f,nt);
   err[7]<=(!1||v[6])&&(err[6]||nt[30:23]==255||w[30:23]==255);
   if(!1||v[13])begin result<=sk[13]||(st[13]&&!0)?old[13]:{(fin[13]?old[13][CTW-1:96]:trial[13]),cb,cg,cr};
   image<={m09_to_half(complement[13]),m09_to_half(bc),m09_to_half(gc),m09_to_half(rc)};end
   err[14]<=(!1||v[13])&&(err[13]||cr[30:23]==255||cg[30:23]==255||cb[30:23]==255);
  end
 end
endmodule

// Fixed V7 T3_Q500 production module; see external release documentation.
module m05_lane(input wire clk,rst_n,enable,flush,
 input wire in_valid,output wire in_ready,input wire [223:0] request,
 input wire [127:0] param_data,input wire [15:0] origin_x,origin_y,width,height,
 input wire [7:0] input_status,
 output wire out_valid,input wire out_ready,output wire [217:0] response,
 output wire [31:0] debug_q,debug_exp,debug_alpha,
 output wire ce,output wire empty,
 output wire [287:0] mul_a,mul_b,input wire [287:0] mul_y,
 output wire [191:0] add_a,add_b,input wire [191:0] add_y);
// IEEE binary32 helpers. Integer datapaths only; round to nearest, ties even.













function automatic [27:0] m05_jam;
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
  m05_jam=v;
 end
endfunction
// Internal activation format: sign/E4/M11, bias 8, always 16 data bits.
// Blocks outside the beneficial finite interval use standard FP16 instead.
function automatic [31:0] m05_act;
 input [15:0] h;integer e,k;reg [23:0] m;
 begin
  e=h[14:11];m={13'b0,h[10:0]};
  if(e==0)begin
   e=120;
   for(k=0;k<11;k=k+1)if(m!=0&&!m[11])begin m=m<<1;e=e-1;end
   m05_act=m==0?{h[15],31'b0}:({h[15],8'b0,m[10:0],12'b0}|(e<<23));
  end else if(e==15)m05_act={h[15],8'hff,h[10:0],12'b0};
  else m05_act={h[15],8'b0,h[10:0],12'b0}|((e+119)<<23);
 end
endfunction
function automatic [15:0] m05_to_act;
 input [31:0] a;reg [31:0] m,v;reg guard,sticky;integer e,n,k;
 begin
  e=a[30:23]-119;m={8'b0,(a[30:23]!=0),a[22:0]};
  n=e>0?12:13-e;v=0;guard=0;sticky=0;
  if(n<32)v=m>>n;
  for(k=0;k<32;k=k+1)begin if(k==n-1)guard=m[k];if(k<n-1)sticky=sticky|m[k];end
  v=v+(guard&&(sticky||v[0]));
  if(e<=0)begin e=0;if(v[11])e=1;end
  else if(v[12])begin v=v>>1;e=e+1;end
  if(a[30:23]==255)m05_to_act={a[31],4'hf,(a[22:0]!=0?11'h400:11'b0)};
  else if(e>=15)m05_to_act={a[31],4'hf,11'b0};
  else m05_to_act={a[31],4'b0,v[10:0]}|(e<<11);
 end
endfunction
function automatic [31:0] m05_pack;
 input s; input integer exponent; input [27:0] sig;
 reg [27:0] v; reg [24:0] rounded; integer e,k,top,n;
 begin
  v=sig; e=exponent;
  if(v[27]) begin v=m05_jam(v,1); e=e+1; end
  // Priority leading-one encoder + one barrel shift, rather than 27 serial shifts.
  top=0;for(k=0;k<27;k=k+1)if(v[k])top=k;
  n=26-top;
  if(n>e-1)n=e-1;
  if(v!=0&&e>1)begin v=v<<n;e=e-n;end
  if(e<1) begin v=m05_jam(v,1-e); e=1; end
  rounded={1'b0,v[26:3]}+(v[2]&&(v[1]||v[0]||v[3]));
  if(rounded[24]) begin rounded=rounded>>1; e=e+1; end
  if(e>=255) m05_pack={s,8'hff,23'b0};
  else if(rounded==0) m05_pack={s,31'b0};
  else if(!rounded[23]) m05_pack={s,8'b0,rounded[22:0]};
  else m05_pack={s,8'b0,rounded[22:0]} | (e<<23);
 end
endfunction
// Signed 16-bit block mantissa, value = signed(h) * 2^(shared_exp-141).
// Shared exponents occupy existing unused metadata bytes, not data words.
function automatic [16:0] m05_bfp_encode;
 input [31:0] a;input [7:0] shared_exp;
 integer n,k;reg [31:0] m,v;reg guard,sticky;
 begin
  n=shared_exp-a[30:23]+9;m={8'b0,(a[30:23]!=0),a[22:0]};v=0;guard=0;sticky=0;
  if(n>=0&&n<32)v=m>>n;
  for(k=0;k<32;k=k+1)begin if(k==n-1)guard=m[k];if(k<n-1)sticky=sticky|m[k];end
  v=v+(guard&&(sticky||v[0]));
  m05_bfp_encode={v>32767,(a[31]?(~v[15:0]+16'd1):v[15:0])};
 end
endfunction
function automatic [31:0] m05_bfp_decode;
 input [15:0] h;input [7:0] shared_exp;
 integer k,top,e;reg [15:0] mag;reg [31:0] frac;
 begin
  mag=h[15]?(~h+16'd1):h;top=0;frac=0;
  for(k=0;k<16;k=k+1)if(mag[k])top=k;
  frac={16'b0,mag}<<(23-top);e=shared_exp-14+top;
  m05_bfp_decode=mag==0?{h[15],31'b0}:({h[15],8'b0,frac[22:0]}|(e<<23));
 end
endfunction
function automatic [31:0] m05_half;
 input [15:0] h; integer e,k; reg [23:0] m;
 begin
  e=h[14:10];m={14'b0,h[9:0]};
  if(e==0) begin
   e=113;
   for(k=0;k<10;k=k+1) if(m!=0&&!m[10]) begin m=m<<1;e=e-1;end
   m05_half=m==0?{h[15],31'b0}:({h[15],8'b0,m[9:0],13'b0}|(e<<23));
  end else if(e==31) m05_half={h[15],8'hff,h[9:0],13'b0};
  else m05_half={h[15],8'b0,h[9:0],13'b0}|((e+112)<<23);
 end
endfunction
function automatic [31:0] m05_fixed_float;
 input [63:0] v; input integer frac;
 reg s;reg [63:0] mag;reg [27:0] sig;reg sticky;integer top,k,n;
 begin
  s=v[63];mag=s?(~v+64'd1):v;top=0;sticky=0;n=0;
  for(k=0;k<64;k=k+1) if(mag[k]) top=k;
  if(top<=26) sig=mag<<(26-top);
  else begin
   n=top-26;sig=mag>>n;
   for(k=0;k<64;k=k+1) if(k<n) sticky=sticky|mag[k];
   sig[0]=sig[0]|sticky;
  end
  m05_fixed_float=mag==0?32'b0:m05_pack(s,top-frac+127,sig);
 end
endfunction
// {overflow, signed Q code[10:0]}; F=5 (coeff) or 8 (score). No silent wrapping.
function automatic [11:0] m05_q11;
 input [31:0] a;input integer frac;
 reg [63:0] mag,base;reg guard,sticky;integer n,k,e;
 begin
  e=a[30:23];mag={40'b0,(e!=0),a[22:0]};guard=0;sticky=0;base=0;
  n=150-e-frac;if(e==0)n=149-frac;
  if(n>0) begin
   base=n<64?mag>>n:0;
   for(k=0;k<64;k=k+1)begin
    if(k==n-1)guard=mag[k];if(k<n-1)sticky=sticky|mag[k];
   end
   mag=base+(guard&&(sticky||base[0]));
  end else if(n>=-31) mag=mag<<(-n); else mag=64'hffffffffffffffff;
  if(e==255 || (!a[31]&&mag>1023) || (a[31]&&mag>1024))
   m05_q11={1'b1,(a[31]?11'h400:11'h3ff)};
  else m05_q11={1'b0,(a[31]?(~mag[10:0]+11'd1):mag[10:0])};
 end
endfunction

// COEFF-11 finite-only minifloat or signed fixed point. No interface growth.
// The original Q6.5 acceptance-domain check remains active for minifloat.
function automatic [11:0] m05_coeff_encode;
 input [31:0] a;
 integer eb,mb,bias,e,n,k;reg [31:0] m,v;reg guard,sticky;
 reg [11:0] domain;reg [10:0] code;
 begin
  eb=4;mb=10-eb;bias=10;
  e=a[30:23]-127+bias;m={8'b0,(a[30:23]!=0),a[22:0]};
  n=e>0?23-mb:24-mb-e;v=0;guard=0;sticky=0;code=0;
  if(n>=0&&n<32)v=m>>n;
  for(k=0;k<32;k=k+1)begin
   if(k==n-1)guard=m[k];if(k<n-1)sticky=sticky|m[k];
  end
  v=v+(guard&&(sticky||v[0]));
  if(e<=0)begin e=0;if(v[mb])e=1;end
  else if(v[mb+1])begin v=v>>1;e=e+1;end
  code=(a[31]?11'h400:11'b0)|(e<<mb)|(v&((1<<mb)-1));
  domain=m05_q11(a,5);
  if(1==0)m05_coeff_encode=m05_q11(a,5);
  else m05_coeff_encode={domain[11]||a[30:23]==255||e>=(1<<eb),code};
 end
endfunction

function automatic [31:0] m05_coeff_decode;
 input [10:0] code;
 integer mb,e,k,top;reg [31:0] mag,frac;
 begin
  mb=10-4;e=(code>>mb)&((1<<4)-1);
  mag=code&((1<<mb)-1);frac=0;top=0;
  if(1==0)
   m05_coeff_decode=m05_fixed_float({{53{code[10]}},code},5);
  else if(e!=0)begin
   frac=mag<<(23-mb);m05_coeff_decode={code[10],31'b0}|((e-10+127)<<23)|frac;
  end else if(mag==0)m05_coeff_decode={code[10],31'b0};
  else begin
   for(k=0;k<10;k=k+1)if(mag[k])top=k;
   frac=mag<<(23-top);
   m05_coeff_decode={code[10],8'b0,frac[22:0]}|((1-10-mb+top+127)<<23);
  end
 end
endfunction

function automatic [15:0] m05_to_half;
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
  if(a[30:23]==255)m05_to_half={a[31],5'h1f,(a[22:0]!=0?10'h200:10'b0)};
  else if(e>=31)m05_to_half={a[31],5'h1f,10'b0};
  else m05_to_half={a[31],5'b0,v[9:0]}|(e<<10);
 end
endfunction
function automatic m05_lt;
 input [31:0] a,b;
 begin
  if(a[30:0]==0&&b[30:0]==0)m05_lt=0;
  else if(a[31]!=b[31])m05_lt=a[31];
  else m05_lt=a[31]?(a[30:0]>b[30:0]):(a[30:0]<b[30:0]);
 end
endfunction
function automatic [31:0] m05_max;
 input [31:0] a,b;begin m05_max=m05_lt(a,b)?b:a;end
endfunction
function automatic [31:0] m05_min;
 input [31:0] a,b;begin m05_min=m05_lt(a,b)?a:b;end
endfunction
function automatic [31:0] m05_floor;
 input [31:0] a;integer e;reg [31:0] v;reg remnant;
 begin
  e=a[30:23]-127;v={8'b0,1'b1,a[22:0]};remnant=0;
  if(e<0)begin v=0;remnant=a[30:0]!=0;end
  else if(e<23)begin remnant=(v&((32'd1<<(23-e))-1))!=0;v=v>>(23-e);end
  else if(e<31)v=v<<(e-23);else v=32'h7fffffff;
  m05_floor=a[31]?(~v+1-remnant):v;
 end
endfunction
function automatic [31:0] m05_ceil;
 input [31:0] a;begin m05_ceil=-m05_floor({~a[31],a[30:0]});end
endfunction
// Nonnegative FP32 to ceil(U32), with an explicit overflow bit.
function automatic [32:0] m05_uceil;
 input [31:0] a;integer e;reg [31:0] m,v;reg fractional;
 begin
  e=a[30:23]-127;m={8'b0,1'b1,a[22:0]};v=0;fractional=0;
  if(e<0)v=a[30:0]!=0;
  else if(e<23)begin fractional=(m&((32'd1<<(23-e))-1))!=0;v=(m>>(23-e))+fractional;end
  else if(e<32)v=m<<(e-23);
  m05_uceil={(a[30:23]==255||e>=32||(a[31]&&a[30:0]!=0)),v};
 end
endfunction
// Field encoders return {overflow, code[11:0]}; 11-bit fields use low 11.
function automatic [12:0] m05_quant;
 input [31:0] a;input integer width,frac;
 reg [63:0] mag,v;reg guard,sticky;integer n,k;
 begin
  mag={40'b0,(a[30:23]!=0),a[22:0]};v=0;guard=0;sticky=0;
  n=(a[30:23]==0?149:150-a[30:23])-frac;
  if(n>0)begin
   if(n<64)v=mag>>n;
   for(k=0;k<64;k=k+1)begin if(k==n-1)guard=mag[k];if(k<n-1)sticky=sticky|mag[k];end
   v=v+(guard&&(sticky||v[0]));
  end else if(n>=-31)v=mag<<(-n);else v=64'hffffffffffffffff;
  m05_quant={(a[30:23]==255||v>((64'd1<<(width-1))-(a[31]?0:1))),
    (a[31]?(~v[11:0]+12'd1):v[11:0])};
 end
endfunction
function automatic [31:0] m05_scale;
 input [31:0] a;input [7:0] n;
 reg [27:0] sig;integer e;
 begin
  sig={1'b0,(a[30:23]!=0),a[22:0],3'b0};e=(a[30:23]==0?1:a[30:23])-n;
  m05_scale=m05_pack(a[31],e,sig);
 end
endfunction
// R2 finite-only minifloat boundary conversion; same 12/11-bit field widths.
function automatic [12:0] m05_mini_encode;
 input [31:0] a;input integer width,eb,bias;
 reg [63:0] sig,v;reg guard,sticky;integer mb,e,n,k;
 begin
  mb=width-eb-1;e=a[30:23]-127+bias;sig={40'b0,(a[30:23]!=0),a[22:0]};
  n=e>0 ? 23-mb:24-mb-e;v=0;guard=0;sticky=0;
  if(n>=0&&n<64)v=sig>>n;
  for(k=0;k<64;k=k+1)begin if(k==n-1)guard=sig[k];if(k<n-1)sticky=sticky|sig[k];end
  v=v+(guard&&(sticky||v[0]));
  if(e<=0)begin e=0;if(v[mb])e=1;end
  else if(v[mb+1])begin v=v>>1;e=e+1;end
  m05_mini_encode={(a[30:23]==255||e>=(1<<eb)),12'b0};
  m05_mini_encode[11:0]=(a[31]<<(width-1))|(e<<mb)|(v&((64'd1<<mb)-1));
 end
endfunction
function automatic [31:0] m05_mini_decode;
 input [11:0] code;input integer width,eb,bias;
 integer mb,e,k,top;reg [31:0] mag,frac;
 begin
  mb=width-eb-1;e=(code>>mb)&((1<<eb)-1);mag=code&((1<<mb)-1);frac=0;top=0;
  if(e!=0)begin frac=mag<<(23-mb);m05_mini_decode=(code[width-1] ? 32'h80000000:32'b0)|((e-bias+127)<<23)|frac;end
  else if(mag==0)m05_mini_decode=code[width-1] ? 32'h80000000:32'b0;
  else begin
   for(k=0;k<11;k=k+1)if(mag[k])top=k;
   frac=mag<<(23-top);
   m05_mini_decode=(code[width-1] ? 32'h80000000:32'b0)|((1-bias-mb+top+127)<<23)|{9'b0,frac[22:0]};
  end
 end
endfunction
// KERNEL_PARAM R2 centers: binary32 sign/exponent/top 14 fraction bits.
function automatic [31:0] m05_center_decode;
 input [22:0] code;begin m05_center_decode={code,9'b0};end
endfunction
// Producer helper for the revised M06/M10 kernel record (no port-width change).
function automatic [22:0] m05_center_encode;
 input [31:0] a;
 begin m05_center_encode=a[31:9]+(a[8]&&((|a[7:0])||a[9]));end
endfunction
function automatic [127:0] m05_kernel_encode;
 input [31:0] mu_u,mu_v;input [15:0] a,b,c,opacity,gid;input valid;
 begin m05_kernel_encode={1'b0,valid,gid,opacity,c,b,a,m05_center_encode(mu_v),m05_center_encode(mu_u)};end
endfunction
// I0509 alpha R2 is BF16 RNE with FP32-subnormal FTZ, clamped to the largest BF16 below the 0.999 cap.
function automatic [15:0] m05_alpha_encode;
 input [31:0] a;reg [16:0] rounded;
 begin rounded={1'b0,a[31:16]}+(a[15]&&((|a[14:0])||a[16]));
  m05_alpha_encode=a[30:23]==0 ? 16'b0:(rounded>17'h03f7f ? 16'h3f7f:rounded[15:0]);
 end
endfunction
function automatic [31:0] m05_alpha_decode;
 input [15:0] code;begin m05_alpha_decode={code,16'b0};end
endfunction
// Shared consumer decoder for M06: exact I0506 160-bit layout, component 0..13.
function automatic [31:0] m05_raw_decode;
 input [159:0] record;input integer component;
 integer off,w,frac;reg [11:0] q;reg [63:0] signedq;
 begin
  if(component<3)begin q=record[component*12+:12];m05_raw_decode=m05_mini_decode(q,12,5,30);end
  else if(component==10)begin q={1'b0,record[116+:11]};m05_raw_decode=m05_mini_decode(q,11,5,24);end
  else begin
   w=component<6 ? 12:11;frac=component<6 ? 6:component<10 ? 7:8;
   off=component<6 ? component*12:component<10 ? 72+(component-6)*11:127+(component-11)*11;
   q=(record>>off)&((12'd1<<w)-1);
   signedq=q[w-1] ? ({64{1'b1}}<<w)|q:{52'b0,q};
   m05_raw_decode=m05_fixed_float(signedq,frac);
  end
 end
endfunction
// Alpha R3: unsigned finite E11M5 bias2047; code0=0, cap=0xffdf (0.984375).
// Encode unscaled FP32 product * 2^(-shift); never materialize tiny alpha in FP32.
function automatic [15:0] m05_alpha_e11_encode;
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
  if(product[30:0]==0||shift>4096)m05_alpha_e11_encode=0;
  else if(code>32'hffdf)m05_alpha_e11_encode=16'hffdf;
  else m05_alpha_e11_encode=code[15:0];
 end
endfunction
// Rendering decoder rounds tiny values to binary32; the wire code retains full range.
function automatic [31:0] m05_alpha_e11_decode;
 input [15:0] code;integer e;reg [27:0] sig;
 begin
  e=code[15:5]-1920;sig={2'b01,code[4:0],21'b0};
  if(code[15:5]==0)m05_alpha_e11_decode=0;
  else m05_alpha_e11_decode=m05_pack(1'b0,e,sig);
 end
endfunction

























// Compact signed E5Mm ABC, RNE. Exponent range, signed zero and subnormals
// are retained. A nonzero NaN payload remains a NaN after narrowing.
function automatic [(6+6)-1:0] m05_abc_pack;
 input[15:0] h;reg[6:0] rounded;reg[5:0] exponent;
 reg guard,sticky;integer j;
 begin
  exponent={1'b0,h[14:10]};rounded={1'b0,h[9-:(6)]};guard=0;sticky=0;
  for(j=0;j<10;j=j+1)begin
   if(j==10-6-1)guard=h[j];
   if(j<10-6-1)sticky=sticky|h[j];
  end
  if(exponent==31)begin
   if(h[9:0]!=0)rounded={1'b0,1'b1,{(6-1){1'b0}}};
  end else begin
   rounded=rounded+(guard&&(sticky||rounded[0]));
   if(rounded[6])exponent=exponent+1'b1;
  end
  m05_abc_pack={h[15],exponent[4:0],rounded[6-1:0]};
 end
endfunction
function automatic[15:0] m05_abc_unpack;
 input[(6+6)-1:0] h;
 begin m05_abc_unpack={h[(6+6)-1:0],{(10-6){1'b0}}};end
endfunction
function automatic[31:0] m05_abc_decode;
 input[(6+6)-1:0] h;
 begin m05_abc_decode=m05_half(m05_abc_unpack(h));end
endfunction
function automatic[(128-3*(10-6))-1:0] m05_param_pack;
 input[127:0] p;
 begin m05_param_pack={p[127:94],m05_abc_pack(p[78+:16]),m05_abc_pack(p[62+:16]),m05_abc_pack(p[46+:16]),p[45:0]};end
endfunction
function automatic[127:0] m05_param_unpack;
 input[(128-3*(10-6))-1:0] p;
 begin m05_param_unpack={p[(128-3*(10-6))-1-:34],m05_abc_unpack(p[46+2*(6+6)+:(6+6)]),m05_abc_unpack(p[46+(6+6)+:(6+6)]),m05_abc_unpack(p[46+:(6+6)]),p[45:0]};end
endfunction

// Exact compaction of the already-rounded native Alpha product. E11 encoding
// still receives the unscaled product and the original integer shift.
function automatic[(9+12)-1:0] m05_alpha_compact;
 input[31:0]x;
 begin m05_alpha_compact={x[31:23],x[22-:12]};end
endfunction
function automatic[31:0]m05_alpha_expand;
 input[(9+12)-1:0]x;
 begin m05_alpha_expand={x,{(23-12){1'b0}}};end
endfunction
 reg [37:0] valid;
 assign ce=!valid[37]||out_ready;
 assign in_ready=enable&&ce&&!flush;
 assign out_valid=valid[37];assign empty=valid==0;
 integer vi;
 always @(posedge clk)begin
  if(!rst_n||flush)valid<=0;
  else if(ce)valid<={valid[36:0],in_valid&&in_ready};
 end

 wire [192-1:0] tag=request[191:0];
 reg [17-1:0] x;always @(posedge clk)if(ce)x<={1'b0,origin_x}+{13'b0,request[115:112]};
 reg [17-1:0] y;always @(posedge clk)if(ce)y<={1'b0,origin_y}+{13'b0,request[119:116]};
 wire [1-1:0] coordbad=request[127:120]!=0||request[223:192]!=0||request[127:112]>255||request[111:96]>16383;
 wire [32-1:0] wh={width,height};
 reg [32-1:0] wh_d1;always @(posedge clk)if(ce)wh_d1<=wh;
 reg [32-1:0] u;always @(posedge clk)if(ce)u<=m05_fixed_float({46'b0,x,1'b1},1);
 reg [32-1:0] v;always @(posedge clk)if(ce)v<=m05_fixed_float({46'b0,y,1'b1},1);
 wire [8-1:0] pre_status=input_status;
 reg [1-1:0] coordbad_d1;always @(posedge clk)if(ce)coordbad_d1<=coordbad;
 reg [8-1:0] pre_status_d1;always @(posedge clk)if(ce)pre_status_d1<=pre_status;
 reg [8-1:0] status1;always @(posedge clk)if(ce)status1<=pre_status_d1!=0 ? pre_status_d1:(coordbad_d1 ? 8'd2:((x>=wh_d1[31:16]||y>=wh_d1[15:0]) ? 8'd1:8'd0));
 wire [32-1:0] mu=m05_center_decode(param_data[22:0]);
 wire [32-1:0] mv=m05_center_decode(param_data[45:23]);
 wire [(6+6)-1:0] A=m05_abc_pack(param_data[46+:16]);
 wire [(6+6)-1:0] B=m05_abc_pack(param_data[62+:16]);
 wire [(6+6)-1:0] C=m05_abc_pack(param_data[78+:16]);
 wire [16-1:0] opacity=param_data[94+:16];
 wire [32-1:0] negmu={~mu[31],mu[30:0]};
 wire [32-1:0] negmv={~mv[31],mv[30:0]};
 reg [32-1:0] negmu_d1;always @(posedge clk)if(ce)negmu_d1<=negmu;
 reg [32-1:0] negmu_d2;always @(posedge clk)if(ce)negmu_d2<=negmu_d1;
 assign add_a[0+:32]=u;assign add_b[0+:32]=negmu_d2;
 wire [32-1:0] du=add_y[0+:32];
 reg [32-1:0] negmv_d1;always @(posedge clk)if(ce)negmv_d1<=negmv;
 reg [32-1:0] negmv_d2;always @(posedge clk)if(ce)negmv_d2<=negmv_d1;
 assign add_a[32+:32]=v;assign add_b[32+:32]=negmv_d2;
 wire [32-1:0] dv=add_y[32+:32];
 reg [(6+6)-1:0] A_d1;always @(posedge clk)if(ce)A_d1<=A;
 reg [(6+6)-1:0] A_d2;always @(posedge clk)if(ce)A_d2<=A_d1;
 reg [(6+6)-1:0] A_d3;always @(posedge clk)if(ce)A_d3<=A_d2;
 reg [(6+6)-1:0] A_d4;always @(posedge clk)if(ce)A_d4<=A_d3;
 reg [(6+6)-1:0] A_d5;always @(posedge clk)if(ce)A_d5<=A_d4;
 assign mul_a[0+:32]=m05_abc_decode(A_d5);assign mul_b[0+:32]=du;
 wire [32-1:0] Adu=mul_y[0+:32];
 reg [(6+6)-1:0] B_d1;always @(posedge clk)if(ce)B_d1<=B;
 reg [(6+6)-1:0] B_d2;always @(posedge clk)if(ce)B_d2<=B_d1;
 reg [(6+6)-1:0] B_d3;always @(posedge clk)if(ce)B_d3<=B_d2;
 reg [(6+6)-1:0] B_d4;always @(posedge clk)if(ce)B_d4<=B_d3;
 reg [(6+6)-1:0] B_d5;always @(posedge clk)if(ce)B_d5<=B_d4;
 assign mul_a[32+:32]=m05_abc_decode(B_d5);assign mul_b[32+:32]=du;
 wire [32-1:0] Bdu=mul_y[32+:32];
 reg [(6+6)-1:0] C_d1;always @(posedge clk)if(ce)C_d1<=C;
 reg [(6+6)-1:0] C_d2;always @(posedge clk)if(ce)C_d2<=C_d1;
 reg [(6+6)-1:0] C_d3;always @(posedge clk)if(ce)C_d3<=C_d2;
 reg [(6+6)-1:0] C_d4;always @(posedge clk)if(ce)C_d4<=C_d3;
 reg [(6+6)-1:0] C_d5;always @(posedge clk)if(ce)C_d5<=C_d4;
 assign mul_a[64+:32]=m05_abc_decode(C_d5);assign mul_b[64+:32]=dv;
 wire [32-1:0] Cdv=mul_y[64+:32];
 reg [32-1:0] du_d6;always @(posedge clk)if(ce)du_d6<=du;
 reg [32-1:0] du_d7;always @(posedge clk)if(ce)du_d7<=du_d6;
 reg [32-1:0] du_d8;always @(posedge clk)if(ce)du_d8<=du_d7;
 assign mul_a[96+:32]=Adu;assign mul_b[96+:32]=du_d8;
 wire [32-1:0] p0=mul_y[96+:32];
 reg [32-1:0] dv_d6;always @(posedge clk)if(ce)dv_d6<=dv;
 reg [32-1:0] dv_d7;always @(posedge clk)if(ce)dv_d7<=dv_d6;
 reg [32-1:0] dv_d8;always @(posedge clk)if(ce)dv_d8<=dv_d7;
 assign mul_a[128+:32]=Bdu;assign mul_b[128+:32]=dv_d8;
 wire [32-1:0] p1=mul_y[128+:32];
 assign mul_a[160+:32]=Cdv;assign mul_b[160+:32]=dv_d8;
 wire [32-1:0] p2=mul_y[160+:32];
 assign add_a[64+:32]=p0;assign add_b[64+:32]=p1;
 wire [32-1:0] s01=add_y[64+:32];
 reg [32-1:0] p2_d12;always @(posedge clk)if(ce)p2_d12<=p2;
 reg [32-1:0] p2_d13;always @(posedge clk)if(ce)p2_d13<=p2_d12;
 reg [32-1:0] p2_d14;always @(posedge clk)if(ce)p2_d14<=p2_d13;
 assign add_a[96+:32]=s01;assign add_b[96+:32]=p2_d14;
 wire [32-1:0] q=add_y[96+:32];
 wire [1-1:0] neg=q[31]&&q[30:0]!=0;
 wire [1-1:0] cut=!q[31]&&q>=32'h45000000;
 wire [32-1:0] q_for_exp=q[31]||q>=32'h45000000 ? 32'b0:q;
 wire [32-1:0] log2e=32'h3fb8aa3b;
 reg [32-1:0] log2e_d1;always @(posedge clk)if(ce)log2e_d1<=log2e;
 reg [32-1:0] log2e_d2;always @(posedge clk)if(ce)log2e_d2<=log2e_d1;
 reg [32-1:0] log2e_d3;always @(posedge clk)if(ce)log2e_d3<=log2e_d2;
 reg [32-1:0] log2e_d4;always @(posedge clk)if(ce)log2e_d4<=log2e_d3;
 reg [32-1:0] log2e_d5;always @(posedge clk)if(ce)log2e_d5<=log2e_d4;
 reg [32-1:0] log2e_d6;always @(posedge clk)if(ce)log2e_d6<=log2e_d5;
 reg [32-1:0] log2e_d7;always @(posedge clk)if(ce)log2e_d7<=log2e_d6;
 reg [32-1:0] log2e_d8;always @(posedge clk)if(ce)log2e_d8<=log2e_d7;
 reg [32-1:0] log2e_d9;always @(posedge clk)if(ce)log2e_d9<=log2e_d8;
 reg [32-1:0] log2e_d10;always @(posedge clk)if(ce)log2e_d10<=log2e_d9;
 reg [32-1:0] log2e_d11;always @(posedge clk)if(ce)log2e_d11<=log2e_d10;
 reg [32-1:0] log2e_d12;always @(posedge clk)if(ce)log2e_d12<=log2e_d11;
 reg [32-1:0] log2e_d13;always @(posedge clk)if(ce)log2e_d13<=log2e_d12;
 reg [32-1:0] log2e_d14;always @(posedge clk)if(ce)log2e_d14<=log2e_d13;
 reg [32-1:0] log2e_d15;always @(posedge clk)if(ce)log2e_d15<=log2e_d14;
 reg [32-1:0] log2e_d16;always @(posedge clk)if(ce)log2e_d16<=log2e_d15;
 reg [32-1:0] log2e_d17;always @(posedge clk)if(ce)log2e_d17<=log2e_d16;
 assign mul_a[192+:32]=q_for_exp;assign mul_b[192+:32]=log2e_d17;
 wire [32-1:0] z=mul_y[192+:32];
 reg [32-1:0] ni;always @(posedge clk)if(ce)ni<=m05_floor(z);
 reg [32-1:0] z_d21;always @(posedge clk)if(ce)z_d21<=z;
 reg [32-1:0] nf;always @(posedge clk)if(ce)nf<=m05_fixed_float({32'b0,m05_floor(z)},0)^32'h80000000;
 assign add_a[128+:32]=z_d21;assign add_b[128+:32]=nf;
 wire [32-1:0] f=add_y[128+:32];
 wire [32-1:0] f256=f[30:0]==0 ? 32'b0:(f+32'h04000000);
 reg [8-1:0] index;always @(posedge clk)if(ce)index<=m05_floor(f256);
 function automatic [31:0] fraction256;
 input [31:0] a;integer e,shift;reg [63:0] m,mask;
 begin mask=0;e=a[30:23]-127;shift=23-e;m={40'b0,(a[30:23]!=0),a[22:0]};
 if(e<0)fraction256=a;
 else if(e>=23)fraction256=0;
 else begin mask=(64'd1<<shift)-1;fraction256=m05_fixed_float(m&mask,shift);end
 end endfunction
 function automatic [31:0] lut_const;
 input [7:0] address;begin case(address)

 8'd0:lut_const=32'h998a3c00;
 8'd1:lut_const=32'h99863bfa;
 8'd2:lut_const=32'h99823bf5;
 8'd3:lut_const=32'h997e3bef;
 8'd4:lut_const=32'h997a3bea;
 8'd5:lut_const=32'h99773be4;
 8'd6:lut_const=32'h99733bdf;
 8'd7:lut_const=32'h996f3bda;
 8'd8:lut_const=32'h996b3bd4;
 8'd9:lut_const=32'h99683bcf;
 8'd10:lut_const=32'h99643bc9;
 8'd11:lut_const=32'h99603bc4;
 8'd12:lut_const=32'h995c3bbf;
 8'd13:lut_const=32'h99593bb9;
 8'd14:lut_const=32'h99553bb4;
 8'd15:lut_const=32'h99513bae;
 8'd16:lut_const=32'h994e3ba9;
 8'd17:lut_const=32'h994a3ba4;
 8'd18:lut_const=32'h99463b9f;
 8'd19:lut_const=32'h99433b99;
 8'd20:lut_const=32'h993f3b94;
 8'd21:lut_const=32'h993b3b8f;
 8'd22:lut_const=32'h99383b8a;
 8'd23:lut_const=32'h99343b84;
 8'd24:lut_const=32'h99303b7f;
 8'd25:lut_const=32'h992d3b7a;
 8'd26:lut_const=32'h99293b75;
 8'd27:lut_const=32'h99263b70;
 8'd28:lut_const=32'h99223b6a;
 8'd29:lut_const=32'h991f3b65;
 8'd30:lut_const=32'h991b3b60;
 8'd31:lut_const=32'h99183b5b;
 8'd32:lut_const=32'h99143b56;
 8'd33:lut_const=32'h99103b51;
 8'd34:lut_const=32'h990d3b4c;
 8'd35:lut_const=32'h99093b47;
 8'd36:lut_const=32'h99063b42;
 8'd37:lut_const=32'h99033b3d;
 8'd38:lut_const=32'h98ff3b38;
 8'd39:lut_const=32'h98fc3b33;
 8'd40:lut_const=32'h98f83b2e;
 8'd41:lut_const=32'h98f53b29;
 8'd42:lut_const=32'h98f13b24;
 8'd43:lut_const=32'h98ee3b1f;
 8'd44:lut_const=32'h98ea3b1a;
 8'd45:lut_const=32'h98e73b15;
 8'd46:lut_const=32'h98e43b10;
 8'd47:lut_const=32'h98e03b0b;
 8'd48:lut_const=32'h98dd3b06;
 8'd49:lut_const=32'h98da3b02;
 8'd50:lut_const=32'h98d63afd;
 8'd51:lut_const=32'h98d33af8;
 8'd52:lut_const=32'h98cf3af3;
 8'd53:lut_const=32'h98cc3aee;
 8'd54:lut_const=32'h98c93ae9;
 8'd55:lut_const=32'h98c53ae5;
 8'd56:lut_const=32'h98c23ae0;
 8'd57:lut_const=32'h98bf3adb;
 8'd58:lut_const=32'h98bc3ad6;
 8'd59:lut_const=32'h98b83ad2;
 8'd60:lut_const=32'h98b53acd;
 8'd61:lut_const=32'h98b23ac8;
 8'd62:lut_const=32'h98af3ac4;
 8'd63:lut_const=32'h98ab3abf;
 8'd64:lut_const=32'h98a83aba;
 8'd65:lut_const=32'h98a53ab5;
 8'd66:lut_const=32'h98a23ab1;
 8'd67:lut_const=32'h989e3aac;
 8'd68:lut_const=32'h989b3aa8;
 8'd69:lut_const=32'h98983aa3;
 8'd70:lut_const=32'h98953a9e;
 8'd71:lut_const=32'h98923a9a;
 8'd72:lut_const=32'h988f3a95;
 8'd73:lut_const=32'h988b3a91;
 8'd74:lut_const=32'h98883a8c;
 8'd75:lut_const=32'h98853a88;
 8'd76:lut_const=32'h98823a83;
 8'd77:lut_const=32'h987f3a7f;
 8'd78:lut_const=32'h987c3a7a;
 8'd79:lut_const=32'h98793a76;
 8'd80:lut_const=32'h98763a71;
 8'd81:lut_const=32'h98723a6d;
 8'd82:lut_const=32'h986f3a68;
 8'd83:lut_const=32'h986c3a64;
 8'd84:lut_const=32'h98693a5f;
 8'd85:lut_const=32'h98663a5b;
 8'd86:lut_const=32'h98633a57;
 8'd87:lut_const=32'h98603a52;
 8'd88:lut_const=32'h985d3a4e;
 8'd89:lut_const=32'h985a3a49;
 8'd90:lut_const=32'h98573a45;
 8'd91:lut_const=32'h98543a41;
 8'd92:lut_const=32'h98513a3c;
 8'd93:lut_const=32'h984e3a38;
 8'd94:lut_const=32'h984b3a34;
 8'd95:lut_const=32'h98483a30;
 8'd96:lut_const=32'h98453a2b;
 8'd97:lut_const=32'h98423a27;
 8'd98:lut_const=32'h983f3a23;
 8'd99:lut_const=32'h983c3a1e;
 8'd100:lut_const=32'h98393a1a;
 8'd101:lut_const=32'h98363a16;
 8'd102:lut_const=32'h98343a12;
 8'd103:lut_const=32'h98313a0e;
 8'd104:lut_const=32'h982e3a09;
 8'd105:lut_const=32'h982b3a05;
 8'd106:lut_const=32'h98283a01;
 8'd107:lut_const=32'h982539fd;
 8'd108:lut_const=32'h982239f9;
 8'd109:lut_const=32'h981f39f5;
 8'd110:lut_const=32'h981c39f0;
 8'd111:lut_const=32'h981a39ec;
 8'd112:lut_const=32'h981739e8;
 8'd113:lut_const=32'h981439e4;
 8'd114:lut_const=32'h981139e0;
 8'd115:lut_const=32'h980e39dc;
 8'd116:lut_const=32'h980c39d8;
 8'd117:lut_const=32'h980939d4;
 8'd118:lut_const=32'h980639d0;
 8'd119:lut_const=32'h980339cc;
 8'd120:lut_const=32'h980039c8;
 8'd121:lut_const=32'h97fb39c4;
 8'd122:lut_const=32'h97f639c0;
 8'd123:lut_const=32'h97f039bc;
 8'd124:lut_const=32'h97eb39b8;
 8'd125:lut_const=32'h97e539b4;
 8'd126:lut_const=32'h97e039b0;
 8'd127:lut_const=32'h97da39ac;
 8'd128:lut_const=32'h97d539a8;
 8'd129:lut_const=32'h97cf39a4;
 8'd130:lut_const=32'h97ca39a0;
 8'd131:lut_const=32'h97c5399c;
 8'd132:lut_const=32'h97bf3999;
 8'd133:lut_const=32'h97ba3995;
 8'd134:lut_const=32'h97b53991;
 8'd135:lut_const=32'h97af398d;
 8'd136:lut_const=32'h97aa3989;
 8'd137:lut_const=32'h97a53985;
 8'd138:lut_const=32'h979f3981;
 8'd139:lut_const=32'h979a397e;
 8'd140:lut_const=32'h9795397a;
 8'd141:lut_const=32'h97903976;
 8'd142:lut_const=32'h978a3972;
 8'd143:lut_const=32'h9785396f;
 8'd144:lut_const=32'h9780396b;
 8'd145:lut_const=32'h977b3967;
 8'd146:lut_const=32'h97753963;
 8'd147:lut_const=32'h97703960;
 8'd148:lut_const=32'h976b395c;
 8'd149:lut_const=32'h97663958;
 8'd150:lut_const=32'h97613954;
 8'd151:lut_const=32'h975c3951;
 8'd152:lut_const=32'h9757394d;
 8'd153:lut_const=32'h97523949;
 8'd154:lut_const=32'h974d3946;
 8'd155:lut_const=32'h97483942;
 8'd156:lut_const=32'h9742393e;
 8'd157:lut_const=32'h973d393b;
 8'd158:lut_const=32'h97383937;
 8'd159:lut_const=32'h97333934;
 8'd160:lut_const=32'h972e3930;
 8'd161:lut_const=32'h9729392c;
 8'd162:lut_const=32'h97253929;
 8'd163:lut_const=32'h97203925;
 8'd164:lut_const=32'h971b3922;
 8'd165:lut_const=32'h9716391e;
 8'd166:lut_const=32'h9711391b;
 8'd167:lut_const=32'h970c3917;
 8'd168:lut_const=32'h97073914;
 8'd169:lut_const=32'h97023910;
 8'd170:lut_const=32'h96fd390c;
 8'd171:lut_const=32'h96f93909;
 8'd172:lut_const=32'h96f43906;
 8'd173:lut_const=32'h96ef3902;
 8'd174:lut_const=32'h96ea38ff;
 8'd175:lut_const=32'h96e538fb;
 8'd176:lut_const=32'h96e138f8;
 8'd177:lut_const=32'h96dc38f4;
 8'd178:lut_const=32'h96d738f1;
 8'd179:lut_const=32'h96d238ed;
 8'd180:lut_const=32'h96ce38ea;
 8'd181:lut_const=32'h96c938e7;
 8'd182:lut_const=32'h96c438e3;
 8'd183:lut_const=32'h96bf38e0;
 8'd184:lut_const=32'h96bb38dc;
 8'd185:lut_const=32'h96b638d9;
 8'd186:lut_const=32'h96b138d6;
 8'd187:lut_const=32'h96ad38d2;
 8'd188:lut_const=32'h96a838cf;
 8'd189:lut_const=32'h96a438cc;
 8'd190:lut_const=32'h969f38c8;
 8'd191:lut_const=32'h969a38c5;
 8'd192:lut_const=32'h969638c2;
 8'd193:lut_const=32'h969138be;
 8'd194:lut_const=32'h968d38bb;
 8'd195:lut_const=32'h968838b8;
 8'd196:lut_const=32'h968438b5;
 8'd197:lut_const=32'h967f38b1;
 8'd198:lut_const=32'h967b38ae;
 8'd199:lut_const=32'h967638ab;
 8'd200:lut_const=32'h967238a8;
 8'd201:lut_const=32'h966d38a4;
 8'd202:lut_const=32'h966938a1;
 8'd203:lut_const=32'h9664389e;
 8'd204:lut_const=32'h9660389b;
 8'd205:lut_const=32'h965c3898;
 8'd206:lut_const=32'h96573894;
 8'd207:lut_const=32'h96533891;
 8'd208:lut_const=32'h964e388e;
 8'd209:lut_const=32'h964a388b;
 8'd210:lut_const=32'h96463888;
 8'd211:lut_const=32'h96413885;
 8'd212:lut_const=32'h963d3882;
 8'd213:lut_const=32'h9639387e;
 8'd214:lut_const=32'h9634387b;
 8'd215:lut_const=32'h96303878;
 8'd216:lut_const=32'h962c3875;
 8'd217:lut_const=32'h96283872;
 8'd218:lut_const=32'h9623386f;
 8'd219:lut_const=32'h961f386c;
 8'd220:lut_const=32'h961b3869;
 8'd221:lut_const=32'h96173866;
 8'd222:lut_const=32'h96123863;
 8'd223:lut_const=32'h960e3860;
 8'd224:lut_const=32'h960a385d;
 8'd225:lut_const=32'h9606385a;
 8'd226:lut_const=32'h96023857;
 8'd227:lut_const=32'h95fd3854;
 8'd228:lut_const=32'h95f93851;
 8'd229:lut_const=32'h95f5384e;
 8'd230:lut_const=32'h95f1384b;
 8'd231:lut_const=32'h95ed3848;
 8'd232:lut_const=32'h95e93845;
 8'd233:lut_const=32'h95e53842;
 8'd234:lut_const=32'h95e1383f;
 8'd235:lut_const=32'h95dd383c;
 8'd236:lut_const=32'h95d93839;
 8'd237:lut_const=32'h95d43836;
 8'd238:lut_const=32'h95d03833;
 8'd239:lut_const=32'h95cc3830;
 8'd240:lut_const=32'h95c8382d;
 8'd241:lut_const=32'h95c4382a;
 8'd242:lut_const=32'h95c03828;
 8'd243:lut_const=32'h95bc3825;
 8'd244:lut_const=32'h95b83822;
 8'd245:lut_const=32'h95b5381f;
 8'd246:lut_const=32'h95b1381c;
 8'd247:lut_const=32'h95ad3819;
 8'd248:lut_const=32'h95a93816;
 8'd249:lut_const=32'h95a53814;
 8'd250:lut_const=32'h95a13811;
 8'd251:lut_const=32'h959d380e;
 8'd252:lut_const=32'h9599380b;
 8'd253:lut_const=32'h95953808;
 8'd254:lut_const=32'h95913806;
 8'd255:lut_const=32'h958d3803;
 default:lut_const=0;endcase end endfunction
 reg [32-1:0] t;always @(posedge clk)if(ce)t<=fraction256(f256);
 reg [32-1:0] table_word;always @(posedge clk)if(ce)table_word<=lut_const(index);
 wire [32-1:0] base=m05_half(table_word[15:0]);
 wire [32-1:0] slope=m05_half(table_word[31:16]);
 reg [32-1:0] t_d26;always @(posedge clk)if(ce)t_d26<=t;
 assign mul_a[224+:32]=slope;assign mul_b[224+:32]=t_d26;
 wire [32-1:0] st=mul_y[224+:32];
 reg [32-1:0] base_d27;always @(posedge clk)if(ce)base_d27<=base;
 reg [32-1:0] base_d28;always @(posedge clk)if(ce)base_d28<=base_d27;
 reg [32-1:0] base_d29;always @(posedge clk)if(ce)base_d29<=base_d28;
 assign add_a[160+:32]=base_d29;assign add_b[160+:32]=st;
 wire [32-1:0] ef=add_y[160+:32];
 reg [32-1:0] ni_d22;always @(posedge clk)if(ce)ni_d22<=ni;
 reg [32-1:0] ni_d23;always @(posedge clk)if(ce)ni_d23<=ni_d22;
 reg [32-1:0] ni_d24;always @(posedge clk)if(ce)ni_d24<=ni_d23;
 reg [32-1:0] ni_d25;always @(posedge clk)if(ce)ni_d25<=ni_d24;
 reg [32-1:0] ni_d26;always @(posedge clk)if(ce)ni_d26<=ni_d25;
 reg [32-1:0] ni_d27;always @(posedge clk)if(ce)ni_d27<=ni_d26;
 reg [32-1:0] ni_d28;always @(posedge clk)if(ce)ni_d28<=ni_d27;
 reg [32-1:0] ni_d29;always @(posedge clk)if(ce)ni_d29<=ni_d28;
 reg [32-1:0] ni_d30;always @(posedge clk)if(ce)ni_d30<=ni_d29;
 reg [32-1:0] ni_d31;always @(posedge clk)if(ce)ni_d31<=ni_d30;
 reg [32-1:0] ni_d32;always @(posedge clk)if(ce)ni_d32<=ni_d31;
 reg [32-1:0] exp_value;always @(posedge clk)if(ce)exp_value<=ni_d32>255 ? 32'b0:m05_scale(ef,ni_d32[7:0]);
 reg [16-1:0] opacity_d1;always @(posedge clk)if(ce)opacity_d1<=opacity;
 reg [16-1:0] opacity_d2;always @(posedge clk)if(ce)opacity_d2<=opacity_d1;
 reg [16-1:0] opacity_d3;always @(posedge clk)if(ce)opacity_d3<=opacity_d2;
 reg [16-1:0] opacity_d4;always @(posedge clk)if(ce)opacity_d4<=opacity_d3;
 reg [16-1:0] opacity_d5;always @(posedge clk)if(ce)opacity_d5<=opacity_d4;
 reg [16-1:0] opacity_d6;always @(posedge clk)if(ce)opacity_d6<=opacity_d5;
 reg [16-1:0] opacity_d7;always @(posedge clk)if(ce)opacity_d7<=opacity_d6;
 reg [16-1:0] opacity_d8;always @(posedge clk)if(ce)opacity_d8<=opacity_d7;
 reg [16-1:0] opacity_d9;always @(posedge clk)if(ce)opacity_d9<=opacity_d8;
 reg [16-1:0] opacity_d10;always @(posedge clk)if(ce)opacity_d10<=opacity_d9;
 reg [16-1:0] opacity_d11;always @(posedge clk)if(ce)opacity_d11<=opacity_d10;
 reg [16-1:0] opacity_d12;always @(posedge clk)if(ce)opacity_d12<=opacity_d11;
 reg [16-1:0] opacity_d13;always @(posedge clk)if(ce)opacity_d13<=opacity_d12;
 reg [16-1:0] opacity_d14;always @(posedge clk)if(ce)opacity_d14<=opacity_d13;
 reg [16-1:0] opacity_d15;always @(posedge clk)if(ce)opacity_d15<=opacity_d14;
 reg [16-1:0] opacity_d16;always @(posedge clk)if(ce)opacity_d16<=opacity_d15;
 reg [16-1:0] opacity_d17;always @(posedge clk)if(ce)opacity_d17<=opacity_d16;
 reg [16-1:0] opacity_d18;always @(posedge clk)if(ce)opacity_d18<=opacity_d17;
 reg [16-1:0] opacity_d19;always @(posedge clk)if(ce)opacity_d19<=opacity_d18;
 reg [16-1:0] opacity_d20;always @(posedge clk)if(ce)opacity_d20<=opacity_d19;
 reg [16-1:0] opacity_d21;always @(posedge clk)if(ce)opacity_d21<=opacity_d20;
 reg [16-1:0] opacity_d22;always @(posedge clk)if(ce)opacity_d22<=opacity_d21;
 reg [16-1:0] opacity_d23;always @(posedge clk)if(ce)opacity_d23<=opacity_d22;
 reg [16-1:0] opacity_d24;always @(posedge clk)if(ce)opacity_d24<=opacity_d23;
 reg [16-1:0] opacity_d25;always @(posedge clk)if(ce)opacity_d25<=opacity_d24;
 reg [16-1:0] opacity_d26;always @(posedge clk)if(ce)opacity_d26<=opacity_d25;
 reg [16-1:0] opacity_d27;always @(posedge clk)if(ce)opacity_d27<=opacity_d26;
 reg [16-1:0] opacity_d28;always @(posedge clk)if(ce)opacity_d28<=opacity_d27;
 reg [16-1:0] opacity_d29;always @(posedge clk)if(ce)opacity_d29<=opacity_d28;
 reg [16-1:0] opacity_d30;always @(posedge clk)if(ce)opacity_d30<=opacity_d29;
 reg [16-1:0] opacity_d31;always @(posedge clk)if(ce)opacity_d31<=opacity_d30;
 reg [16-1:0] opacity_d32;always @(posedge clk)if(ce)opacity_d32<=opacity_d31;
 assign mul_a[256+:32]=ef;assign mul_b[256+:32]=m05_half(opacity_d32);
 wire [32-1:0] raw_alpha_full=mul_y[256+:32];
 wire [(9+12)-1:0] raw_alpha=m05_alpha_compact(raw_alpha_full);
 reg [32-1:0] ni_d33;always @(posedge clk)if(ce)ni_d33<=ni_d32;
 reg [32-1:0] ni_d34;always @(posedge clk)if(ce)ni_d34<=ni_d33;
 reg [32-1:0] ni_d35;always @(posedge clk)if(ce)ni_d35<=ni_d34;
 reg [(9+12)-1:0] raw_alpha_d36;always @(posedge clk)if(ce)raw_alpha_d36<=raw_alpha;
 reg [32-1:0] scaled_alpha;always @(posedge clk)if(ce)scaled_alpha<=ni_d35>255 ? 32'b0:m05_scale(m05_alpha_expand(raw_alpha),ni_d35[7:0]);
 reg [1-1:0] neg_d18;always @(posedge clk)if(ce)neg_d18<=neg;
 reg [1-1:0] neg_d19;always @(posedge clk)if(ce)neg_d19<=neg_d18;
 reg [1-1:0] neg_d20;always @(posedge clk)if(ce)neg_d20<=neg_d19;
 reg [1-1:0] neg_d21;always @(posedge clk)if(ce)neg_d21<=neg_d20;
 reg [1-1:0] neg_d22;always @(posedge clk)if(ce)neg_d22<=neg_d21;
 reg [1-1:0] neg_d23;always @(posedge clk)if(ce)neg_d23<=neg_d22;
 reg [1-1:0] neg_d24;always @(posedge clk)if(ce)neg_d24<=neg_d23;
 reg [1-1:0] neg_d25;always @(posedge clk)if(ce)neg_d25<=neg_d24;
 reg [1-1:0] neg_d26;always @(posedge clk)if(ce)neg_d26<=neg_d25;
 reg [1-1:0] neg_d27;always @(posedge clk)if(ce)neg_d27<=neg_d26;
 reg [1-1:0] neg_d28;always @(posedge clk)if(ce)neg_d28<=neg_d27;
 reg [1-1:0] neg_d29;always @(posedge clk)if(ce)neg_d29<=neg_d28;
 reg [1-1:0] neg_d30;always @(posedge clk)if(ce)neg_d30<=neg_d29;
 reg [1-1:0] neg_d31;always @(posedge clk)if(ce)neg_d31<=neg_d30;
 reg [1-1:0] neg_d32;always @(posedge clk)if(ce)neg_d32<=neg_d31;
 reg [1-1:0] neg_d33;always @(posedge clk)if(ce)neg_d33<=neg_d32;
 reg [1-1:0] neg_d34;always @(posedge clk)if(ce)neg_d34<=neg_d33;
 reg [1-1:0] neg_d35;always @(posedge clk)if(ce)neg_d35<=neg_d34;
 reg [1-1:0] neg_d36;always @(posedge clk)if(ce)neg_d36<=neg_d35;
 reg [1-1:0] cut_d18;always @(posedge clk)if(ce)cut_d18<=cut;
 reg [1-1:0] cut_d19;always @(posedge clk)if(ce)cut_d19<=cut_d18;
 reg [1-1:0] cut_d20;always @(posedge clk)if(ce)cut_d20<=cut_d19;
 reg [1-1:0] cut_d21;always @(posedge clk)if(ce)cut_d21<=cut_d20;
 reg [1-1:0] cut_d22;always @(posedge clk)if(ce)cut_d22<=cut_d21;
 reg [1-1:0] cut_d23;always @(posedge clk)if(ce)cut_d23<=cut_d22;
 reg [1-1:0] cut_d24;always @(posedge clk)if(ce)cut_d24<=cut_d23;
 reg [1-1:0] cut_d25;always @(posedge clk)if(ce)cut_d25<=cut_d24;
 reg [1-1:0] cut_d26;always @(posedge clk)if(ce)cut_d26<=cut_d25;
 reg [1-1:0] cut_d27;always @(posedge clk)if(ce)cut_d27<=cut_d26;
 reg [1-1:0] cut_d28;always @(posedge clk)if(ce)cut_d28<=cut_d27;
 reg [1-1:0] cut_d29;always @(posedge clk)if(ce)cut_d29<=cut_d28;
 reg [1-1:0] cut_d30;always @(posedge clk)if(ce)cut_d30<=cut_d29;
 reg [1-1:0] cut_d31;always @(posedge clk)if(ce)cut_d31<=cut_d30;
 reg [1-1:0] cut_d32;always @(posedge clk)if(ce)cut_d32<=cut_d31;
 reg [1-1:0] cut_d33;always @(posedge clk)if(ce)cut_d33<=cut_d32;
 reg [1-1:0] cut_d34;always @(posedge clk)if(ce)cut_d34<=cut_d33;
 reg [1-1:0] cut_d35;always @(posedge clk)if(ce)cut_d35<=cut_d34;
 reg [1-1:0] cut_d36;always @(posedge clk)if(ce)cut_d36<=cut_d35;
 reg [32-1:0] q_d18;always @(posedge clk)if(ce)q_d18<=q;
 reg [32-1:0] q_d19;always @(posedge clk)if(ce)q_d19<=q_d18;
 reg [32-1:0] q_d20;always @(posedge clk)if(ce)q_d20<=q_d19;
 reg [32-1:0] q_d21;always @(posedge clk)if(ce)q_d21<=q_d20;
 reg [32-1:0] q_d22;always @(posedge clk)if(ce)q_d22<=q_d21;
 reg [32-1:0] q_d23;always @(posedge clk)if(ce)q_d23<=q_d22;
 reg [32-1:0] q_d24;always @(posedge clk)if(ce)q_d24<=q_d23;
 reg [32-1:0] q_d25;always @(posedge clk)if(ce)q_d25<=q_d24;
 reg [32-1:0] q_d26;always @(posedge clk)if(ce)q_d26<=q_d25;
 reg [32-1:0] q_d27;always @(posedge clk)if(ce)q_d27<=q_d26;
 reg [32-1:0] q_d28;always @(posedge clk)if(ce)q_d28<=q_d27;
 reg [32-1:0] q_d29;always @(posedge clk)if(ce)q_d29<=q_d28;
 reg [32-1:0] q_d30;always @(posedge clk)if(ce)q_d30<=q_d29;
 reg [32-1:0] q_d31;always @(posedge clk)if(ce)q_d31<=q_d30;
 reg [32-1:0] q_d32;always @(posedge clk)if(ce)q_d32<=q_d31;
 reg [32-1:0] q_d33;always @(posedge clk)if(ce)q_d33<=q_d32;
 reg [32-1:0] q_d34;always @(posedge clk)if(ce)q_d34<=q_d33;
 reg [32-1:0] q_d35;always @(posedge clk)if(ce)q_d35<=q_d34;
 reg [32-1:0] q_d36;always @(posedge clk)if(ce)q_d36<=q_d35;
 reg [32-1:0] exp_value_d34;always @(posedge clk)if(ce)exp_value_d34<=exp_value;
 reg [32-1:0] exp_value_d35;always @(posedge clk)if(ce)exp_value_d35<=exp_value_d34;
 reg [32-1:0] exp_value_d36;always @(posedge clk)if(ce)exp_value_d36<=exp_value_d35;
 reg [8-1:0] status1_d3;always @(posedge clk)if(ce)status1_d3<=status1;
 reg [8-1:0] status1_d4;always @(posedge clk)if(ce)status1_d4<=status1_d3;
 reg [8-1:0] status1_d5;always @(posedge clk)if(ce)status1_d5<=status1_d4;
 reg [8-1:0] status1_d6;always @(posedge clk)if(ce)status1_d6<=status1_d5;
 reg [8-1:0] status1_d7;always @(posedge clk)if(ce)status1_d7<=status1_d6;
 reg [8-1:0] status1_d8;always @(posedge clk)if(ce)status1_d8<=status1_d7;
 reg [8-1:0] status1_d9;always @(posedge clk)if(ce)status1_d9<=status1_d8;
 reg [8-1:0] status1_d10;always @(posedge clk)if(ce)status1_d10<=status1_d9;
 reg [8-1:0] status1_d11;always @(posedge clk)if(ce)status1_d11<=status1_d10;
 reg [8-1:0] status1_d12;always @(posedge clk)if(ce)status1_d12<=status1_d11;
 reg [8-1:0] status1_d13;always @(posedge clk)if(ce)status1_d13<=status1_d12;
 reg [8-1:0] status1_d14;always @(posedge clk)if(ce)status1_d14<=status1_d13;
 reg [8-1:0] status1_d15;always @(posedge clk)if(ce)status1_d15<=status1_d14;
 reg [8-1:0] status1_d16;always @(posedge clk)if(ce)status1_d16<=status1_d15;
 reg [8-1:0] status1_d17;always @(posedge clk)if(ce)status1_d17<=status1_d16;
 reg [8-1:0] status1_d18;always @(posedge clk)if(ce)status1_d18<=status1_d17;
 reg [8-1:0] status1_d19;always @(posedge clk)if(ce)status1_d19<=status1_d18;
 reg [8-1:0] status1_d20;always @(posedge clk)if(ce)status1_d20<=status1_d19;
 reg [8-1:0] status1_d21;always @(posedge clk)if(ce)status1_d21<=status1_d20;
 reg [8-1:0] status1_d22;always @(posedge clk)if(ce)status1_d22<=status1_d21;
 reg [8-1:0] status1_d23;always @(posedge clk)if(ce)status1_d23<=status1_d22;
 reg [8-1:0] status1_d24;always @(posedge clk)if(ce)status1_d24<=status1_d23;
 reg [8-1:0] status1_d25;always @(posedge clk)if(ce)status1_d25<=status1_d24;
 reg [8-1:0] status1_d26;always @(posedge clk)if(ce)status1_d26<=status1_d25;
 reg [8-1:0] status1_d27;always @(posedge clk)if(ce)status1_d27<=status1_d26;
 reg [8-1:0] status1_d28;always @(posedge clk)if(ce)status1_d28<=status1_d27;
 reg [8-1:0] status1_d29;always @(posedge clk)if(ce)status1_d29<=status1_d28;
 reg [8-1:0] status1_d30;always @(posedge clk)if(ce)status1_d30<=status1_d29;
 reg [8-1:0] status1_d31;always @(posedge clk)if(ce)status1_d31<=status1_d30;
 reg [8-1:0] status1_d32;always @(posedge clk)if(ce)status1_d32<=status1_d31;
 reg [8-1:0] status1_d33;always @(posedge clk)if(ce)status1_d33<=status1_d32;
 reg [8-1:0] status1_d34;always @(posedge clk)if(ce)status1_d34<=status1_d33;
 reg [8-1:0] status1_d35;always @(posedge clk)if(ce)status1_d35<=status1_d34;
 reg [8-1:0] status1_d36;always @(posedge clk)if(ce)status1_d36<=status1_d35;
 reg [32-1:0] clip;always @(posedge clk)if(ce)clip<=(neg_d36||cut_d36) ? 32'b0:m05_min(m05_half(16'h3bfe),scaled_alpha);
 reg [8-1:0] status;always @(posedge clk)if(ce)status<=status1_d36!=0 ? status1_d36:((q_d36[30:23]==255||raw_alpha_d36[12+7-:8]==255||exp_value_d36[30:23]==255) ? 8'd3:8'd0);
 reg [32-1:0] q_d37;always @(posedge clk)if(ce)q_d37<=q_d36;
 reg [32-1:0] q_d38;always @(posedge clk)if(ce)q_d38<=q_d37;
 reg [32-1:0] exp_value_d37;always @(posedge clk)if(ce)exp_value_d37<=exp_value_d36;
 reg [32-1:0] exp_value_d38;always @(posedge clk)if(ce)exp_value_d38<=exp_value_d37;
 reg [32-1:0] clip_d38;always @(posedge clk)if(ce)clip_d38<=clip;
 reg [192-1:0] tag_d1;always @(posedge clk)if(ce)tag_d1<=tag;
 reg [192-1:0] tag_d2;always @(posedge clk)if(ce)tag_d2<=tag_d1;
 reg [192-1:0] tag_d3;always @(posedge clk)if(ce)tag_d3<=tag_d2;
 reg [192-1:0] tag_d4;always @(posedge clk)if(ce)tag_d4<=tag_d3;
 reg [192-1:0] tag_d5;always @(posedge clk)if(ce)tag_d5<=tag_d4;
 reg [192-1:0] tag_d6;always @(posedge clk)if(ce)tag_d6<=tag_d5;
 reg [192-1:0] tag_d7;always @(posedge clk)if(ce)tag_d7<=tag_d6;
 reg [192-1:0] tag_d8;always @(posedge clk)if(ce)tag_d8<=tag_d7;
 reg [192-1:0] tag_d9;always @(posedge clk)if(ce)tag_d9<=tag_d8;
 reg [192-1:0] tag_d10;always @(posedge clk)if(ce)tag_d10<=tag_d9;
 reg [192-1:0] tag_d11;always @(posedge clk)if(ce)tag_d11<=tag_d10;
 reg [192-1:0] tag_d12;always @(posedge clk)if(ce)tag_d12<=tag_d11;
 reg [192-1:0] tag_d13;always @(posedge clk)if(ce)tag_d13<=tag_d12;
 reg [192-1:0] tag_d14;always @(posedge clk)if(ce)tag_d14<=tag_d13;
 reg [192-1:0] tag_d15;always @(posedge clk)if(ce)tag_d15<=tag_d14;
 reg [192-1:0] tag_d16;always @(posedge clk)if(ce)tag_d16<=tag_d15;
 reg [192-1:0] tag_d17;always @(posedge clk)if(ce)tag_d17<=tag_d16;
 reg [192-1:0] tag_d18;always @(posedge clk)if(ce)tag_d18<=tag_d17;
 reg [192-1:0] tag_d19;always @(posedge clk)if(ce)tag_d19<=tag_d18;
 reg [192-1:0] tag_d20;always @(posedge clk)if(ce)tag_d20<=tag_d19;
 reg [192-1:0] tag_d21;always @(posedge clk)if(ce)tag_d21<=tag_d20;
 reg [192-1:0] tag_d22;always @(posedge clk)if(ce)tag_d22<=tag_d21;
 reg [192-1:0] tag_d23;always @(posedge clk)if(ce)tag_d23<=tag_d22;
 reg [192-1:0] tag_d24;always @(posedge clk)if(ce)tag_d24<=tag_d23;
 reg [192-1:0] tag_d25;always @(posedge clk)if(ce)tag_d25<=tag_d24;
 reg [192-1:0] tag_d26;always @(posedge clk)if(ce)tag_d26<=tag_d25;
 reg [192-1:0] tag_d27;always @(posedge clk)if(ce)tag_d27<=tag_d26;
 reg [192-1:0] tag_d28;always @(posedge clk)if(ce)tag_d28<=tag_d27;
 reg [192-1:0] tag_d29;always @(posedge clk)if(ce)tag_d29<=tag_d28;
 reg [192-1:0] tag_d30;always @(posedge clk)if(ce)tag_d30<=tag_d29;
 reg [192-1:0] tag_d31;always @(posedge clk)if(ce)tag_d31<=tag_d30;
 reg [192-1:0] tag_d32;always @(posedge clk)if(ce)tag_d32<=tag_d31;
 reg [192-1:0] tag_d33;always @(posedge clk)if(ce)tag_d33<=tag_d32;
 reg [192-1:0] tag_d34;always @(posedge clk)if(ce)tag_d34<=tag_d33;
 reg [192-1:0] tag_d35;always @(posedge clk)if(ce)tag_d35<=tag_d34;
 reg [192-1:0] tag_d36;always @(posedge clk)if(ce)tag_d36<=tag_d35;
 reg [192-1:0] tag_d37;always @(posedge clk)if(ce)tag_d37<=tag_d36;
 reg [192-1:0] tag_d38;always @(posedge clk)if(ce)tag_d38<=tag_d37;
 reg [1-1:0] neg_d37;always @(posedge clk)if(ce)neg_d37<=neg_d36;
 reg [1-1:0] neg_d38;always @(posedge clk)if(ce)neg_d38<=neg_d37;
 reg [8-1:0] status_d38;always @(posedge clk)if(ce)status_d38<=status;
 reg [32-1:0] ni_d36;always @(posedge clk)if(ce)ni_d36<=ni_d35;
 reg [16-1:0] alpha16;always @(posedge clk)if(ce)alpha16<=(neg_d36||cut_d36) ? 16'b0:m05_alpha_e11_encode(m05_alpha_expand(raw_alpha_d36),ni_d36);
 reg [16-1:0] alpha16_d38;always @(posedge clk)if(ce)alpha16_d38<=alpha16;
 wire [1-1:0] low=m05_lt(clip,32'h3b808081);
 reg [1-1:0] low_d38;always @(posedge clk)if(ce)low_d38<=low;
 assign response={status_d38,low_d38,neg_d38,alpha16_d38,tag_d38};
 assign debug_q=q_d38;assign debug_exp=exp_value_d38;assign debug_alpha=clip_d38;
endmodule

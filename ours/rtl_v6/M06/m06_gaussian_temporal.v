// Fixed V7 T3_Q500 production module; see external release documentation.
module m06_gaussian_temporal #(parameter ENABLE_EXPERIMENTAL=0, parameter ALLOW_EXTERNAL_ANCHORS=0)(input wire clk,rst_n,
 input wire flush_valid,input wire [31:0] flush_epoch,output reg flush_ack,
 input wire i0306_valid,output wire i0306_ready,input wire [409:0] i0306_payload,
 input wire i0406_valid,output wire i0406_ready,input wire [231:0] i0406_payload,
 input wire i0506_valid,output wire i0506_ready,input wire [321:0] i0506_payload,
 input wire i0506e_valid,output wire i0506e_ready,input wire [231:0] i0506e_payload,
 input wire i1006d_valid,output wire i1006d_ready,input wire [321:0] i1006d_payload,
 input wire i1006e_valid,output wire i1006e_ready,input wire [231:0] i1006e_payload,
 output wire i0603_valid,input wire i0603_ready,output wire [231:0] i0603_payload,
 output wire i0605_valid,input wire i0605_ready,output wire [409:0] i0605_payload,
 output wire i0610r_valid,input wire i0610r_ready,output wire [255:0] i0610r_payload,
 output wire i0610w_valid,input wire i0610w_ready,output reg [321:0] i0610w_payload,
 output wire i0610a_valid,input wire i0610a_ready,output wire [255:0] i0610a_payload);
// IEEE binary32 helpers. Integer datapaths only; round to nearest, ties even.














function automatic [27:0] m06_jam;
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
  m06_jam=v;
 end
endfunction
// Internal activation format: sign/E4/M11, bias 8, always 16 data bits.
// Blocks outside the beneficial finite interval use standard FP16 instead.
function automatic [31:0] m06_act;
 input [15:0] h;integer e,k;reg [23:0] m;
 begin
  e=h[14:11];m={13'b0,h[10:0]};
  if(e==0)begin
   e=120;
   for(k=0;k<11;k=k+1)if(m!=0&&!m[11])begin m=m<<1;e=e-1;end
   m06_act=m==0?{h[15],31'b0}:({h[15],8'b0,m[10:0],12'b0}|(e<<23));
  end else if(e==15)m06_act={h[15],8'hff,h[10:0],12'b0};
  else m06_act={h[15],8'b0,h[10:0],12'b0}|((e+119)<<23);
 end
endfunction
function automatic [15:0] m06_to_act;
 input [31:0] a;reg [31:0] m,v;reg guard,sticky;integer e,n,k;
 begin
  e=a[30:23]-119;m={8'b0,(a[30:23]!=0),a[22:0]};
  n=e>0?12:13-e;v=0;guard=0;sticky=0;
  if(n<32)v=m>>n;
  for(k=0;k<32;k=k+1)begin if(k==n-1)guard=m[k];if(k<n-1)sticky=sticky|m[k];end
  v=v+(guard&&(sticky||v[0]));
  if(e<=0)begin e=0;if(v[11])e=1;end
  else if(v[12])begin v=v>>1;e=e+1;end
  if(a[30:23]==255)m06_to_act={a[31],4'hf,(a[22:0]!=0?11'h400:11'b0)};
  else if(e>=15)m06_to_act={a[31],4'hf,11'b0};
  else m06_to_act={a[31],4'b0,v[10:0]}|(e<<11);
 end
endfunction
function automatic [31:0] m06_pack;
 input s; input integer exponent; input [27:0] sig;
 reg [27:0] v; reg [24:0] rounded; integer e,k,top,n;
 begin
  v=sig; e=exponent;
  if(v[27]) begin v=m06_jam(v,1); e=e+1; end
  // Priority leading-one encoder + one barrel shift, rather than 27 serial shifts.
  top=0;for(k=0;k<27;k=k+1)if(v[k])top=k;
  n=26-top;
  if(n>e-1)n=e-1;
  if(v!=0&&e>1)begin v=v<<n;e=e-n;end
  if(e<1) begin v=m06_jam(v,1-e); e=1; end
  rounded={1'b0,v[26:3]}+(v[2]&&(v[1]||v[0]||v[3]));
  if(rounded[24]) begin rounded=rounded>>1; e=e+1; end
  if(e>=255) m06_pack={s,8'hff,23'b0};
  else if(rounded==0) m06_pack={s,31'b0};
  else if(!rounded[23]) m06_pack={s,8'b0,rounded[22:0]};
  else m06_pack={s,8'b0,rounded[22:0]} | (e<<23);
 end
endfunction
// Signed 16-bit block mantissa, value = signed(h) * 2^(shared_exp-141).
// Shared exponents occupy existing unused metadata bytes, not data words.
function automatic [16:0] m06_bfp_encode;
 input [31:0] a;input [7:0] shared_exp;
 integer n,k;reg [31:0] m,v;reg guard,sticky;
 begin
  n=shared_exp-a[30:23]+9;m={8'b0,(a[30:23]!=0),a[22:0]};v=0;guard=0;sticky=0;
  if(n>=0&&n<32)v=m>>n;
  for(k=0;k<32;k=k+1)begin if(k==n-1)guard=m[k];if(k<n-1)sticky=sticky|m[k];end
  v=v+(guard&&(sticky||v[0]));
  m06_bfp_encode={v>32767,(a[31]?(~v[15:0]+16'd1):v[15:0])};
 end
endfunction
function automatic [31:0] m06_bfp_decode;
 input [15:0] h;input [7:0] shared_exp;
 integer k,top,e;reg [15:0] mag;reg [31:0] frac;
 begin
  mag=h[15]?(~h+16'd1):h;top=0;frac=0;
  for(k=0;k<16;k=k+1)if(mag[k])top=k;
  frac={16'b0,mag}<<(23-top);e=shared_exp-14+top;
  m06_bfp_decode=mag==0?{h[15],31'b0}:({h[15],8'b0,frac[22:0]}|(e<<23));
 end
endfunction
function automatic [31:0] m06_half;
 input [15:0] h; integer e,k; reg [23:0] m;
 begin
  e=h[14:10];m={14'b0,h[9:0]};
  if(e==0) begin
   e=113;
   for(k=0;k<10;k=k+1) if(m!=0&&!m[10]) begin m=m<<1;e=e-1;end
   m06_half=m==0?{h[15],31'b0}:({h[15],8'b0,m[9:0],13'b0}|(e<<23));
  end else if(e==31) m06_half={h[15],8'hff,h[9:0],13'b0};
  else m06_half={h[15],8'b0,h[9:0],13'b0}|((e+112)<<23);
 end
endfunction
function automatic [31:0] m06_fixed_float;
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
  m06_fixed_float=mag==0?32'b0:m06_pack(s,top-frac+127,sig);
 end
endfunction
// {overflow, signed Q code[10:0]}; F=5 (coeff) or 8 (score). No silent wrapping.
function automatic [11:0] m06_q11;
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
   m06_q11={1'b1,(a[31]?11'h400:11'h3ff)};
  else m06_q11={1'b0,(a[31]?(~mag[10:0]+11'd1):mag[10:0])};
 end
endfunction

// COEFF-11 finite-only minifloat or signed fixed point. No interface growth.
// The original Q6.5 acceptance-domain check remains active for minifloat.
function automatic [11:0] m06_coeff_encode;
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
  domain=m06_q11(a,5);
  if(1==0)m06_coeff_encode=m06_q11(a,5);
  else m06_coeff_encode={domain[11]||a[30:23]==255||e>=(1<<eb),code};
 end
endfunction

function automatic [31:0] m06_coeff_decode;
 input [10:0] code;
 integer mb,e,k,top;reg [31:0] mag,frac;
 begin
  mb=10-4;e=(code>>mb)&((1<<4)-1);
  mag=code&((1<<mb)-1);frac=0;top=0;
  if(1==0)
   m06_coeff_decode=m06_fixed_float({{53{code[10]}},code},5);
  else if(e!=0)begin
   frac=mag<<(23-mb);m06_coeff_decode={code[10],31'b0}|((e-10+127)<<23)|frac;
  end else if(mag==0)m06_coeff_decode={code[10],31'b0};
  else begin
   for(k=0;k<10;k=k+1)if(mag[k])top=k;
   frac=mag<<(23-top);
   m06_coeff_decode={code[10],8'b0,frac[22:0]}|((1-10-mb+top+127)<<23);
  end
 end
endfunction

function automatic [15:0] m06_to_half;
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
  if(a[30:23]==255)m06_to_half={a[31],5'h1f,(a[22:0]!=0?10'h200:10'b0)};
  else if(e>=31)m06_to_half={a[31],5'h1f,10'b0};
  else m06_to_half={a[31],5'b0,v[9:0]}|(e<<10);
 end
endfunction
function automatic m06_lt;
 input [31:0] a,b;
 begin
  if(a[30:0]==0&&b[30:0]==0)m06_lt=0;
  else if(a[31]!=b[31])m06_lt=a[31];
  else m06_lt=a[31]?(a[30:0]>b[30:0]):(a[30:0]<b[30:0]);
 end
endfunction
function automatic [31:0] m06_max;
 input [31:0] a,b;begin m06_max=m06_lt(a,b)?b:a;end
endfunction
function automatic [31:0] m06_min;
 input [31:0] a,b;begin m06_min=m06_lt(a,b)?a:b;end
endfunction
function automatic [31:0] m06_floor;
 input [31:0] a;integer e;reg [31:0] v;reg remnant;
 begin
  e=a[30:23]-127;v={8'b0,1'b1,a[22:0]};remnant=0;
  if(e<0)begin v=0;remnant=a[30:0]!=0;end
  else if(e<23)begin remnant=(v&((32'd1<<(23-e))-1))!=0;v=v>>(23-e);end
  else if(e<31)v=v<<(e-23);else v=32'h7fffffff;
  m06_floor=a[31]?(~v+1-remnant):v;
 end
endfunction
function automatic [31:0] m06_ceil;
 input [31:0] a;begin m06_ceil=-m06_floor({~a[31],a[30:0]});end
endfunction
// Nonnegative FP32 to ceil(U32), with an explicit overflow bit.
function automatic [32:0] m06_uceil;
 input [31:0] a;integer e;reg [31:0] m,v;reg fractional;
 begin
  e=a[30:23]-127;m={8'b0,1'b1,a[22:0]};v=0;fractional=0;
  if(e<0)v=a[30:0]!=0;
  else if(e<23)begin fractional=(m&((32'd1<<(23-e))-1))!=0;v=(m>>(23-e))+fractional;end
  else if(e<32)v=m<<(e-23);
  m06_uceil={(a[30:23]==255||e>=32||(a[31]&&a[30:0]!=0)),v};
 end
endfunction

// R2 finite-only minifloat boundary conversion; same 12/11-bit field widths.
function automatic [12:0] m06_mini_encode;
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
  m06_mini_encode={(a[30:23]==255||e>=(1<<eb)),12'b0};
  m06_mini_encode[11:0]=(a[31]<<(width-1))|(e<<mb)|(v&((64'd1<<mb)-1));
 end
endfunction
function automatic [31:0] m06_mini_decode;
 input [11:0] code;input integer width,eb,bias;
 integer mb,e,k,top;reg [31:0] mag,frac;
 begin
  mb=width-eb-1;e=(code>>mb)&((1<<eb)-1);mag=code&((1<<mb)-1);frac=0;top=0;
  if(e!=0)begin frac=mag<<(23-mb);m06_mini_decode=(code[width-1] ? 32'h80000000:32'b0)|((e-bias+127)<<23)|frac;end
  else if(mag==0)m06_mini_decode=code[width-1] ? 32'h80000000:32'b0;
  else begin
   for(k=0;k<11;k=k+1)if(mag[k])top=k;
   frac=mag<<(23-top);
   m06_mini_decode=(code[width-1] ? 32'h80000000:32'b0)|((1-bias-mb+top+127)<<23)|{9'b0,frac[22:0]};
  end
 end
endfunction
// KERNEL_PARAM R2 centers: binary32 sign/exponent/top 14 fraction bits.
function automatic [31:0] m06_center_decode;
 input [22:0] code;begin m06_center_decode={code,9'b0};end
endfunction
// Producer helper for the revised M06/M10 kernel record (no port-width change).
function automatic [22:0] m06_center_encode;
 input [31:0] a;
 begin m06_center_encode=a[31:9]+(a[8]&&((|a[7:0])||a[9]));end
endfunction
function automatic [127:0] m06_kernel_encode;
 input [31:0] mu_u,mu_v;input [15:0] a,b,c,opacity,gid;input valid;
 begin m06_kernel_encode={1'b0,valid,gid,opacity,c,b,a,m06_center_encode(mu_v),m06_center_encode(mu_u)};end
endfunction
// I0509 alpha R2 is BF16 RNE with FP32-subnormal FTZ, clamped to the largest BF16 below the 0.999 cap.
function automatic [15:0] m06_alpha_encode;
 input [31:0] a;reg [16:0] rounded;
 begin rounded={1'b0,a[31:16]}+(a[15]&&((|a[14:0])||a[16]));
  m06_alpha_encode=a[30:23]==0 ? 16'b0:(rounded>17'h03f7f ? 16'h3f7f:rounded[15:0]);
 end
endfunction
function automatic [31:0] m06_alpha_decode;
 input [15:0] code;begin m06_alpha_decode={code,16'b0};end
endfunction
// Shared consumer decoder for M06: exact I0506 160-bit layout, component 0..13.
function automatic [31:0] m06_raw_decode;
 input [159:0] record;input integer component;
 integer off,w,frac;reg [11:0] q;reg [63:0] signedq;
 begin
  if(component<3)begin q=record[component*12+:12];m06_raw_decode=m06_mini_decode(q,12,5,30);end
  else if(component==10)begin q={1'b0,record[116+:11]};m06_raw_decode=m06_mini_decode(q,11,5,24);end
  else begin
   w=component<6 ? 12:11;frac=component<6 ? 6:component<10 ? 7:8;
   off=component<6 ? component*12:component<10 ? 72+(component-6)*11:127+(component-11)*11;
   q=(record>>off)&((12'd1<<w)-1);
   signedq=q[w-1] ? ({64{1'b1}}<<w)|q:{52'b0,q};
   m06_raw_decode=m06_fixed_float(signedq,frac);
  end
 end
endfunction

// IEEE binary32 -> integer, RNE ties-even followed by algorithm-specified clamp.
function automatic [31:0] m06_quant;
 input [31:0] a;input integer lower,upper;
 reg [63:0] sig,mag,base;reg guard,sticky;reg signed [63:0] value;integer e,n,k;
 begin
  e=a[30:23];sig={40'b0,(e!=0),a[22:0]};n=e==0?149:150-e;
  base=0;guard=0;sticky=0;
  if(n>0)begin
   if(n<64)base=sig>>n;
   for(k=0;k<64;k=k+1)begin if(k==n-1)guard=sig[k];if(k<n-1)sticky=sticky|sig[k];end
   mag=base+(guard&&(sticky||base[0]));
  end else if(n>=-32)mag=sig<<(-n);else mag=64'h7fffffffffffffff;
  value=a[31]?-$signed(mag):$signed(mag);
  if(value<lower)m06_quant=lower;else if(value>upper)m06_quant=upper;else m06_quant=value[31:0];
 end
endfunction
// Experimental R3 ABI: unchanged physical port and record widths.
// All codecs are round-to-nearest ties-to-even; producers reject range errors.
function automatic [31:0] m06_finite_decode;
 input [31:0] code;input integer width,eb,bias;
 integer mb,e,k,top;reg [31:0] mag,frac;
 begin
  mb=width-eb-1;e=(code>>mb)&((1<<eb)-1);mag=code&((32'd1<<mb)-1);top=0;frac=0;
  if(e!=0)m06_finite_decode=(code[width-1]?32'h80000000:0)|((e-bias+127)<<23)|(mag<<(23-mb));
  else if(mag==0)m06_finite_decode=code[width-1]?32'h80000000:0;
  else begin
   for(k=0;k<23;k=k+1)if(mag[k])top=k;
   frac=mag<<(23-top);m06_finite_decode=(code[width-1]?32'h80000000:0)|((1-bias-mb+top+127)<<23)|{9'd0,frac[22:0]};
  end
 end
endfunction
function automatic [31:0] m06_bf16;
 input [15:0] code;begin m06_bf16={code,16'd0};end
endfunction
function automatic [15:0] m06_to_bf16;
 input [31:0] value;
 begin m06_to_bf16=value[31:16]+(value[15]&&((|value[14:0])||value[16]));end
endfunction
function automatic [31:0] m06_raw_r3_decode;
 input [159:0] record;input integer component;
 integer off,w,f,idx,small_index;reg [31:0] code;reg [63:0] sx;
 begin
  code=0;sx=0;idx=record[121:120];small_index=0;off=0;w=0;f=0;
  if(component<3)m06_raw_r3_decode=m06_mini_decode(record[12*component+:12],12,5,30);
  else if(component==10)m06_raw_r3_decode=m06_mini_decode({1'b0,record[122+:11]},11,5,24);
  else if(component>=6&&component<10&&component-6==idx)m06_raw_r3_decode=0;
  else begin
   if(component<6)begin off=36+14*(component-3);w=14;f=8;end
   else if(component<10)begin small_index=component-6-(component-6>idx);off=78+14*small_index;w=14;f=13;end
   else begin off=133+9*(component-11);w=9;f=6;end
   code=(record>>off)&((32'd1<<w)-1);sx=code[w-1]?({64{1'b1}}<<w)|code:{32'd0,code};
   m06_raw_r3_decode=m06_fixed_float(sx,f);
  end
 end
endfunction
 localparam IDLE=0,DESC=1,LOAD_BONES=2,LOAD_PROTO=3,PROTO_FILL=4,CORE_START=5,CORE_WAIT=6,PROTO_SAVE=7,
  POSE_READ=8,CENTER_READ=9,MASK_READ=10,DIST_FILL=11,DIST_SAVE=12,BLEND_FILL=13,BLEND_SAVE=14,
  PRE_START=15,BLOCK=16,STATIC_READ=17,PART_READ=18,BANK_READ=19,RAW_WAIT=20,FULL_FILL=21,
  GROUP_WAIT=22,WORLD_SAVE=23,GAMMA_FILL=24,GAMMA_SAVE=25,WORLD_WRITE=26,GAMMA_WRITE=27,HOMO_WRITE=28,
  BLOCK_NEXT=29,INV_FILL=30,INV_SAVE=31,INV_WRITE=32,FINAL_WAIT=33,DONE=34,FAILED=35,
  READ_REQ=40,READ_DATA=41,WRITE_ADDR=42,WRITE_DATA=43,WRITE_ACK=44,
  PRED_PREP=50,PRED_INV_READ=51,PRED_REL_FILL=52,PRED_REL_SAVE=53,PRED_POSE_READ=54,
  PRED_DELTA_FILL=55,PRED_DELTA_SAVE=56,PRED_Q_FILL=57,PRED_Q_SAVE=58,
  PRED_BLOCK=59,PRED_STATIC=60,PRED_LEFT_H=61,PRED_LEFT_G=62,PRED_RIGHT_H=63,PRED_RIGHT_G=64,
  PRED_LEFT_ATTR=65,PRED_FILL=66,PRED_SAVE=67,PRED_FUSE_FILL=68,PRED_FUSE_SAVE=69,PRED_WRITE=70,PRED_CODE_WRITE=71,POSE_CAPTURE=100,POSE_RESTORE=101;
 reg [6:0] state,resume_state,core_return;
 reg [409:0] command;wire [409:0] queued_command;wire command_valid;reg take_command;
 wire [3:0] command_level;wire command_input_ready;
 assign i0306_ready=rst_n&&!flush_valid&&command_input_ready;
 m06_fifo #(410,8) commands(clk,rst_n,flush_valid,i0306_valid&&rst_n&&!flush_valid,command_input_ready,i0306_payload,
  command_valid,take_command,queued_command,command_level);
 reg active,cancelled,coeff_ready,upstream_done;reg [7:0] error_status;reg abort_now;
 wire [31:0] epoch=command[175:144],frame=command[79:48],task_id=command[207:176];
 wire [7:0] operation=command[7:0];wire [31:0] total=command[377:346];
 reg [63:0] address[0:23];reg [31:0] txn,mem_length,mem_progress,mem_buf,write_count;
 reg [63:0] mem_addr;reg [15:0] mem_object;reg [255:0] descriptor_head;
 // Small packet and output staging, separate from the main work SRAM.
 reg [7:0] desc_packet[0:255];
 reg [7:0] homo_packet[0:127];
 reg work_we;
 reg [13:0] work_wa;
 reg [127:0] work_d;
 reg [15:0] work_mask;
 reg [3:0] fetch_phase;
 reg fetch_pending;
 reg [2:0] fetch_kind,fetch_slot,pending_kind,pending_slot;
 reg [13:0] fetch_address,pending_address;
 reg [223:0] window_data[0:4];
 reg [13:0] window_address[0:4];
 reg [4:0] window_valid;
 reg [31:0] operand[0:3];
 reg [3:0] numeric_profile;reg [31:0] producer_profile;
 // One memory request at a time: events have no txn field. Never issue the
 // next request until both the successful read event and data EOP retire.
 reg read_eop,read_event;
 wire event_match=i1006e_payload[95:0]=={task_id,frame,epoch}&&
  i1006e_payload[127:96]==mem_object&&i1006e_payload[231:168]==mem_addr;
 wire data_match=i1006d_payload[95:0]=={task_id,frame,epoch}&&i1006d_payload[127:96]==txn;
 reg [4:0] anchor_valid;
 reg [31:0] anchor_epoch[0:4],anchor_count[0:4];reg [3:0] anchor_profile[0:4];
 reg [63:0] anchor_inv[0:4],anchor_h[0:4],anchor_g[0:4],anchor_world[0:4],anchor_pose[0:4];
 reg[7:0]anchor_raw63[0:629];reg[6:0]pose_copy_index;
 integer left_anchor,right_anchor;
 function anchor_matches;
  input integer a,s;
  begin
   anchor_matches=(a==(frame/4+(s==1)))&&anchor_valid[a]&&anchor_epoch[a]==epoch&&anchor_count[a]>=total&&anchor_profile[a]==numeric_profile&&
    anchor_inv[a]==address[12+s]&&anchor_h[a]==address[16+s]&&anchor_g[a]==address[18+s]&&anchor_pose[a]==address[14+s]&&
    (s!=0||anchor_world[a]==address[22]);
  end
 endfunction
 reg [31:0] weights[0:11],distances[0:3],delta_hat[0:125];reg [1:0] nearest[0:11];
 reg [3:0] dims_count[0:5];
 reg [31:0] model_count;reg [31:0] gid_base;reg [4:0] block_count,gslot,group_end;reg [9:0] pid;
 reg [6:0] word_index,bone;reg [2:0] part;reg [1:0] side,lane,selected_lane;
 reg [3:0] start_mask,load_mask,finished_mask,run_mask;
 reg [3:0] program;reg [9:0] load_addr,observe_addr;reg [31:0] load_data[0:3];
 wire [31:0] observed[0:3];wire [3:0] core_busy,core_done,core_error;
 reg [3:0] starts;reg stream_launch;reg [31:0] first_xyz[0:47];reg [31:0] second_xyz[0:47];
 reg [31:0] read_bytes,write_bytes;reg [31:0] raw_received;
 reg [319:0] raw_acc;reg [8:0] raw_bits;wire raw_valid,raw_ready;wire [321:0] raw_payload;
 wire [4:0] raw_level;wire raw_pop=state==RAW_WAIT&&raw_bits<160&&raw_valid;
 m06_fifo #(322,16) raw_fifo(clk,rst_n,!active||cancelled||state==FAILED,
  i0506_valid&&active&&!cancelled,raw_ready,i0506_payload,raw_valid,raw_pop,raw_payload,raw_level);
 // Retire old PRE traffic even after an error has been reported. M10 waits
 // for M05's stream to drain before permitting a new task generation.
 assign i0506_ready=!active||cancelled||state==FAILED||raw_ready;
 assign i0406_ready=active;assign i0506e_ready=active;
 // Stale traffic is drained by identity, including after cancellation. It
 // cannot populate workmem or close a current request.
 assign i1006d_ready=rst_n;assign i1006e_ready=rst_n;
 assign i0610r_valid=state==READ_REQ;
 assign i0610a_valid=state==WRITE_ADDR;
 wire fetch_wait;
 assign i0610w_valid=state==WRITE_DATA&&!fetch_wait;
 assign i0610r_payload={8'd6,mem_length,mem_addr,mem_object,8'd0,txn,task_id,frame,epoch};
 assign i0610a_payload={8'd6,mem_length,mem_addr,mem_object,8'd1,txn,task_id,frame,epoch};
 assign i0605_valid=state==PRE_START&&!cancelled&&coeff_ready;
 // M05 private PRE ABI profile, all other command fields retain identity.
 assign i0605_payload={producer_profile,command[377:346],address[13],command[281:8],8'd4};
 assign i0603_valid=state==DONE||state==FAILED;
 assign i0603_payload={address[3],(state==DONE?total:32'd0),error_status,32'd7,task_id,frame,epoch};
 genvar g;generate for(g=0;g<4;g=g+1)begin:clusters
  m06_cluster core(clk,rst_n&&!cancelled,starts[g],program,load_mask[g],load_addr,load_data[g],observe_addr,observed[g],core_busy[g],core_done[g],core_error[g]);
 end endgenerate
 integer i,j,k,off,number,slot_id,component,index,bid,code,first_id,second_id;
 reg [191:0] bone_record;reg [159:0] raw_record;reg [31:0] temp;reg [15:0] halfword;
 reg [3:0] needed_mask;reg [31:0] best,second;reg [31:0] byte_value;
 // Aligned words returned by a single 1R1W scratchpad are staged only
 // for the current logical step. Indirect operands use the next fetch phase.
 function [7:0] work_byte;
  input integer address_byte;
  integer entry,offset;
  begin
   work_byte=8'bx;
   if(state==DESC)work_byte=desc_packet[address_byte];
   else if(state==WRITE_DATA&&mem_buf==14208)work_byte=homo_packet[address_byte-14208];
   else for(entry=0;entry<5;entry=entry+1)begin
    offset=address_byte-window_address[entry];
    if(window_valid[entry]&&offset>=0&&offset<28)work_byte=window_data[entry][offset*8+:8];
   end
  end
 endfunction
 function work_bit;
  input integer address_byte,bit_index;
  reg [7:0] value;
  begin value=work_byte(address_byte);work_bit=value[bit_index];end
 endfunction
 task work_write;
  input [13:0] byte_address;
  input [127:0] data;
  input [15:0] mask;
  begin work_we<=1;work_wa<=byte_address;work_d<=data;work_mask<=mask;end
 endtask
 function [63:0] u64;
  input integer p;integer q;begin for(q=0;q<8;q=q+1)u64[q*8+:8]=work_byte(p+q);end
 endfunction
 function [31:0] u32;
  input integer p;begin u32={work_byte(p+3),work_byte(p+2),work_byte(p+1),work_byte(p)};end
 endfunction
 function [15:0] u16;
  input integer p;begin u16={work_byte(p+1),work_byte(p)};end
 endfunction
 function [31:0] bone_value;
  input integer b,w;integer q,bitoff;reg [11:0] v;
  begin bitoff=192*b+12*w;for(q=0;q<12;q=q+1)v[q]=work_bit((bitoff+q)/8,(bitoff+q)%8);bone_value=numeric_profile[0]?operand[0]:m06_fixed_float({{52{v[11]}},v},9);end
 endfunction
 task read_range;
  input [15:0] obj;input [63:0] addr;input [31:0] bytes,dest;input [6:0] next_state;
  begin mem_object<=obj;mem_addr<=addr;mem_length<=bytes;mem_progress<=0;mem_buf<=dest;read_eop<=0;read_event<=0;resume_state<=next_state;state<=READ_REQ;txn<=txn+1'b1;end
 endtask
 task write_range;
  input [15:0] obj;input [63:0] addr;input [31:0] bytes,src,count;input [6:0] next_state;
  begin mem_object<=obj;mem_addr<=addr;mem_length<=bytes;mem_progress<=0;mem_buf<=src;write_count<=count;resume_state<=next_state;state<=WRITE_ADDR;txn<=txn+1'b1;end
 endtask
 task run_core;
  input [3:0] op,mask;input [6:0] next_state;
  begin program<=op;start_mask<=mask;core_return<=next_state;state<=CORE_START;finished_mask<=0;run_mask<=mask;stream_launch<=0;end
 endtask
 task fail;
  input [7:0] status;begin abort_now=1;cancelled<=1;if(!cancelled||status==6)error_status<=status;end
 endtask
 localparam FETCH_NONE=0,FETCH_WORK=1,FETCH_HALF=2,FETCH_PROTO=3,FETCH_BONE=4,FETCH_PAIR=5;
 wire fetch_issue=fetch_kind!=FETCH_NONE&&!fetch_pending&&
  (fetch_kind!=FETCH_WORK||!work_we);
 assign fetch_wait=fetch_kind!=FETCH_NONE||fetch_pending;
 wire [223:0] work_q;
 wire [31:0] half_q,proto_q,bone_q;
 wire [12:0] full_write_index=12*pid+word_index;
 wire [11:0] pred_write_index=side*880+bone*16+word_index;
 wire [15:0] full_write_half=m06_to_half(observed[0]);
 wire [31:0] half_write_mask=state==PRED_REL_SAVE?32'hffffffff:
  (full_write_index[0]?32'hffff0000:32'h0000ffff);
 wire [31:0] half_write_data=state==PRED_REL_SAVE?observed[0]:{full_write_half,full_write_half};
 wire [11:0] half_read_index=fetch_kind==FETCH_PAIR?fetch_address[11:0]:fetch_address[12:1];
 wire [11:0] half_write_index=state==PRED_REL_SAVE?pred_write_index:full_write_index[12:1];
 m06_work_sram work_store(
  .clk(clk),.read_enable(rst_n&&fetch_issue&&fetch_kind==FETCH_WORK),.read_address(fetch_address),.read_data(work_q),
  .write_enable(rst_n&&work_we),.write_address(work_wa),.write_mask(work_mask),.write_data(work_d));
 skegs_sram_masked #(.WIDTH(32),.DEPTH(2304),.AW(12)) half_cache_store(
  .clk(clk),.re(rst_n&&fetch_issue&&(fetch_kind==FETCH_HALF||fetch_kind==FETCH_PAIR)),.ra(half_read_index),.q(half_q),
  .we(rst_n&&(state==36||state==PRED_REL_SAVE)),.wa(half_write_index),.d(half_write_data),.wmask(half_write_mask));
 skegs_sram #(.WIDTH(32),.DEPTH(4608),.AW(13)) proto_cache_store(
  .clk(clk),.re(rst_n&&fetch_issue&&fetch_kind==FETCH_PROTO),.ra(fetch_address[12:0]),.q(proto_q),
  .we(rst_n&&state==36),.wa(full_write_index),.d(observed[0]));
 skegs_sram #(.WIDTH(32),.DEPTH(880),.AW(10)) bone_cache_store(
  .clk(clk),.re(rst_n&&fetch_issue&&fetch_kind==FETCH_BONE),.ra(fetch_address[9:0]),.q(bone_q),
  .we(rst_n&&state==83),.wa({bone[5:0],word_index[3:0]}),.d(observed[0]));

 integer fetch_lane_index,fetch_record,fetch_bone_index,fetch_part_index;
 always @*begin
  fetch_kind=FETCH_NONE;fetch_address=0;fetch_slot=fetch_phase[2:0];
  fetch_lane_index=(gslot/4)*4+fetch_phase[1:0];
  fetch_record=9000+32*fetch_lane_index;
  fetch_bone_index=0;fetch_part_index=0;
  case(state)
   PROTO_FILL:if(fetch_phase==0)begin fetch_kind=FETCH_WORK;fetch_address=1536+12*pid;end
    else if(fetch_phase==1&&word_index<48)begin
     fetch_bone_index=work_byte(1536+12*pid+word_index/12);
     fetch_kind=numeric_profile[0]?FETCH_BONE:FETCH_WORK;
     fetch_address=numeric_profile[0]?16*fetch_bone_index+word_index%12:
      (192*fetch_bone_index+12*(word_index%12))/8;
     if(numeric_profile[0])fetch_slot=0;
    end
   DIST_FILL:if(word_index<63)begin
    if(fetch_phase==0)begin fetch_kind=FETCH_WORK;fetch_address=9472+(part*63+word_index)/8;end
    if(fetch_phase==1)begin fetch_kind=FETCH_WORK;fetch_address=6200+2*word_index;end
   end else if(fetch_phase<4)begin
    fetch_kind=FETCH_WORK;fetch_address=6400+2*((part*4+fetch_phase)*63+word_index-63);
   end
   RAW_WAIT:if(raw_bits>=160)begin
    if(fetch_phase==0)begin fetch_kind=FETCH_WORK;fetch_address=9600+gslot*14+12;end
    if(fetch_phase==1)begin fetch_kind=FETCH_WORK;fetch_address=9520+gslot;end
   end
   FULL_FILL:if(word_index>=14&&word_index<32)begin
    if(fetch_phase==0)begin fetch_kind=FETCH_WORK;fetch_address=9600+gslot*14;end
    if(fetch_phase==1&&word_index>=20)begin
     fetch_kind=numeric_profile[2]?FETCH_PROTO:FETCH_HALF;
     fetch_address=12*u16(9600+gslot*14+12)+word_index-20;fetch_slot=0;
    end
   end
   GAMMA_FILL:if(fetch_phase==0)begin fetch_kind=FETCH_WORK;fetch_address=9520+gslot/4*4;end
    else if(fetch_phase<=4&&word_index<72)begin
     fetch_lane_index=gslot/4*4+fetch_phase-1;
     fetch_part_index=work_byte(9520+fetch_lane_index);
     fetch_kind=FETCH_WORK;
     fetch_address=fetch_lane_index<block_count?
      10000+36*block_count*nearest[2*fetch_part_index+word_index/36]+36*fetch_lane_index+word_index%36:14'd0;
    end
   82:if(fetch_phase==0)begin fetch_kind=FETCH_WORK;fetch_address=bone*24;end
   INV_FILL,PRED_REL_FILL:if(fetch_phase==0)begin
    if(state==PRED_REL_FILL&&word_index>=16)begin
     fetch_kind=FETCH_WORK;fetch_address=1536+side*1792+32*bone+2*(word_index-16);
    end else begin
     fetch_kind=numeric_profile[0]?FETCH_BONE:FETCH_WORK;
     fetch_address=numeric_profile[0]?16*bone+word_index:(192*bone+12*word_index)/8;
    end
   end
   79:if(fetch_phase==0)begin fetch_kind=FETCH_HALF;fetch_address=full_write_index;end
   PRED_DELTA_FILL:if(fetch_phase==0)begin
    fetch_kind=FETCH_WORK;fetch_address=(word_index<3?6200:6400+side*200)+6*bone+2*(word_index%3);
   end
   PRED_Q_FILL:if(fetch_phase==0)begin
    fetch_kind=FETCH_WORK;
    fetch_address=word_index<3?7400+side*252+bone*12+word_index*4:
     (word_index<6?6800+bone*12+(word_index-3)*4:7052);
   end
   PRED_FILL:if(fetch_phase<4)begin
    fetch_kind=FETCH_WORK;
    if(word_index<24)fetch_address=fetch_record;
    else if(word_index<27)fetch_address=9600+8*fetch_lane_index+2*(word_index-24);
    else if(word_index<40)fetch_address=fetch_record+4-(word_index==27?2:0);
    else fetch_address=10000+72*fetch_lane_index+2*(word_index-40);
   end else if(fetch_phase<8&&word_index<24)begin
    fetch_bone_index=work_byte(fetch_record+(word_index<12?0:1));
    fetch_kind=FETCH_PAIR;fetch_slot={1'b0,fetch_phase[1:0]};
    fetch_address=fetch_lane_index<block_count?side*880+16*fetch_bone_index+word_index%12:14'd0;
   end
   PRED_FUSE_FILL:if(fetch_phase==0&&word_index>=6&&word_index<12)begin
    fetch_kind=FETCH_WORK;fetch_address=7056+4*(word_index-6);
   end
   POSE_CAPTURE:if(fetch_phase==0)begin fetch_kind=FETCH_WORK;fetch_address=6200+pose_copy_index;end
   WRITE_DATA:if(fetch_phase==0&&mem_buf!=14208)begin fetch_kind=FETCH_WORK;fetch_address=mem_buf+mem_progress;end
  endcase
 end
 always @(posedge clk)begin
  if(!rst_n)begin fetch_phase<=0;fetch_pending<=0;window_valid<=0;end
  else if(fetch_pending)begin
   fetch_pending<=0;fetch_phase<=fetch_phase+1'b1;
   case(pending_kind)
    FETCH_WORK:begin
     window_valid[pending_slot]<=1;window_data[pending_slot]<=work_q;window_address[pending_slot]<=pending_address;
    end
    FETCH_HALF:operand[pending_slot]<=pending_address[0]?{16'd0,half_q[31:16]}:{16'd0,half_q[15:0]};
    FETCH_PAIR:operand[pending_slot]<=half_q;
    FETCH_PROTO:operand[pending_slot]<=proto_q;
    FETCH_BONE:operand[pending_slot]<=bone_q;
   endcase
  end else if(fetch_issue)begin
   fetch_pending<=1;pending_kind<=fetch_kind;pending_slot<=fetch_slot;pending_address<=fetch_address;
  end else if(!fetch_wait&&(state!=WRITE_DATA||i0610w_ready))begin
   fetch_phase<=0;window_valid<=0;
  end
 end
 integer i_c,j_c,k_c,slot_id_c,component_c,index_c,bid_c,code_c,number_c;reg [15:0] halfword_c;reg [31:0] temp_c;reg [159:0] raw_record_c;reg [191:0] bone_record_c;
 always @*begin
  take_command=state==IDLE&&command_valid&&!flush_valid;
  starts=state==CORE_START?start_mask:4'b0;
  load_mask=0;load_addr=word_index;observe_addr=900+word_index;
  for(i_c=0;i_c<4;i_c=i_c+1)load_data[i_c]=0;
  slot_id_c=gslot/4*4;component_c=word_index;bone_record_c=0;raw_record_c=raw_acc[159:0];halfword_c=0;temp_c=0;bid_c=0;index_c=0;code_c=0;j_c=0;k_c=0;
  needed_mask=0;for(i_c=0;i_c<4;i_c=i_c+1)if(slot_id_c+i_c<block_count)needed_mask[i_c]=1;
  case(state)
   PROTO_FILL:begin
    load_mask=1;
    if(word_index<48)begin k_c=word_index/12;j_c=word_index%12;bid_c=work_byte(1536+pid*12+k_c);load_data[0]=bone_value(bid_c,j_c);end
    else load_data[0]=m06_fixed_float({48'b0,u16(1536+pid*12+4+2*(word_index-48))},15);
   end
   DIST_FILL:begin
    load_mask=15;
    for(i_c=0;i_c<4;i_c=i_c+1)begin
     if(word_index<63)load_data[i_c]=work_bit(9472+(part*63+word_index)/8,(part*63+word_index)%8)?m06_half(u16(6200+2*word_index)):0;
     else begin load_addr=64+word_index-63;load_data[i_c]=m06_half(u16(6400+2*((part*4+i_c)*63+word_index-63)));end
    end
   end
   BLEND_FILL:begin load_mask=1;load_data[0]=distances[nearest[2*part+word_index]];end
   FULL_FILL:begin
    load_mask=1<<gslot[1:0];
    if(word_index<14)load_data[gslot[1:0]]=numeric_profile[1]?m06_raw_r3_decode(raw_record_c,word_index):m06_raw_decode(raw_record_c,word_index);
    else if(word_index<20)load_data[gslot[1:0]]=m06_half(u16(9600+gslot*14+2*(word_index-14)));
    else if(word_index<32)load_data[gslot[1:0]]=numeric_profile[2]?operand[0]:m06_half(operand[0][15:0]);
    else load_data[gslot[1:0]]={30'd0,raw_record_c[121:120]};
   end
   GAMMA_FILL:begin
    load_mask=needed_mask;
    for(i_c=0;i_c<4;i_c=i_c+1)begin
     index_c=work_byte(9520+slot_id_c+i_c);
     if(word_index<72)begin
      code_c=work_byte(10000+36*block_count*nearest[2*index_c+(word_index/36)]+36*(slot_id_c+i_c)+word_index%36);
      load_data[i_c]=(word_index%36)/3<dims_count[index_c]?m06_fixed_float({{56{code_c[7]}},code_c[7:0]},0):32'd0;
     end else load_data[i_c]=weights[2*index_c+word_index-72];
    end
   end
   82:begin
    load_mask=1;
    for(j_c=0;j_c<24;j_c=j_c+1)bone_record_c[8*j_c+:8]=work_byte(bone*24+j_c);
    if(word_index<4)begin
     index_c=bone_record_c[73:72];component_c=word_index-(word_index>index_c);
     temp_c=(bone_record_c>>(24*component_c))&32'hffffff;
     load_data[0]=word_index==index_c?0:m06_fixed_float({{40{temp_c[23]}},temp_c[23:0]},22);
    end else if(word_index<7)load_data[0]=m06_finite_decode((bone_record_c>>(74+23*(word_index-4)))&32'h7fffff,23,6,31);
    else if(word_index<10)load_data[0]=m06_finite_decode((bone_record_c>>(143+16*(word_index-7)))&32'hffff,16,7,63);
    else load_data[0]={30'd0,bone_record_c[73:72]};
   end
   INV_FILL:begin load_mask=1;load_data[0]=bone_value(bone,word_index);end
   PRED_REL_FILL:begin
    load_mask=1;
    if(word_index<16)load_data[0]=bone_value(bone,word_index);
    else load_data[0]=numeric_profile[3]&&word_index>=28&&word_index<31?m06_bf16(u16(1536+side*1792+32*bone+2*(word_index-16))):m06_half(u16(1536+side*1792+32*bone+2*(word_index-16)));
   end
   PRED_DELTA_FILL:begin load_mask=1;load_data[0]=m06_half(u16((word_index<3?6200:6400+side*200)+6*bone+2*(word_index%3)));end
   PRED_Q_FILL:begin
    load_mask=1;
    if(word_index<3)load_data[0]=u32(7400+side*252+bone*12+word_index*4);
    else if(word_index<6)load_data[0]=u32(6800+bone*12+(word_index-3)*4);
    else load_data[0]=u32(7052);
   end
   PRED_FILL:begin
    load_mask=needed_mask;
    for(i_c=0;i_c<4;i_c=i_c+1)begin
     index_c=9000+32*(slot_id_c+i_c);
     if(word_index<24)begin
      bid_c=work_byte(index_c+(word_index<12?0:1));component_c=word_index%12;
      load_data[i_c]=operand[i_c];
     end else if(word_index<27)load_data[i_c]=m06_half(u16(9600+8*(slot_id_c+i_c)+2*(word_index-24)));
     else if(word_index==27)load_data[i_c]=work_byte(index_c+2)!=0?m06_half(u16(index_c+4)):32'h3f800000;
     else if(word_index<40)begin
      component_c=word_index-28;code_c=u16(index_c+8+component_c*2);
      load_data[i_c]=work_bit(index_c+6+component_c/8,component_c%8)?delta_hat[side*63+code_c]:0;
     end else load_data[i_c]=m06_half(u16(10000+72*(slot_id_c+i_c)+2*(word_index-40)));
    end
   end
   PRED_FUSE_FILL:begin
    load_mask=needed_mask;
    for(i_c=0;i_c<4;i_c=i_c+1)begin
     if(word_index<3)load_data[i_c]=first_xyz[3*(slot_id_c+i_c)+word_index];
     else if(word_index<6)load_data[i_c]=operation==2?32'd0:second_xyz[3*(slot_id_c+i_c)+word_index-3];
     else if(word_index<9)load_data[i_c]=u32(7056+4*(word_index-6));
     else if(word_index<12)load_data[i_c]=u32(7068+4*(word_index-9));
     else if(word_index==12)load_data[i_c]=m06_fixed_float({61'd0,command[276:274]},2);
     else load_data[i_c]=m06_fixed_float({61'd0,command[279:277]},2);
    end
   end
  endcase
  if(fetch_wait)load_mask=0;
  if(state==PRED_FUSE_SAVE&&word_index>=3)observe_addr=930+word_index-3;
  i0610w_payload=0;i0610w_payload[31:0]=epoch;i0610w_payload[63:32]=frame;i0610w_payload[95:64]=task_id;
  i0610w_payload[127:96]=txn;i0610w_payload[143:128]=mem_object;i0610w_payload[175:144]=mem_progress*8;
  number_c=mem_length-mem_progress;if(number_c>16)number_c=16;
  i0610w_payload[183:176]=number_c*8;i0610w_payload[184]=mem_progress==0;i0610w_payload[185]=mem_progress+number_c==mem_length;
  for(i_c=0;i_c<16;i_c=i_c+1)if(i_c<number_c)i0610w_payload[194+8*i_c+:8]=work_byte(mem_buf+mem_progress+i_c);
 end
 always @(posedge clk)begin
  if(!rst_n)begin work_we<=0;state<=IDLE;active<=0;cancelled<=0;abort_now=0;flush_ack<=0;error_status<=0;txn<=0;raw_bits<=0;raw_acc<=0;finished_mask<=0;coeff_ready<=0;upstream_done<=0;read_eop<=0;read_event<=0;anchor_valid<=0;end
  else begin
   abort_now=0;work_we<=0;
   flush_ack<=0;
   if(flush_valid)anchor_valid<=0;
   if(active)begin
    if(i0406_valid&&i0406_ready)begin
     if(i0406_payload[95:0]!={task_id,frame,epoch}||i0406_payload[127:96]!=3||i0406_payload[167:136]!=300||i0406_payload[135:128]!=0)fail(i0406_payload[135:128]==0?8'd2:i0406_payload[135:128]);
     else coeff_ready<=1;
    end
    if(i0506e_valid&&i0506e_ready)begin
     if(i0506e_payload[95:0]!={task_id,frame,epoch}||i0506e_payload[127:96]!=6||i0506e_payload[135:128]!=0||i0506e_payload[167:136]!=total)fail(i0506e_payload[135:128]==0?8'd2:i0506e_payload[135:128]);
     else upstream_done<=1;
    end
    if(flush_valid&&epoch!=flush_epoch)fail(6);
   end else if(flush_valid)flush_ack<=1;
   finished_mask<=finished_mask|core_done;
   if(!fetch_wait)case(state)
    IDLE:if(take_command)begin
     command<=queued_command;active<=1;cancelled<=0;error_status<=0;coeff_ready<=0;upstream_done<=0;raw_received<=0;raw_bits<=0;raw_acc<=0;read_bytes<=0;write_bytes<=0;
     mem_addr<=queued_command[345:282];mem_object<=12;mem_length<=256;mem_progress<=0;mem_buf<=0;read_eop<=0;read_event<=0;resume_state<=DESC;state<=READ_REQ;txn<=txn+1'b1;
    end
    DESC:begin
     for(i=0;i<24;i=i+1)address[i]<=u64(64+8*i);model_count<=u32(8);numeric_profile<=u32(40);producer_profile<=u32(16);
     if(u32(0)!=32'h4436304d||u32(4)!=1||total>u32(8)||u32(12)!=384||u32(16)!=(u32(40)&2?32'h4d350203:32'h4d350201)||u32(40)>15||(!ENABLE_EXPERIMENTAL&&u32(40)!=0)||u32(20)!=32'h0104060a||u32(24)!=epoch||u32(28)!=frame||u32(32)!=task_id||operation>2||total>20000)begin fail(2);state<=FAILED;end
     else if((operation==1&&(command[281:280]!=3||command[276:274]==0||command[279:277]==0||{1'b0,command[276:274]}+{1'b0,command[279:277]}!=4))||
      (operation==2&&(command[281:280]!=1||command[276:274]!=4||command[279:277]!=0)))begin fail(2);state<=FAILED;end
     else if(total==0)state<=DONE;
     else state<=86;
    end
    86:begin
     if(operation==0)begin
      // Until a replacement FULL commits, no PRED may consume its slot.
      // Other address lifetime/alias protection remains M10's responsibility.
      if(frame[1:0]!=0||frame>16)begin fail(2);state<=FAILED;end
      else begin anchor_valid[frame/4]<=0;state<=LOAD_BONES;end
     end else begin
      left_anchor=-1;right_anchor=-1;
      for(i=0;i<5;i=i+1)begin if(anchor_matches(i,0))left_anchor=i;if(anchor_matches(i,1))right_anchor=i;end
      if(!ALLOW_EXTERNAL_ANCHORS&&(left_anchor<0||(operation==1&&right_anchor<0)))begin fail(2);state<=FAILED;end
      else state<=LOAD_BONES;
     end
    end
    LOAD_BONES:read_range(5,address[0],1320,0,85);
    85:begin bone<=0;word_index<=0;if(numeric_profile[0])state<=82;else state<=operation==0?LOAD_PROTO:PRED_PREP;end
    82:if(word_index==10)begin word_index<=0;run_core(12,1,83);end else word_index<=word_index+1'b1;
    83:begin
     if(word_index==15)begin word_index<=0;if(bone==54)state<=operation==0?LOAD_PROTO:PRED_PREP;else begin bone<=bone+1'b1;state<=82;end end
     else word_index<=word_index+1'b1;
    end
    LOAD_PROTO:read_range(11,address[1],4608,1536,PROTO_SAVE);
    PROTO_SAVE:begin pid<=0;word_index<=0;state<=PROTO_FILL;end
    PROTO_FILL:begin
     if(word_index==0)begin
      if(work_byte(1536+12*pid)>=55||work_byte(1537+12*pid)>=55||work_byte(1538+12*pid)>=55||work_byte(1539+12*pid)>=55||
       {2'b0,u16(1540+12*pid)}+{2'b0,u16(1542+12*pid)}+{2'b0,u16(1544+12*pid)}+{2'b0,u16(1546+12*pid)}!=18'd32768)fail(1);
     end
     if(word_index==51)begin word_index<=0;run_core(1,1,7'd36);end else word_index<=word_index+1'b1;
    end
    36:begin
     if(word_index==11)begin word_index<=0;if(pid==383)state<=POSE_READ;else begin pid<=pid+1'b1;state<=PROTO_FILL;end end
     else word_index<=word_index+1'b1;
    end
    POSE_READ:read_range(1,address[7]+6,126,6200,CENTER_READ);
    CENTER_READ:read_range(12,address[8],3024,6400,MASK_READ);
    MASK_READ:read_range(12,address[9],48,9472,7'd37);
    37:begin part<=0;word_index<=0;state<=DIST_FILL;end
    DIST_FILL:begin
     if(word_index==0)dims_count[part]<=work_bit(9472+(part*63)/8,(part*63)%8)?1:0;
     else if(word_index<63&&work_bit(9472+(part*63+word_index)/8,(part*63+word_index)%8))begin
      if(dims_count[part]==12)fail(1);else dims_count[part]<=dims_count[part]+1'b1;
     end
     if(word_index==125)begin word_index<=0;run_core(8,15,DIST_SAVE);end else word_index<=word_index+1'b1;
    end
    DIST_SAVE:begin
     for(i=0;i<4;i=i+1)distances[i]<=observed[i];
     first_id=0;second_id=1;
     if(m06_lt(observed[1],observed[0]))begin first_id=1;second_id=0;end
     for(i=2;i<4;i=i+1)begin
      if(m06_lt(observed[i],observed[first_id]))begin second_id=first_id;first_id=i;end
      else if(m06_lt(observed[i],observed[second_id]))second_id=i;
     end
     nearest[2*part]<=first_id;nearest[2*part+1]<=second_id;word_index<=0;state<=BLEND_FILL;
    end
    BLEND_FILL:if(word_index==1)begin word_index<=0;run_core(9,1,BLEND_SAVE);end else word_index<=1;
    BLEND_SAVE:begin
     weights[2*part+word_index]<=observed[0];
     if(word_index==1)begin word_index<=0;if(part==5)state<=PRE_START;else begin part<=part+1'b1;state<=DIST_FILL;end end else word_index<=1;
    end
    PRE_START:if(i0605_valid&&i0605_ready)begin gid_base<=0;state<=BLOCK;end
    BLOCK:begin block_count<=total-gid_base>16?16:total-gid_base;state<=STATIC_READ;end
    STATIC_READ:read_range(12,address[2]+gid_base*14,block_count*14,9600,PART_READ);
    PART_READ:read_range(12,address[10]+gid_base,block_count,9520,BANK_READ);
    BANK_READ:begin side<=0;state<=7'd38;end
    38:read_range(12,address[11]+side*model_count*36+gid_base*36,block_count*36,10000+side*block_count*36,7'd39);
    39:if(side==3)begin gslot<=0;word_index<=0;state<=RAW_WAIT;end else begin side<=side+1'b1;state<=38;end
    RAW_WAIT:begin
     if(raw_bits>=160)begin
      if(u16(9600+gslot*14+12)>=384||work_byte(9520+gslot)>=6)fail(1);
      word_index<=0;state<=FULL_FILL;
     end else if(raw_pop)begin
      if(raw_payload[95:0]!={task_id,frame,epoch}||raw_payload[143:128]!=6||raw_payload[175:144]!=raw_received||
       raw_payload[183:176]>128||raw_payload[193:186]!=0||((raw_payload[321:194]>>raw_payload[183:176])!=0)||raw_payload[184]!=(raw_received==0)||
       raw_payload[185]!=(raw_received+raw_payload[183:176]==total*160))fail(2);
      raw_acc<=raw_acc|({192'b0,raw_payload[321:194]}<<raw_bits);raw_bits<=raw_bits+raw_payload[183:176];raw_received<=raw_received+raw_payload[183:176];
     end
    end
    FULL_FILL:if(word_index==32)begin
     program<=numeric_profile[1]?11:0;start_mask<=4'b1<<gslot[1:0];stream_launch<=1;finished_mask<=finished_mask&~(4'b1<<gslot[1:0]);state<=CORE_START;word_index<=0;
     raw_acc<=raw_acc>>160;raw_bits<=raw_bits-160;
    end else word_index<=word_index+1'b1;
    45:begin
     if(gslot[1:0]==3||gslot+1==block_count)begin word_index<=0;selected_lane<=0;run_mask<=needed_mask;core_return<=WORLD_SAVE;state<=CORE_WAIT;end
     else begin gslot<=gslot+1'b1;state<=RAW_WAIT;end
    end
    WORLD_SAVE:begin
     slot_id=(gslot/4)*4+selected_lane;
     halfword=m06_to_half(observed[selected_lane]);
     if(halfword[14:10]==31)fail(3);
     work_write(12544+26*slot_id+2*word_index,{112'd0,halfword},16'h0003);
     if(word_index<3)begin homo_packet[8*slot_id+2*word_index]<=halfword[7:0];homo_packet[1+8*slot_id+2*word_index]<=halfword[15:8];end
     if(word_index==12)begin
      homo_packet[6+8*slot_id]<=0;homo_packet[7+8*slot_id]<=8'h3c;word_index<=0;
      if(selected_lane==3||slot_id+1==block_count)state<=GAMMA_FILL;else selected_lane<=selected_lane+1'b1;
     end else word_index<=word_index+1'b1;
    end
    GAMMA_FILL:if(word_index==73)begin word_index<=0;run_core(2,needed_mask,GAMMA_SAVE);selected_lane<=0;end else word_index<=word_index+1'b1;
    GAMMA_SAVE:begin
     slot_id=gslot/4*4+selected_lane;halfword=m06_to_half(observed[selected_lane]);if(halfword[14:10]==31)fail(3);
     work_write(13000+72*slot_id+2*word_index,{112'd0,halfword},16'h0003);
     if(word_index==35)begin
      word_index<=0;
      if(selected_lane==3||slot_id+1==block_count)begin
       if(gslot+1==block_count)state<=WORLD_WRITE;else begin gslot<=gslot+1'b1;state<=RAW_WAIT;end
      end else selected_lane<=selected_lane+1'b1;
     end else word_index<=word_index+1'b1;
    end
    WORLD_WRITE:write_range(7,address[3]+gid_base*26,block_count*26,12544,block_count,GAMMA_WRITE);
    GAMMA_WRITE:write_range(12,address[4]+gid_base*72,block_count*72,13000,block_count,HOMO_WRITE);
    HOMO_WRITE:write_range(12,address[6]+gid_base*8,block_count*8,14208,block_count,BLOCK_NEXT);
    BLOCK_NEXT:if(gid_base+block_count==total)begin bone<=0;word_index<=0;state<=INV_FILL;end else begin gid_base<=gid_base+block_count;state<=BLOCK;end
    INV_FILL:if(word_index==15)begin word_index<=0;run_core(3,1,INV_SAVE);end else word_index<=word_index+1'b1;
    INV_SAVE:begin
     halfword=numeric_profile[3]&&word_index>=12&&word_index<15?m06_to_bf16(observed[0]):m06_to_half(observed[0]);if(observed[0][30:23]==255)fail(3);
     work_write(14400+2*word_index,{112'd0,halfword},16'h0003);
     if(word_index==15)begin word_index<=0;state<=INV_WRITE;end else word_index<=word_index+1'b1;
    end
    INV_WRITE:write_range(12,address[5]+bone*32,32,14400,1,7'd46);
    46:if(bone==54)begin pid<=0;word_index<=0;state<=79;end else begin bone<=bone+1'b1;state<=INV_FILL;end
    79:begin
     halfword=operand[0][15:0];work_write(14400+2*word_index,{112'd0,halfword},16'h0003);
     if(word_index==11)begin word_index<=0;state<=80;end else word_index<=word_index+1'b1;
    end
    80:write_range(11,address[12]+pid*24,24,14400,1,7'd81);
    81:if(pid==383)state<=FINAL_WAIT;else begin pid<=pid+1'b1;state<=79;end
    PRED_PREP:begin side<=0;state<=PRED_INV_READ;end
    PRED_INV_READ:read_range(12,address[12+side],1760,1536+side*1792,7'd72);
    72:begin bone<=0;word_index<=0;state<=PRED_REL_FILL;end
    PRED_REL_FILL:if(word_index==31)begin word_index<=0;run_core(6,1,PRED_REL_SAVE);end else word_index<=word_index+1'b1;
    PRED_REL_SAVE:begin
     if(word_index==15)begin
      word_index<=0;
      if(bone==54)begin if(side==0&&operation==1)begin side<=1;state<=PRED_INV_READ;end else state<=PRED_POSE_READ;end
      else begin bone<=bone+1'b1;state<=PRED_REL_FILL;end
     end else word_index<=word_index+1'b1;
    end
    PRED_POSE_READ:read_range(1,address[7]+6,126,6200,7'd73);
    73:begin side<=0;state<=7'd74;end
    74:begin
     if(ALLOW_EXTERNAL_ANCHORS!=0)read_range(1,address[14+side]+6,126,6400+side*200,7'd75);
     else begin
      // One byte per cycle: do not infer126 independent workmem write ports.
      pose_copy_index<=0;state<=POSE_RESTORE;
     end
    end
    75:if(side==0&&operation==1)begin side<=1;state<=74;end else read_range(12,address[21],280,6800,7'd76);
    76:begin side<=0;bone<=0;word_index<=0;state<=PRED_DELTA_FILL;end
    PRED_DELTA_FILL:if(word_index==5)begin word_index<=0;run_core(4,1,PRED_DELTA_SAVE);end else word_index<=word_index+1'b1;
    PRED_DELTA_SAVE:begin
     work_write(7400+side*252+bone*12+word_index*4,{96'd0,observed[0]},16'h000f);
     if(word_index==2)begin word_index<=0;state<=PRED_Q_FILL;end else word_index<=word_index+1'b1;
    end
    PRED_Q_FILL:begin
     if(word_index>=3&&word_index<6&&(u32(6800+bone*12+4*(word_index-3))==0||work_bit(6803+bone*12+4*(word_index-3),7)))fail(1);
     if(word_index==6)begin word_index<=0;run_core(10,1,PRED_Q_SAVE);end else word_index<=word_index+1'b1;
    end
    PRED_Q_SAVE:begin
     delta_hat[side*63+bone*3+word_index]<=observed[0];
     if(word_index==2)begin
      word_index<=0;
      if(bone==20)begin
       if(side==0&&operation==1)begin side<=1;bone<=0;state<=PRED_DELTA_FILL;end
       else begin gid_base<=0;state<=PRED_BLOCK;end
      end else begin bone<=bone+1'b1;state<=PRED_DELTA_FILL;end
     end else word_index<=word_index+1'b1;
    end
    PRED_BLOCK:begin block_count<=total-gid_base>16?16:total-gid_base;state<=PRED_STATIC;end
    PRED_STATIC:read_range(12,address[20]+gid_base*32,block_count*32,9000,PRED_LEFT_ATTR);
    PRED_LEFT_ATTR:begin side<=0;read_range(7,address[22]+gid_base*26,block_count*26,12544,PRED_LEFT_H);end
    PRED_LEFT_H:read_range(12,address[16+side]+gid_base*8,block_count*8,9600,PRED_LEFT_G);
    PRED_LEFT_G:read_range(12,address[18+side]+gid_base*72,block_count*72,10000,7'd77);
    77:begin gslot<=0;word_index<=0;state<=PRED_FILL;end
    PRED_FILL:begin
     for(i=0;i<4;i=i+1)if(needed_mask[i])begin
      if(word_index==0&&(work_byte(9000+32*(gslot/4*4+i))>=55||work_byte(9001+32*(gslot/4*4+i))>=55))fail(1);
      if(word_index>=28&&word_index<40&&u16(9008+32*(gslot/4*4+i)+2*(word_index-28))>=63)fail(1);
     end
     if(word_index==75)begin word_index<=0;selected_lane<=0;run_core(5,needed_mask,PRED_SAVE);end else word_index<=word_index+1'b1;
    end
    PRED_SAVE:begin
     slot_id=gslot/4*4+selected_lane;
     if(side==0)first_xyz[3*slot_id+word_index]<=observed[selected_lane];else second_xyz[3*slot_id+word_index]<=observed[selected_lane];
     if(word_index==2)begin
      word_index<=0;
      if(selected_lane==3||slot_id+1==block_count)begin
       selected_lane<=0;
       if(slot_id+1==block_count)begin
        gslot<=0;
        if(side==0&&operation==1)begin side<=1;state<=PRED_LEFT_H;end else state<=PRED_FUSE_FILL;
       end else begin gslot<=gslot+4;state<=PRED_FILL;end
      end else selected_lane<=selected_lane+1'b1;
     end else word_index<=word_index+1'b1;
    end
    PRED_FUSE_FILL:begin
     if(word_index>=9&&word_index<12&&(u32(7068+4*(word_index-9))==0||work_bit(7071+4*(word_index-9),7)||(u32(7068+4*(word_index-9))&32'h7f800000)==32'h7f800000))fail(1);
     if(word_index==13)begin word_index<=0;selected_lane<=0;run_core(7,needed_mask,PRED_FUSE_SAVE);end else word_index<=word_index+1'b1;
    end
    PRED_FUSE_SAVE:begin
     slot_id=gslot/4*4+selected_lane;
     if(word_index<3)begin
      halfword=m06_to_half(observed[selected_lane]);if(halfword[14:10]==31)fail(3);
      work_write(12544+26*slot_id+2*word_index,{112'd0,halfword},16'h0003);
     end else begin
      temp=m06_quant(observed[selected_lane],0,65535);work_write(13000+6*slot_id+2*(word_index-3),{112'd0,temp[15:0]},16'h0003);
     end
     if(word_index==5)begin
      word_index<=0;
      if(selected_lane==3||slot_id+1==block_count)begin
       selected_lane<=0;if(slot_id+1==block_count)state<=PRED_WRITE;else begin gslot<=gslot+4;state<=PRED_FUSE_FILL;end
      end else selected_lane<=selected_lane+1'b1;
     end else word_index<=word_index+1'b1;
    end
    PRED_WRITE:write_range(7,address[3]+gid_base*26,block_count*26,12544,block_count,PRED_CODE_WRITE);
    PRED_CODE_WRITE:write_range(12,address[23]+gid_base*6,block_count*6,13000,block_count,7'd78);
    78:if(gid_base+block_count==total)state<=DONE;else begin gid_base<=gid_base+block_count;state<=PRED_BLOCK;end
    FINAL_WAIT:if(!abort_now&&!cancelled&&upstream_done&&raw_received==total*160)begin
     pose_copy_index<=0;state<=POSE_CAPTURE;
    end
    POSE_CAPTURE:if(!abort_now&&!cancelled)begin
     anchor_raw63[(frame/4)*126+pose_copy_index]<=work_byte(6200+pose_copy_index);
     if(pose_copy_index==125)begin
      anchor_valid[frame/4]<=1;anchor_epoch[frame/4]<=epoch;anchor_count[frame/4]<=total;anchor_profile[frame/4]<=numeric_profile;
      anchor_inv[frame/4]<=address[5];anchor_h[frame/4]<=address[6];anchor_g[frame/4]<=address[4];anchor_world[frame/4]<=address[3];anchor_pose[frame/4]<=address[7];
      state<=DONE;
     end else pose_copy_index<=pose_copy_index+1'b1;
    end
    POSE_RESTORE:if(!abort_now&&!cancelled)begin
     work_write(6400+side*200+pose_copy_index,{120'd0,anchor_raw63[(frame/4+side)*126+pose_copy_index]},16'h0001);
     if(pose_copy_index==125)state<=75;else pose_copy_index<=pose_copy_index+1'b1;
    end
    CORE_START:state<=stream_launch?7'd45:CORE_WAIT;
    CORE_WAIT:if(((finished_mask|core_done)&run_mask)==run_mask)begin
     if(|(core_error&run_mask))fail(3);state<=core_return;
    end
    READ_REQ:if(i0610r_ready)begin read_bytes<=read_bytes+mem_length;state<=READ_DATA;end
    READ_DATA:begin
     if(i1006d_valid&&data_match&&!read_eop)begin
     number=i1006d_payload[183:176];
     if(i1006d_payload[95:0]!={task_id,frame,epoch}||i1006d_payload[127:96]!=txn||i1006d_payload[143:128]!=mem_object||
      i1006d_payload[175:144]!=mem_progress*8||number>128||number%8!=0||number==0||i1006d_payload[184]!=(mem_progress==0)||
      ((i1006d_payload[321:194]>>number)!=0)||mem_progress+number/8>mem_length||i1006d_payload[185]!=(mem_progress+number/8==mem_length))fail(2);
     if(i1006d_payload[193:186]!=0)fail(5);
     if(!cancelled)begin
      if(mem_buf==0&&mem_length==256&&mem_object==12)begin
       for(i=0;i<16;i=i+1)if(i<number/8&&mem_progress+i<256)
        desc_packet[mem_progress+i]<=i1006d_payload[194+8*i+:8];
      end else work_write(mem_buf+mem_progress,i1006d_payload[321:194],
       number>=128?16'hffff:16'hffff>>(16-number/8));
     end
     mem_progress<=mem_progress+number/8;
     if(i1006d_payload[185])read_eop<=1;
     end
     if(i1006e_valid&&event_match)begin
      read_event<=1;
      if(i1006e_payload[135:128]!=0)begin fail(i1006e_payload[135:128]==6?8'd6:8'd5);state<=FAILED;end
      else if(i1006e_payload[167:136]!=mem_length)begin fail(2);state<=FAILED;end
     end
     if(read_eop&&read_event)state<=cancelled?FAILED:resume_state;
    end
    WRITE_ADDR:if(i0610a_ready)state<=WRITE_DATA;
    WRITE_DATA:if(i0610w_ready)begin
     number=mem_length-mem_progress;if(number>16)number=16;
     mem_progress<=mem_progress+number;
     if(mem_progress+number==mem_length)begin state<=WRITE_ACK;write_bytes<=write_bytes+mem_length;end
    end
    WRITE_ACK:if(i1006e_valid&&event_match)begin
     if(i1006e_payload[167:136]!=mem_length)fail(2);
     if(i1006e_payload[135:128]!=0)fail(5);
     state<=cancelled?FAILED:resume_state;
    end
    DONE,FAILED:if(i0603_ready)begin active<=0;state<=IDLE;if(cancelled&&error_status==6)flush_ack<=1;end
    default:begin fail(2);state<=FAILED;end
   endcase
   // Access/range failures may terminate a write before any W beat is
   // accepted. M10 suppresses further data for the failed request.
   if(state==WRITE_DATA&&i1006e_valid&&event_match)begin
    fail(i1006e_payload[135:128]==6?8'd6:(i1006e_payload[135:128]==0?8'd2:8'd5));state<=FAILED;
   end
   // Cancellation wins over a coincident successful compute or DMA confirmation.
   if(active&&(cancelled||abort_now)&&state!=READ_REQ&&state!=READ_DATA&&state!=WRITE_ADDR&&state!=WRITE_DATA&&state!=WRITE_ACK&&state!=FAILED)state<=FAILED;
   if(flush_valid&&active&&epoch!=flush_epoch)begin cancelled<=1;error_status<=6;end
   if(state==FAILED&&error_status==6)flush_ack<=1;
  end
 end
endmodule

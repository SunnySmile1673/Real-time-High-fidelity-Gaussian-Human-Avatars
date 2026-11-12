// Fixed V7 T3_Q500 production module; see external release documentation.
module m04_geometry_engine(input wire clk,rst_n,start,setup,
 input wire [207:0] world,input wire [399:0] camera,input wire [127:0] limits,input wire [15:0] width,height,gid,
 output reg busy,done,output reg [383:0] screen,output reg [127:0] kernel,output reg numeric_error,encoding_overflow,output reg [127:0] computed_limits,
 output reg [7:0] mul_valid,add_valid,output reg [255:0] mul_a,mul_b,add_a,add_b,
 input wire [255:0] mul_y,add_y);
// IEEE binary32 helpers. Integer datapaths only; round to nearest, ties even.












function automatic [27:0] m04_jam;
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
  m04_jam=v;
 end
endfunction
// Internal activation format: sign/E4/M11, bias 8, always 16 data bits.
// Blocks outside the beneficial finite interval use standard FP16 instead.
function automatic [31:0] m04_act;
 input [15:0] h;integer e,k;reg [23:0] m;
 begin
  e=h[14:11];m={13'b0,h[10:0]};
  if(e==0)begin
   e=120;
   for(k=0;k<11;k=k+1)if(m!=0&&!m[11])begin m=m<<1;e=e-1;end
   m04_act=m==0?{h[15],31'b0}:({h[15],8'b0,m[10:0],12'b0}|(e<<23));
  end else if(e==15)m04_act={h[15],8'hff,h[10:0],12'b0};
  else m04_act={h[15],8'b0,h[10:0],12'b0}|((e+119)<<23);
 end
endfunction
function automatic [15:0] m04_to_act;
 input [31:0] a;reg [31:0] m,v;reg guard,sticky;integer e,n,k;
 begin
  e=a[30:23]-119;m={8'b0,(a[30:23]!=0),a[22:0]};
  n=e>0?12:13-e;v=0;guard=0;sticky=0;
  if(n<32)v=m>>n;
  for(k=0;k<32;k=k+1)begin if(k==n-1)guard=m[k];if(k<n-1)sticky=sticky|m[k];end
  v=v+(guard&&(sticky||v[0]));
  if(e<=0)begin e=0;if(v[11])e=1;end
  else if(v[12])begin v=v>>1;e=e+1;end
  if(a[30:23]==255)m04_to_act={a[31],4'hf,(a[22:0]!=0?11'h400:11'b0)};
  else if(e>=15)m04_to_act={a[31],4'hf,11'b0};
  else m04_to_act={a[31],4'b0,v[10:0]}|(e<<11);
 end
endfunction
function automatic [31:0] m04_pack;
 input s; input integer exponent; input [27:0] sig;
 reg [27:0] v; reg [24:0] rounded; integer e,k,top,n;
 begin
  v=sig; e=exponent;
  if(v[27]) begin v=m04_jam(v,1); e=e+1; end
  // Priority leading-one encoder + one barrel shift, rather than 27 serial shifts.
  top=0;for(k=0;k<27;k=k+1)if(v[k])top=k;
  n=26-top;
  if(n>e-1)n=e-1;
  if(v!=0&&e>1)begin v=v<<n;e=e-n;end
  if(e<1) begin v=m04_jam(v,1-e); e=1; end
  rounded={1'b0,v[26:3]}+(v[2]&&(v[1]||v[0]||v[3]));
  if(rounded[24]) begin rounded=rounded>>1; e=e+1; end
  if(e>=255) m04_pack={s,8'hff,23'b0};
  else if(rounded==0) m04_pack={s,31'b0};
  else if(!rounded[23]) m04_pack={s,8'b0,rounded[22:0]};
  else m04_pack={s,8'b0,rounded[22:0]} | (e<<23);
 end
endfunction
// Signed 16-bit block mantissa, value = signed(h) * 2^(shared_exp-141).
// Shared exponents occupy existing unused metadata bytes, not data words.
function automatic [16:0] m04_bfp_encode;
 input [31:0] a;input [7:0] shared_exp;
 integer n,k;reg [31:0] m,v;reg guard,sticky;
 begin
  n=shared_exp-a[30:23]+9;m={8'b0,(a[30:23]!=0),a[22:0]};v=0;guard=0;sticky=0;
  if(n>=0&&n<32)v=m>>n;
  for(k=0;k<32;k=k+1)begin if(k==n-1)guard=m[k];if(k<n-1)sticky=sticky|m[k];end
  v=v+(guard&&(sticky||v[0]));
  m04_bfp_encode={v>32767,(a[31]?(~v[15:0]+16'd1):v[15:0])};
 end
endfunction
function automatic [31:0] m04_bfp_decode;
 input [15:0] h;input [7:0] shared_exp;
 integer k,top,e;reg [15:0] mag;reg [31:0] frac;
 begin
  mag=h[15]?(~h+16'd1):h;top=0;frac=0;
  for(k=0;k<16;k=k+1)if(mag[k])top=k;
  frac={16'b0,mag}<<(23-top);e=shared_exp-14+top;
  m04_bfp_decode=mag==0?{h[15],31'b0}:({h[15],8'b0,frac[22:0]}|(e<<23));
 end
endfunction
function automatic [31:0] m04_half;
 input [15:0] h; integer e,k; reg [23:0] m;
 begin
  e=h[14:10];m={14'b0,h[9:0]};
  if(e==0) begin
   e=113;
   for(k=0;k<10;k=k+1) if(m!=0&&!m[10]) begin m=m<<1;e=e-1;end
   m04_half=m==0?{h[15],31'b0}:({h[15],8'b0,m[9:0],13'b0}|(e<<23));
  end else if(e==31) m04_half={h[15],8'hff,h[9:0],13'b0};
  else m04_half={h[15],8'b0,h[9:0],13'b0}|((e+112)<<23);
 end
endfunction
function automatic [31:0] m04_fixed_float;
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
  m04_fixed_float=mag==0?32'b0:m04_pack(s,top-frac+127,sig);
 end
endfunction
// {overflow, signed Q code[10:0]}; F=5 (coeff) or 8 (score). No silent wrapping.
function automatic [11:0] m04_q11;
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
   m04_q11={1'b1,(a[31]?11'h400:11'h3ff)};
  else m04_q11={1'b0,(a[31]?(~mag[10:0]+11'd1):mag[10:0])};
 end
endfunction

// COEFF-11 finite-only minifloat or signed fixed point. No interface growth.
// The original Q6.5 acceptance-domain check remains active for minifloat.
function automatic [11:0] m04_coeff_encode;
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
  domain=m04_q11(a,5);
  if(1==0)m04_coeff_encode=m04_q11(a,5);
  else m04_coeff_encode={domain[11]||a[30:23]==255||e>=(1<<eb),code};
 end
endfunction

function automatic [31:0] m04_coeff_decode;
 input [10:0] code;
 integer mb,e,k,top;reg [31:0] mag,frac;
 begin
  mb=10-4;e=(code>>mb)&((1<<4)-1);
  mag=code&((1<<mb)-1);frac=0;top=0;
  if(1==0)
   m04_coeff_decode=m04_fixed_float({{53{code[10]}},code},5);
  else if(e!=0)begin
   frac=mag<<(23-mb);m04_coeff_decode={code[10],31'b0}|((e-10+127)<<23)|frac;
  end else if(mag==0)m04_coeff_decode={code[10],31'b0};
  else begin
   for(k=0;k<10;k=k+1)if(mag[k])top=k;
   frac=mag<<(23-top);
   m04_coeff_decode={code[10],8'b0,frac[22:0]}|((1-10-mb+top+127)<<23);
  end
 end
endfunction

function automatic [15:0] m04_to_half;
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
  if(a[30:23]==255)m04_to_half={a[31],5'h1f,(a[22:0]!=0?10'h200:10'b0)};
  else if(e>=31)m04_to_half={a[31],5'h1f,10'b0};
  else m04_to_half={a[31],5'b0,v[9:0]}|(e<<10);
 end
endfunction
function automatic m04_lt;
 input [31:0] a,b;
 begin
  if(a[30:0]==0&&b[30:0]==0)m04_lt=0;
  else if(a[31]!=b[31])m04_lt=a[31];
  else m04_lt=a[31]?(a[30:0]>b[30:0]):(a[30:0]<b[30:0]);
 end
endfunction
function automatic [31:0] m04_max;
 input [31:0] a,b;begin m04_max=m04_lt(a,b)?b:a;end
endfunction
function automatic [31:0] m04_min;
 input [31:0] a,b;begin m04_min=m04_lt(a,b)?a:b;end
endfunction
function automatic [31:0] m04_floor;
 input [31:0] a;integer e;reg [31:0] v;reg remnant;
 begin
  e=a[30:23]-127;v={8'b0,1'b1,a[22:0]};remnant=0;
  if(e<0)begin v=0;remnant=a[30:0]!=0;end
  else if(e<23)begin remnant=(v&((32'd1<<(23-e))-1))!=0;v=v>>(23-e);end
  else if(e<31)v=v<<(e-23);else v=32'h7fffffff;
  m04_floor=a[31]?(~v+1-remnant):v;
 end
endfunction
function automatic [31:0] m04_ceil;
 input [31:0] a;begin m04_ceil=-m04_floor({~a[31],a[30:0]});end
endfunction
// Nonnegative FP32 to ceil(U32), with an explicit overflow bit.
function automatic [32:0] m04_uceil;
 input [31:0] a;integer e;reg [31:0] m,v;reg fractional;
 begin
  e=a[30:23]-127;m={8'b0,1'b1,a[22:0]};v=0;fractional=0;
  if(e<0)v=a[30:0]!=0;
  else if(e<23)begin fractional=(m&((32'd1<<(23-e))-1))!=0;v=(m>>(23-e))+fractional;end
  else if(e<32)v=m<<(e-23);
  m04_uceil={(a[30:23]==255||e>=32||(a[31]&&a[30:0]!=0)),v};
 end
endfunction

// R2 FP23: sign1, exponent8, fraction14; binary32 RNE, including subnormals.
function automatic [22:0] m04_to_fp23;
 input [31:0] a;reg [23:0] rounded;
 begin
  rounded={1'b0,a[31:9]}+(a[8]&&(a[7:0]!=0||a[9]));
  if(a[30:23]==255)m04_to_fp23={a[31],8'hff,(a[22:0]!=0?14'h2000:14'b0)};
  else m04_to_fp23=rounded[22:0];
 end
endfunction
 reg [31:0] r[0:255];reg [9:0] pc;reg iter_start,iter_recip;reg [31:0] iter_a;
 wire iter_busy,iter_done;wire [31:0] iter_y;
 m04_iter it(.clk(clk),.rst_n(rst_n),.start(iter_start),.reciprocal(iter_recip),.a(iter_a),.busy(iter_busy),.done(iter_done),.y(iter_y));
 reg [7:0] logic_valid;reg [63:0] logic_dst;reg [255:0] logic_y;integer k;
 reg [31:0] radius_i;reg [32:0] radius_code;reg signed [31:0] x0,y0,x1,y1;reg valid_point;reg [15:0] encoded;
 reg [31:0] uf,vf,rf;reg [15:0] saved_gid;reg [15:0] saved_width,saved_height;
 always @*begin
  mul_valid=0;add_valid=0;mul_a=0;mul_b=0;add_a=0;add_b=0;
  iter_start=0;iter_recip=0;iter_a=0;logic_valid=0;logic_dst=0;logic_y=0;
  if(busy)case(pc)
   0:begin mul_valid[0]=1;mul_a[0 +: 32]=r[13];mul_b[0 +: 32]=r[0]; mul_valid[1]=1;mul_a[32 +: 32]=r[14];mul_b[32 +: 32]=r[1]; mul_valid[2]=1;mul_a[64 +: 32]=r[15];mul_b[64 +: 32]=r[2]; mul_valid[3]=1;mul_a[96 +: 32]=r[17];mul_b[96 +: 32]=r[0]; mul_valid[4]=1;mul_a[128 +: 32]=r[18];mul_b[128 +: 32]=r[1]; mul_valid[5]=1;mul_a[160 +: 32]=r[19];mul_b[160 +: 32]=r[2]; mul_valid[6]=1;mul_a[192 +: 32]=r[21];mul_b[192 +: 32]=r[0]; mul_valid[7]=1;mul_a[224 +: 32]=r[22];mul_b[224 +: 32]=r[1]; end
   7:begin mul_valid[0]=1;mul_a[0 +: 32]=r[23];mul_b[0 +: 32]=r[2]; mul_valid[1]=1;mul_a[32 +: 32]=r[13];mul_b[32 +: 32]=r[3]; mul_valid[2]=1;mul_a[64 +: 32]=r[14];mul_b[64 +: 32]=r[4]; mul_valid[3]=1;mul_a[96 +: 32]=r[15];mul_b[96 +: 32]=r[5]; mul_valid[4]=1;mul_a[128 +: 32]=r[13];mul_b[128 +: 32]=r[4]; mul_valid[5]=1;mul_a[160 +: 32]=r[14];mul_b[160 +: 32]=r[6]; mul_valid[6]=1;mul_a[192 +: 32]=r[15];mul_b[192 +: 32]=r[7]; mul_valid[7]=1;mul_a[224 +: 32]=r[13];mul_b[224 +: 32]=r[5]; end
   8:begin add_valid[0]=1;add_a[0 +: 32]=r[0];add_b[0 +: 32]=r[1]; add_valid[1]=1;add_a[32 +: 32]=r[26];add_b[32 +: 32]=r[27]; add_valid[2]=1;add_a[64 +: 32]=r[30];add_b[64 +: 32]=r[32]; end
   12:begin add_valid[0]=1;add_a[0 +: 32]=r[0];add_b[0 +: 32]=r[25]; add_valid[1]=1;add_a[32 +: 32]=r[1];add_b[32 +: 32]=r[28]; end
   14:begin mul_valid[0]=1;mul_a[0 +: 32]=r[14];mul_b[0 +: 32]=r[7]; mul_valid[1]=1;mul_a[32 +: 32]=r[15];mul_b[32 +: 32]=r[8]; mul_valid[2]=1;mul_a[64 +: 32]=r[17];mul_b[64 +: 32]=r[3]; mul_valid[3]=1;mul_a[96 +: 32]=r[18];mul_b[96 +: 32]=r[4]; mul_valid[4]=1;mul_a[128 +: 32]=r[19];mul_b[128 +: 32]=r[5]; mul_valid[5]=1;mul_a[160 +: 32]=r[17];mul_b[160 +: 32]=r[4]; mul_valid[6]=1;mul_a[192 +: 32]=r[18];mul_b[192 +: 32]=r[6]; mul_valid[7]=1;mul_a[224 +: 32]=r[19];mul_b[224 +: 32]=r[7]; end
   15:begin add_valid[2]=1;add_a[64 +: 32]=r[2];add_b[64 +: 32]=r[0]; add_valid[3]=1;add_a[96 +: 32]=r[1];add_b[96 +: 32]=r[25]; add_valid[4]=1;add_a[128 +: 32]=r[27];add_b[128 +: 32]=r[28]; end
   16:begin add_valid[0]=1;add_a[0 +: 32]=r[35];add_b[0 +: 32]=r[16]; add_valid[1]=1;add_a[32 +: 32]=r[36];add_b[32 +: 32]=r[20]; end
   19:begin add_valid[0]=1;add_a[0 +: 32]=r[0];add_b[0 +: 32]=r[24]; add_valid[1]=1;add_a[32 +: 32]=r[1];add_b[32 +: 32]=r[26]; add_valid[2]=1;add_a[64 +: 32]=r[2];add_b[64 +: 32]=r[30]; end
   21:begin mul_valid[0]=1;mul_a[0 +: 32]=r[17];mul_b[0 +: 32]=r[5]; mul_valid[1]=1;mul_a[32 +: 32]=r[18];mul_b[32 +: 32]=r[7]; mul_valid[2]=1;mul_a[64 +: 32]=r[19];mul_b[64 +: 32]=r[8]; mul_valid[3]=1;mul_a[96 +: 32]=r[21];mul_b[96 +: 32]=r[3]; mul_valid[4]=1;mul_a[128 +: 32]=r[22];mul_b[128 +: 32]=r[4]; mul_valid[5]=1;mul_a[160 +: 32]=r[23];mul_b[160 +: 32]=r[5]; mul_valid[6]=1;mul_a[192 +: 32]=r[21];mul_b[192 +: 32]=r[4]; mul_valid[7]=1;mul_a[224 +: 32]=r[22];mul_b[224 +: 32]=r[6]; end
   22:begin add_valid[0]=1;add_a[0 +: 32]=r[32];add_b[0 +: 32]=r[0]; add_valid[1]=1;add_a[32 +: 32]=r[2];add_b[32 +: 32]=r[24]; add_valid[2]=1;add_a[64 +: 32]=r[26];add_b[64 +: 32]=r[27]; end
   23:begin logic_valid[0]=1;logic_dst[0 +: 8]=8'd0;logic_y[0 +: 32]=(m04_lt(r[3],32'h3dcccccd)||m04_lt(32'h501502f9,r[3]))?r[41]:r[3]; end
   24:begin iter_start=1;iter_recip=1;iter_a=r[0]; end
   26:begin add_valid[0]=1;add_a[0 +: 32]=r[2];add_b[0 +: 32]=r[1]; add_valid[1]=1;add_a[32 +: 32]=r[24];add_b[32 +: 32]=r[25]; add_valid[2]=1;add_a[64 +: 32]=r[26];add_b[64 +: 32]=r[28]; end
   28:begin mul_valid[0]=1;mul_a[0 +: 32]=r[23];mul_b[0 +: 32]=r[7]; mul_valid[1]=1;mul_a[32 +: 32]=r[21];mul_b[32 +: 32]=r[5]; mul_valid[2]=1;mul_a[64 +: 32]=r[22];mul_b[64 +: 32]=r[7]; mul_valid[3]=1;mul_a[96 +: 32]=r[23];mul_b[96 +: 32]=r[8]; mul_valid[4]=1;mul_a[128 +: 32]=r[4];mul_b[128 +: 32]=r[13]; mul_valid[5]=1;mul_a[160 +: 32]=r[6];mul_b[160 +: 32]=r[14]; mul_valid[7]=1;mul_a[224 +: 32]=r[4];mul_b[224 +: 32]=r[17]; end
   29:begin add_valid[0]=1;add_a[0 +: 32]=r[1];add_b[0 +: 32]=r[2]; add_valid[1]=1;add_a[32 +: 32]=r[25];add_b[32 +: 32]=r[26]; add_valid[2]=1;add_a[64 +: 32]=r[28];add_b[64 +: 32]=r[30]; end
   30:begin mul_valid[6]=1;mul_a[192 +: 32]=r[5];mul_b[192 +: 32]=r[15]; end
   33:begin add_valid[0]=1;add_a[0 +: 32]=r[1];add_b[0 +: 32]=r[24]; add_valid[1]=1;add_a[32 +: 32]=r[2];add_b[32 +: 32]=r[27]; end
   35:begin mul_valid[0]=1;mul_a[0 +: 32]=r[6];mul_b[0 +: 32]=r[18]; mul_valid[1]=1;mul_a[32 +: 32]=r[5];mul_b[32 +: 32]=r[19]; mul_valid[2]=1;mul_a[64 +: 32]=r[4];mul_b[64 +: 32]=r[21]; mul_valid[3]=1;mul_a[96 +: 32]=r[6];mul_b[96 +: 32]=r[22]; mul_valid[4]=1;mul_a[128 +: 32]=r[5];mul_b[128 +: 32]=r[23]; mul_valid[5]=1;mul_a[160 +: 32]=r[7];mul_b[160 +: 32]=r[17]; mul_valid[7]=1;mul_a[224 +: 32]=r[8];mul_b[224 +: 32]=r[18]; end
   36:begin add_valid[0]=1;add_a[0 +: 32]=r[13];add_b[0 +: 32]=r[1]; add_valid[1]=1;add_a[32 +: 32]=r[2];add_b[32 +: 32]=r[14]; add_valid[2]=1;add_a[64 +: 32]=r[24];add_b[64 +: 32]=r[25]; end
   37:begin mul_valid[6]=1;mul_a[192 +: 32]=r[4];mul_b[192 +: 32]=r[19]; end
   40:begin add_valid[0]=1;add_a[0 +: 32]=r[6];add_b[0 +: 32]=r[15]; add_valid[1]=1;add_a[32 +: 32]=r[13];add_b[32 +: 32]=r[1]; end
   42:begin mul_valid[0]=1;mul_a[0 +: 32]=r[7];mul_b[0 +: 32]=r[21]; mul_valid[1]=1;mul_a[32 +: 32]=r[8];mul_b[32 +: 32]=r[22]; mul_valid[2]=1;mul_a[64 +: 32]=r[4];mul_b[64 +: 32]=r[23]; mul_valid[3]=1;mul_a[96 +: 32]=r[5];mul_b[96 +: 32]=r[21]; mul_valid[4]=1;mul_a[128 +: 32]=r[2];mul_b[128 +: 32]=r[22]; end
   43:begin add_valid[0]=1;add_a[0 +: 32]=r[26];add_b[0 +: 32]=r[1]; add_valid[1]=1;add_a[32 +: 32]=r[13];add_b[32 +: 32]=r[14]; add_valid[2]=1;add_a[64 +: 32]=r[17];add_b[64 +: 32]=r[18]; end
   44:begin mul_valid[5]=1;mul_a[160 +: 32]=r[2];mul_b[160 +: 32]=r[23]; end
   47:begin add_valid[0]=1;add_a[0 +: 32]=r[2];add_b[0 +: 32]=r[6]; add_valid[1]=1;add_a[32 +: 32]=r[5];add_b[32 +: 32]=r[15]; add_valid[2]=1;add_a[64 +: 32]=r[7];add_b[64 +: 32]=r[1]; end
   50:begin add_valid[0]=1;add_a[0 +: 32]=r[1];add_b[0 +: 32]=r[2]; add_valid[1]=1;add_a[32 +: 32]=r[6];add_b[32 +: 32]=r[7]; end
   51:begin mul_valid[7]=1;mul_a[224 +: 32]=r[40];mul_b[224 +: 32]=r[8]; end
   54:begin add_valid[0]=1;add_a[0 +: 32]=r[2];add_b[0 +: 32]=r[5]; add_valid[1]=1;add_a[32 +: 32]=r[6];add_b[32 +: 32]=r[1]; end
   58:begin mul_valid[0]=1;mul_a[0 +: 32]=r[16];mul_b[0 +: 32]=r[5]; mul_valid[1]=1;mul_a[32 +: 32]=r[20];mul_b[32 +: 32]=r[5]; mul_valid[4]=1;mul_a[128 +: 32]=r[29];mul_b[128 +: 32]=r[5]; mul_valid[5]=1;mul_a[160 +: 32]=r[33];mul_b[160 +: 32]=r[5]; mul_valid[6]=1;mul_a[192 +: 32]=r[5];mul_b[192 +: 32]=r[5]; mul_valid[7]=1;mul_a[224 +: 32]=r[40];mul_b[224 +: 32]=r[14]; end
   65:begin mul_valid[7]=1;mul_a[224 +: 32]=r[40];mul_b[224 +: 32]=r[1]; end
   66:begin mul_valid[0]=1;mul_a[0 +: 32]=r[29];mul_b[0 +: 32]=r[5]; mul_valid[1]=1;mul_a[32 +: 32]=r[33];mul_b[32 +: 32]=r[7]; logic_valid[0]=1;logic_dst[0 +: 8]=8'd21;logic_y[0 +: 32]=m04_max(r[5],(r[51]^32'h80000000)); logic_valid[1]=1;logic_dst[8 +: 8]=8'd22;logic_y[32 +: 32]=m04_max(r[7],(r[53]^32'h80000000)); mul_valid[4]=1;mul_a[128 +: 32]=r[15];mul_b[128 +: 32]=r[4]; mul_valid[5]=1;mul_a[160 +: 32]=r[15];mul_b[160 +: 32]=r[8]; mul_valid[6]=1;mul_a[192 +: 32]=r[15];mul_b[192 +: 32]=r[13]; end
   67:begin logic_valid[0]=1;logic_dst[0 +: 8]=8'd5;logic_y[0 +: 32]=m04_min(r[21],r[50]); logic_valid[1]=1;logic_dst[8 +: 8]=8'd7;logic_y[32 +: 32]=m04_min(r[22],r[52]); end
   68:begin mul_valid[2]=1;mul_a[64 +: 32]=r[0];mul_b[64 +: 32]=r[5]; mul_valid[3]=1;mul_a[96 +: 32]=r[0];mul_b[96 +: 32]=r[7]; end
   72:begin mul_valid[7]=1;mul_a[224 +: 32]=r[40];mul_b[224 +: 32]=r[4]; end
   73:begin mul_valid[4]=1;mul_a[128 +: 32]=r[17];mul_b[128 +: 32]=r[8]; mul_valid[5]=1;mul_a[160 +: 32]=r[40];mul_b[160 +: 32]=r[8]; mul_valid[6]=1;mul_a[192 +: 32]=r[17];mul_b[192 +: 32]=r[14]; end
   74:begin add_valid[0]=1;add_a[0 +: 32]=r[4];add_b[0 +: 32]=r[31]; add_valid[1]=1;add_a[32 +: 32]=r[5];add_b[32 +: 32]=r[34]; add_valid[2]=1;add_a[64 +: 32]=r[7];add_b[64 +: 32]=r[6]; add_valid[3]=1;add_a[96 +: 32]=r[21];add_b[96 +: 32]=r[19]; add_valid[4]=1;add_a[128 +: 32]=r[22];add_b[128 +: 32]=r[0]; end
   76:begin mul_valid[0]=1;mul_a[0 +: 32]=(r[29]^32'h80000000);mul_b[0 +: 32]=r[0]; mul_valid[1]=1;mul_a[32 +: 32]=(r[33]^32'h80000000);mul_b[32 +: 32]=r[4]; end
   79:begin mul_valid[7]=1;mul_a[224 +: 32]=r[40];mul_b[224 +: 32]=r[13]; end
   80:begin mul_valid[5]=1;mul_a[160 +: 32]=r[17];mul_b[160 +: 32]=r[1]; end
   81:begin add_valid[3]=1;add_a[96 +: 32]=r[8];add_b[96 +: 32]=r[14]; add_valid[4]=1;add_a[128 +: 32]=r[19];add_b[128 +: 32]=r[21]; end
   84:begin mul_valid[0]=1;mul_a[0 +: 32]=r[8];mul_b[0 +: 32]=r[18]; mul_valid[1]=1;mul_a[32 +: 32]=r[14];mul_b[32 +: 32]=r[18]; end
   88:begin add_valid[5]=1;add_a[160 +: 32]=r[8];add_b[160 +: 32]=r[14]; end
   92:begin mul_valid[0]=1;mul_a[0 +: 32]=r[8];mul_b[0 +: 32]=r[13]; mul_valid[1]=1;mul_a[32 +: 32]=r[8];mul_b[32 +: 32]=r[1]; mul_valid[2]=1;mul_a[64 +: 32]=r[8];mul_b[64 +: 32]=r[2]; mul_valid[3]=1;mul_a[96 +: 32]=r[14];mul_b[96 +: 32]=r[13]; mul_valid[4]=1;mul_a[128 +: 32]=r[14];mul_b[128 +: 32]=r[1]; mul_valid[5]=1;mul_a[160 +: 32]=r[14];mul_b[160 +: 32]=r[2]; end
   100:begin add_valid[0]=1;add_a[0 +: 32]=r[5];add_b[0 +: 32]=r[1]; add_valid[1]=1;add_a[32 +: 32]=r[6];add_b[32 +: 32]=r[2]; add_valid[2]=1;add_a[64 +: 32]=r[7];add_b[64 +: 32]=r[13]; add_valid[3]=1;add_a[96 +: 32]=r[19];add_b[96 +: 32]=r[22]; add_valid[4]=1;add_a[128 +: 32]=r[21];add_b[128 +: 32]=r[23]; add_valid[5]=1;add_a[160 +: 32]=r[18];add_b[160 +: 32]=r[24]; end
   104:begin mul_valid[0]=1;mul_a[0 +: 32]=r[1];mul_b[0 +: 32]=r[15]; mul_valid[1]=1;mul_a[32 +: 32]=r[2];mul_b[32 +: 32]=r[40]; mul_valid[2]=1;mul_a[64 +: 32]=r[5];mul_b[64 +: 32]=r[8]; mul_valid[3]=1;mul_a[96 +: 32]=r[1];mul_b[96 +: 32]=r[40]; mul_valid[4]=1;mul_a[128 +: 32]=r[2];mul_b[128 +: 32]=r[17]; mul_valid[5]=1;mul_a[160 +: 32]=r[5];mul_b[160 +: 32]=r[14]; mul_valid[6]=1;mul_a[192 +: 32]=r[6];mul_b[192 +: 32]=r[40]; mul_valid[7]=1;mul_a[224 +: 32]=r[7];mul_b[224 +: 32]=r[17]; end
   111:begin mul_valid[0]=1;mul_a[0 +: 32]=r[13];mul_b[0 +: 32]=r[14]; mul_valid[4]=1;mul_a[128 +: 32]=r[46];mul_b[128 +: 32]=r[10]; mul_valid[5]=1;mul_a[160 +: 32]=r[46];mul_b[160 +: 32]=r[11]; mul_valid[6]=1;mul_a[192 +: 32]=r[46];mul_b[192 +: 32]=r[12]; end
   112:begin add_valid[0]=1;add_a[0 +: 32]=r[1];add_b[0 +: 32]=r[2]; add_valid[1]=1;add_a[32 +: 32]=r[6];add_b[32 +: 32]=r[7]; add_valid[2]=1;add_a[64 +: 32]=r[15];add_b[64 +: 32]=r[17]; end
   116:begin add_valid[0]=1;add_a[0 +: 32]=r[1];add_b[0 +: 32]=r[5]; add_valid[1]=1;add_a[32 +: 32]=r[2];add_b[32 +: 32]=r[8]; end
   119:begin add_valid[1]=1;add_a[32 +: 32]=r[6];add_b[32 +: 32]=r[1]; add_valid[2]=1;add_a[64 +: 32]=r[2];add_b[64 +: 32]=r[42]; add_valid[3]=1;add_a[96 +: 32]=r[5];add_b[96 +: 32]=r[42]; add_valid[4]=1;add_a[128 +: 32]=r[7];add_b[128 +: 32]=r[42]; end
   120:begin add_valid[0]=1;add_a[0 +: 32]=r[8];add_b[0 +: 32]=r[44]; mul_valid[1]=1;mul_a[32 +: 32]=r[10];mul_b[32 +: 32]=r[10]; end
   123:begin add_valid[0]=1;add_a[0 +: 32]=r[1];add_b[0 +: 32]=r[44]; logic_valid[1]=1;logic_dst[8 +: 8]=8'd8;logic_y[32 +: 32]=m04_max(r[40],r[2]); logic_valid[2]=1;logic_dst[16 +: 8]=8'd11;logic_y[64 +: 32]=m04_max(r[40],r[5]); logic_valid[3]=1;logic_dst[24 +: 8]=8'd12;logic_y[96 +: 32]=m04_max(r[40],r[6]); end
   124:begin mul_valid[2]=1;mul_a[64 +: 32]=r[7];mul_b[64 +: 32]=r[42]; end
   127:begin mul_valid[0]=1;mul_a[0 +: 32]=r[7];mul_b[0 +: 32]=r[1]; mul_valid[1]=1;mul_a[32 +: 32]=r[1];mul_b[32 +: 32]=r[42]; add_valid[1]=1;add_a[32 +: 32]=r[7];add_b[32 +: 32]=r[1]; end
   131:begin mul_valid[3]=1;mul_a[96 +: 32]=r[5];mul_b[96 +: 32]=r[42]; end
   135:begin add_valid[0]=1;add_a[0 +: 32]=r[5];add_b[0 +: 32]=(r[2]^32'h80000000); end
   139:begin logic_valid[0]=1;logic_dst[0 +: 8]=8'd14;logic_y[0 +: 32]=m04_lt(32'b0,r[2])?r[2]:r[41]; mul_valid[3]=1;mul_a[96 +: 32]=r[5];mul_b[96 +: 32]=r[5]; end
   140:begin iter_start=1;iter_recip=1;iter_a=r[14]; end
   147:begin add_valid[0]=1;add_a[0 +: 32]=r[14];add_b[0 +: 32]=(r[2]^32'h80000000); end
   151:begin logic_valid[0]=1;logic_dst[0 +: 8]=8'd15;logic_y[0 +: 32]=m04_max(r[45],r[14]); end
   174:begin mul_valid[0]=1;mul_a[0 +: 32]=r[13];mul_b[0 +: 32]=r[14]; mul_valid[1]=1;mul_a[32 +: 32]=(r[10]^32'h80000000);mul_b[32 +: 32]=r[14]; mul_valid[2]=1;mul_a[64 +: 32]=r[6];mul_b[64 +: 32]=r[14]; iter_start=1;iter_recip=0;iter_a=r[15]; end
   208:begin add_valid[0]=1;add_a[0 +: 32]=r[5];add_b[0 +: 32]=r[15]; end
   212:begin logic_valid[0]=1;logic_dst[0 +: 8]=8'd15;logic_y[0 +: 32]=m04_max(r[40],r[5]); end
   213:begin iter_start=1;iter_recip=0;iter_a=r[15]; end
   247:begin mul_valid[0]=1;mul_a[0 +: 32]=r[43];mul_b[0 +: 32]=r[5]; end
   800:begin iter_start=1;iter_recip=1;iter_a=r[29];end
   834:begin iter_start=1;iter_recip=1;iter_a=r[33];end
   868:begin
    mul_valid=3;mul_a[63:0]={r[39],r[38]};mul_b[63:0]={32'h3f000000,32'h3f000000};
    add_valid=3;add_a[63:0]={r[39],r[38]};add_b[63:0]={(r[34]^32'h80000000),(r[31]^32'h80000000)};
   end
   876:begin
    mul_valid=15;mul_a[127:0]={r[34],r[31],r[131],r[130]};
    mul_b[127:0]={r[129],r[128],r[129],r[128]};
   end
   884:begin
    mul_valid=15;mul_a[127:0]={r[133],r[132],r[135],r[134]};
    mul_b[127:0]={r[129],r[128],32'h3e99999a,32'h3e99999a};
   end
   892:begin
    add_valid=15;add_a[127:0]={r[137],r[141],r[136],r[140]};
    add_b[127:0]={r[139],r[139],r[138],r[138]};
   end
   257:begin
    add_valid=8'h0f;add_a[127:0]={vf,uf,vf,uf};
    add_b[127:0]={rf,rf,(rf^32'h80000000),(rf^32'h80000000)};
   end
  default:;endcase
 end
 reg [31:0] edges[0:3];reg [383:0] packed_record;
 always @*begin
  radius_code=m04_uceil(r[5]);radius_i=radius_code[31:0];uf=r[0];vf=r[4];
  rf=m04_fixed_float({32'b0,radius_i},0);
  valid_point=!m04_lt(r[3],32'h3dcccccd)&&!m04_lt(32'h501502f9,r[3])&&m04_lt(32'b0,r[2])&&radius_i!=0;
  valid_point=valid_point&&m04_lt(32'b0,edges[2])&&m04_lt(edges[0],m04_fixed_float({48'b0,saved_width},0))&&m04_lt(32'b0,edges[3])&&m04_lt(edges[1],m04_fixed_float({48'b0,saved_height},0));
  x0=$signed(m04_floor(m04_min(m04_max(edges[0],0),m04_fixed_float({48'b0,saved_width},0))));
  y0=$signed(m04_floor(m04_min(m04_max(edges[1],0),m04_fixed_float({48'b0,saved_height},0))));
  x1=$signed(m04_ceil(m04_min(m04_max(edges[2],0),m04_fixed_float({48'b0,saved_width},0))));
  y1=$signed(m04_ceil(m04_min(m04_max(edges[3],0),m04_fixed_float({48'b0,saved_height},0))));
  x0=x0>>>4;y0=y0>>>4;x1=(x1+15)>>>4;y1=(y1+15)>>>4;
  if(x0<0)x0=0;if(y0<0)y0=0;if(x1<0)x1=0;if(y1<0)y1=0;
  if(x0>((saved_width+15)>>4))x0=(saved_width+15)>>4;
  if(x1>((saved_width+15)>>4))x1=(saved_width+15)>>4;
  if(y0>((saved_height+15)>>4))y0=(saved_height+15)>>4;
  if(y1>((saved_height+15)>>4))y1=(saved_height+15)>>4;
  packed_record=0;packed_record[271:256]=saved_gid;packed_record[272]=valid_point;
  packed_record[95:80]=m04_to_half(r[9]);
  packed_record[96 +: 16]=m04_to_half(r[8]);
  packed_record[112 +: 16]=m04_to_half(r[11]);
  packed_record[128 +: 16]=m04_to_half(r[12]);
  if(valid_point)begin
   packed_record[0 +: 16]=m04_to_half(r[0]);
   packed_record[16 +: 16]=m04_to_half(r[4]);
   packed_record[32 +: 16]=m04_to_half(r[6]);
   packed_record[48 +: 16]=m04_to_half(r[13]);
   packed_record[64 +: 16]=m04_to_half(r[14]);
   packed_record[159:144]=m04_to_half(r[3]);
   packed_record[191:160]=radius_i;packed_record[255:192]={y1[15:0],x1[15:0],y0[15:0],x0[15:0]};
  end
 end
 always @(posedge clk)begin
  if(!rst_n)begin busy<=0;done<=0;pc<=0;numeric_error<=0;encoding_overflow<=0;end
  else begin
   done<=0;
   if(start&&!busy)begin
    busy<=1;pc<=setup?800:0;numeric_error<=0;encoding_overflow<=0;saved_gid<=gid;saved_width<=width;saved_height<=height;
    r[0]<=m04_half(world[0 +: 16]);
    r[1]<=m04_half(world[16 +: 16]);
    r[2]<=m04_half(world[32 +: 16]);
    r[3]<=m04_half(world[48 +: 16]);
    r[4]<=m04_half(world[64 +: 16]);
    r[5]<=m04_half(world[80 +: 16]);
    r[6]<=m04_half(world[96 +: 16]);
    r[7]<=m04_half(world[112 +: 16]);
    r[8]<=m04_half(world[128 +: 16]);
    r[9]<=m04_half(world[144 +: 16]);
    r[10]<=m04_half(world[160 +: 16]);
    r[11]<=m04_half(world[176 +: 16]);
    r[12]<=m04_half(world[192 +: 16]);
    r[13]<=m04_half(camera[0 +: 16]);
    r[14]<=m04_half(camera[16 +: 16]);
    r[15]<=m04_half(camera[32 +: 16]);
    r[16]<=m04_half(camera[48 +: 16]);
    r[17]<=m04_half(camera[64 +: 16]);
    r[18]<=m04_half(camera[80 +: 16]);
    r[19]<=m04_half(camera[96 +: 16]);
    r[20]<=m04_half(camera[112 +: 16]);
    r[21]<=m04_half(camera[128 +: 16]);
    r[22]<=m04_half(camera[144 +: 16]);
    r[23]<=m04_half(camera[160 +: 16]);
    r[24]<=m04_half(camera[176 +: 16]);
    r[25]<=m04_half(camera[192 +: 16]);
    r[26]<=m04_half(camera[208 +: 16]);
    r[27]<=m04_half(camera[224 +: 16]);
    r[28]<=m04_half(camera[240 +: 16]);
    r[29]<=m04_half(camera[256 +: 16]);
    r[30]<=m04_half(camera[272 +: 16]);
    r[31]<=m04_half(camera[288 +: 16]);
    r[32]<=m04_half(camera[304 +: 16]);
    r[33]<=m04_half(camera[320 +: 16]);
    r[34]<=m04_half(camera[336 +: 16]);
    r[35]<=m04_half(camera[352 +: 16]);
    r[36]<=m04_half(camera[368 +: 16]);
    r[37]<=m04_half(camera[384 +: 16]);
    r[38]<=m04_fixed_float({48'b0,width},0);
    r[39]<=m04_fixed_float({48'b0,height},0);
    r[40]<=32'h00000000;
    r[41]<=32'h3f800000;
    r[42]<=32'h3f000000;
    r[43]<=32'h40400000;
    r[44]<=32'h3e99999a;
    r[45]<=32'h3c23d70a;
    r[46]<=32'h3e906ebb;
    r[47]<=32'h3dcccccd;
    r[48]<=32'h501502f9;
    r[49]<=32'h3d800000;
    r[50]<=limits[0 +: 32];
    r[51]<=limits[32 +: 32];
    r[52]<=limits[64 +: 32];
    r[53]<=limits[96 +: 32];
   end else if(busy)begin
    pc<=pc+1'b1;
    for(k=0;k<8;k=k+1)if(logic_valid[k])r[logic_dst[k*8 +: 8]]<=logic_y[k*32 +: 32];
    case(pc)
     7:begin r[0]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[1]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; r[25]<=mul_y[64 +: 32];if(mul_y[87 +: 8]==255)numeric_error<=1; r[26]<=mul_y[96 +: 32];if(mul_y[119 +: 8]==255)numeric_error<=1; r[27]<=mul_y[128 +: 32];if(mul_y[151 +: 8]==255)numeric_error<=1; r[28]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; r[30]<=mul_y[192 +: 32];if(mul_y[215 +: 8]==255)numeric_error<=1; r[32]<=mul_y[224 +: 32];if(mul_y[247 +: 8]==255)numeric_error<=1; end
     11:begin r[0]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[1]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; r[2]<=add_y[64 +: 32];if(add_y[87 +: 8]==255)numeric_error<=1; end
     14:begin r[0]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[1]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; r[25]<=mul_y[64 +: 32];if(mul_y[87 +: 8]==255)numeric_error<=1; r[26]<=mul_y[96 +: 32];if(mul_y[119 +: 8]==255)numeric_error<=1; r[27]<=mul_y[128 +: 32];if(mul_y[151 +: 8]==255)numeric_error<=1; r[28]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; r[30]<=mul_y[192 +: 32];if(mul_y[215 +: 8]==255)numeric_error<=1; r[32]<=mul_y[224 +: 32];if(mul_y[247 +: 8]==255)numeric_error<=1; end
     15:begin r[35]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[36]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; end
     18:begin r[0]<=add_y[64 +: 32];if(add_y[87 +: 8]==255)numeric_error<=1; r[1]<=add_y[96 +: 32];if(add_y[119 +: 8]==255)numeric_error<=1; r[2]<=add_y[128 +: 32];if(add_y[151 +: 8]==255)numeric_error<=1; end
     19:begin r[16]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[20]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; end
     21:begin r[0]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[1]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; r[2]<=mul_y[64 +: 32];if(mul_y[87 +: 8]==255)numeric_error<=1; r[24]<=mul_y[96 +: 32];if(mul_y[119 +: 8]==255)numeric_error<=1; r[25]<=mul_y[128 +: 32];if(mul_y[151 +: 8]==255)numeric_error<=1; r[26]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; r[27]<=mul_y[192 +: 32];if(mul_y[215 +: 8]==255)numeric_error<=1; r[28]<=mul_y[224 +: 32];if(mul_y[247 +: 8]==255)numeric_error<=1; end
     22:begin r[3]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[4]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; r[6]<=add_y[64 +: 32];if(add_y[87 +: 8]==255)numeric_error<=1; end
     25:begin r[2]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[24]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; r[26]<=add_y[64 +: 32];if(add_y[87 +: 8]==255)numeric_error<=1; end
     28:begin r[1]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[2]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; r[24]<=mul_y[64 +: 32];if(mul_y[87 +: 8]==255)numeric_error<=1; r[25]<=mul_y[96 +: 32];if(mul_y[119 +: 8]==255)numeric_error<=1; r[26]<=mul_y[128 +: 32];if(mul_y[151 +: 8]==255)numeric_error<=1; r[27]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; r[28]<=mul_y[192 +: 32];if(mul_y[215 +: 8]==255)numeric_error<=1; r[30]<=mul_y[224 +: 32];if(mul_y[247 +: 8]==255)numeric_error<=1; end
     29:begin r[5]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[7]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; r[8]<=add_y[64 +: 32];if(add_y[87 +: 8]==255)numeric_error<=1; end
     32:begin r[1]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[2]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; r[13]<=add_y[64 +: 32];if(add_y[87 +: 8]==255)numeric_error<=1; end
     35:begin r[1]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[2]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; r[14]<=mul_y[64 +: 32];if(mul_y[87 +: 8]==255)numeric_error<=1; r[15]<=mul_y[96 +: 32];if(mul_y[119 +: 8]==255)numeric_error<=1; r[24]<=mul_y[128 +: 32];if(mul_y[151 +: 8]==255)numeric_error<=1; r[25]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; r[26]<=mul_y[224 +: 32];if(mul_y[247 +: 8]==255)numeric_error<=1; end
     36:begin r[4]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[5]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; end
     37:begin r[1]<=mul_y[192 +: 32];if(mul_y[215 +: 8]==255)numeric_error<=1; end
     39:begin r[2]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[6]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; r[13]<=add_y[64 +: 32];if(add_y[87 +: 8]==255)numeric_error<=1; end
     42:begin r[1]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[6]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; r[13]<=mul_y[64 +: 32];if(mul_y[87 +: 8]==255)numeric_error<=1; r[14]<=mul_y[96 +: 32];if(mul_y[119 +: 8]==255)numeric_error<=1; r[15]<=mul_y[128 +: 32];if(mul_y[151 +: 8]==255)numeric_error<=1; r[17]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; r[18]<=mul_y[224 +: 32];if(mul_y[247 +: 8]==255)numeric_error<=1; end
     43:begin r[2]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[4]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; end
     44:begin r[1]<=mul_y[192 +: 32];if(mul_y[215 +: 8]==255)numeric_error<=1; end
     46:begin r[2]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[5]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; r[7]<=add_y[64 +: 32];if(add_y[87 +: 8]==255)numeric_error<=1; end
     49:begin r[1]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[2]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; r[5]<=mul_y[64 +: 32];if(mul_y[87 +: 8]==255)numeric_error<=1; r[6]<=mul_y[96 +: 32];if(mul_y[119 +: 8]==255)numeric_error<=1; r[7]<=mul_y[128 +: 32];if(mul_y[151 +: 8]==255)numeric_error<=1; end
     50:begin r[8]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[13]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; r[14]<=add_y[64 +: 32];if(add_y[87 +: 8]==255)numeric_error<=1; end
     51:begin r[1]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; end
     53:begin r[2]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[6]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; end
     57:begin r[1]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[2]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; r[5]<=iter_y;if(iter_y[30:23]==255)numeric_error<=1; end
     58:begin r[6]<=mul_y[224 +: 32];if(mul_y[247 +: 8]==255)numeric_error<=1; end
     65:begin r[5]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[7]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; r[15]<=mul_y[128 +: 32];if(mul_y[151 +: 8]==255)numeric_error<=1; r[17]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; r[18]<=mul_y[192 +: 32];if(mul_y[215 +: 8]==255)numeric_error<=1; r[19]<=mul_y[224 +: 32];if(mul_y[247 +: 8]==255)numeric_error<=1; end
     72:begin r[0]<=mul_y[224 +: 32];if(mul_y[247 +: 8]==255)numeric_error<=1; end
     73:begin r[4]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[5]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; r[7]<=mul_y[128 +: 32];if(mul_y[151 +: 8]==255)numeric_error<=1; r[21]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; r[22]<=mul_y[192 +: 32];if(mul_y[215 +: 8]==255)numeric_error<=1; end
     75:begin r[0]<=mul_y[64 +: 32];if(mul_y[87 +: 8]==255)numeric_error<=1; r[4]<=mul_y[96 +: 32];if(mul_y[119 +: 8]==255)numeric_error<=1; end
     77:begin r[0]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[4]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; r[5]<=add_y[64 +: 32];if(add_y[87 +: 8]==255)numeric_error<=1; r[6]<=add_y[96 +: 32];if(add_y[119 +: 8]==255)numeric_error<=1; r[7]<=add_y[128 +: 32];if(add_y[151 +: 8]==255)numeric_error<=1; end
     79:begin r[8]<=mul_y[224 +: 32];if(mul_y[247 +: 8]==255)numeric_error<=1; end
     80:begin r[14]<=mul_y[128 +: 32];if(mul_y[151 +: 8]==255)numeric_error<=1; r[19]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; r[21]<=mul_y[192 +: 32];if(mul_y[215 +: 8]==255)numeric_error<=1; end
     83:begin r[8]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[14]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; end
     84:begin r[19]<=add_y[96 +: 32];if(add_y[119 +: 8]==255)numeric_error<=1; r[21]<=add_y[128 +: 32];if(add_y[151 +: 8]==255)numeric_error<=1; end
     86:begin r[8]<=mul_y[224 +: 32];if(mul_y[247 +: 8]==255)numeric_error<=1; end
     87:begin r[14]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; end
     91:begin r[8]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[14]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; r[18]<=add_y[160 +: 32];if(add_y[183 +: 8]==255)numeric_error<=1; end
     99:begin r[1]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[2]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; r[13]<=mul_y[64 +: 32];if(mul_y[87 +: 8]==255)numeric_error<=1; r[22]<=mul_y[96 +: 32];if(mul_y[119 +: 8]==255)numeric_error<=1; r[23]<=mul_y[128 +: 32];if(mul_y[151 +: 8]==255)numeric_error<=1; r[24]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; end
     103:begin r[1]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[2]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; r[5]<=add_y[64 +: 32];if(add_y[87 +: 8]==255)numeric_error<=1; r[6]<=add_y[96 +: 32];if(add_y[119 +: 8]==255)numeric_error<=1; r[7]<=add_y[128 +: 32];if(add_y[151 +: 8]==255)numeric_error<=1; r[13]<=add_y[160 +: 32];if(add_y[183 +: 8]==255)numeric_error<=1; end
     111:begin r[1]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[2]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; r[5]<=mul_y[64 +: 32];if(mul_y[87 +: 8]==255)numeric_error<=1; r[6]<=mul_y[96 +: 32];if(mul_y[119 +: 8]==255)numeric_error<=1; r[7]<=mul_y[128 +: 32];if(mul_y[151 +: 8]==255)numeric_error<=1; r[8]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; r[15]<=mul_y[192 +: 32];if(mul_y[215 +: 8]==255)numeric_error<=1; r[17]<=mul_y[224 +: 32];if(mul_y[247 +: 8]==255)numeric_error<=1; end
     115:begin r[1]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[2]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; r[6]<=add_y[64 +: 32];if(add_y[87 +: 8]==255)numeric_error<=1; end
     118:begin r[1]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[2]<=mul_y[128 +: 32];if(mul_y[151 +: 8]==255)numeric_error<=1; r[5]<=mul_y[160 +: 32];if(mul_y[183 +: 8]==255)numeric_error<=1; r[7]<=mul_y[192 +: 32];if(mul_y[215 +: 8]==255)numeric_error<=1; end
     119:begin r[8]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[10]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; end
     122:begin r[1]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; r[2]<=add_y[64 +: 32];if(add_y[87 +: 8]==255)numeric_error<=1; r[5]<=add_y[96 +: 32];if(add_y[119 +: 8]==255)numeric_error<=1; r[6]<=add_y[128 +: 32];if(add_y[151 +: 8]==255)numeric_error<=1; end
     123:begin r[7]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; end
     126:begin r[1]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; end
     127:begin r[2]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; end
     130:begin r[5]<=add_y[32 +: 32];if(add_y[55 +: 8]==255)numeric_error<=1; end
     131:begin r[6]<=mul_y[64 +: 32];if(mul_y[87 +: 8]==255)numeric_error<=1; end
     134:begin r[5]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[13]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; end
     138:begin r[2]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; r[5]<=mul_y[96 +: 32];if(mul_y[119 +: 8]==255)numeric_error<=1; end
     146:begin r[14]<=mul_y[96 +: 32];if(mul_y[119 +: 8]==255)numeric_error<=1; end
     150:begin r[14]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; end
     173:begin r[14]<=iter_y;if(iter_y[30:23]==255)numeric_error<=1; end
     181:begin r[6]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; r[13]<=mul_y[32 +: 32];if(mul_y[55 +: 8]==255)numeric_error<=1; r[14]<=mul_y[64 +: 32];if(mul_y[87 +: 8]==255)numeric_error<=1; end
     207:begin r[15]<=iter_y;if(iter_y[30:23]==255)numeric_error<=1; end
     211:begin r[5]<=add_y[0 +: 32];if(add_y[23 +: 8]==255)numeric_error<=1; end
     246:begin r[5]<=iter_y;if(iter_y[30:23]==255)numeric_error<=1; end
     254:begin r[5]<=mul_y[0 +: 32];if(mul_y[23 +: 8]==255)numeric_error<=1; end
     833:r[128]<=iter_y;
     867:r[129]<=iter_y;
     871:begin r[132]<=add_y[31:0];r[133]<=add_y[63:32];end
     875:begin r[130]<=mul_y[31:0];r[131]<=mul_y[63:32];end
     883:begin r[134]<=mul_y[31:0];r[135]<=mul_y[63:32];r[136]<=mul_y[95:64];r[137]<=mul_y[127:96];end
     891:begin r[138]<=mul_y[31:0];r[139]<=mul_y[63:32];r[140]<=mul_y[95:64];r[141]<=mul_y[127:96];end
     895:begin computed_limits<=add_y[127:0];for(k=0;k<4;k=k+1)if(add_y[k*32+23 +: 8]==255)numeric_error<=1;end
     897:begin busy<=0;done<=1;end
     260:begin edges[0]<=add_y[31:0];edges[1]<=add_y[63:32];edges[2]<=add_y[95:64];edges[3]<=add_y[127:96];end
     262:begin
      screen<=packed_record;busy<=0;done<=1;
      kernel<=0;
      kernel[125:110]<=saved_gid;kernel[126]<=valid_point;
      kernel[109:94]<=packed_record[95:80];
      if(valid_point)begin
       kernel[22:0]<=m04_to_fp23(uf);kernel[45:23]<=m04_to_fp23(vf);
       kernel[93:46]<=packed_record[79:32];
      end
      if(radius_code[32])encoding_overflow<=1;
      for(k=0;k<10;k=k+1)if(packed_record[k*16+10 +: 5]==31)encoding_overflow<=1;
     end
     default:;
    endcase
   end
  end
 end
endmodule

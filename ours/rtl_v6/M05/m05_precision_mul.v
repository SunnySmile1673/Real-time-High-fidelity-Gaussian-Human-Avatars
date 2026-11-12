// Fixed V7 T3_Q500 production module; see external release documentation.
module m05_precision_mul #(parameter M=12,parameter SHARED=0)(
 input wire clk,rst_n,ce,kernel_mode,input wire[31:0]a,b,output wire[31:0]y);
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
 localparam P=SHARED?23:M;
 function automatic[31:0] quantize;
  input[31:0]x;reg[M:0]r;reg[8:0]e;reg sticky;integer j;
  begin
   r={1'b0,x[22-:M]};e={1'b0,x[30:23]};sticky=0;
   for(j=0;j<23;j=j+1)if(j<22-M)sticky=sticky|x[j];
   if(M<23)r=r+(x[23-M-1]&&(sticky||r[0]));
   if(r[M])e=e+1'b1;
   if(x[30:23]==255)quantize=x;
   else quantize={x[31],e[7:0],r[M-1:0],{(23-M){1'b0}}};
  end
 endfunction
 function automatic[31:0] pack_narrow;
  input s;input integer exponent;input[27:0]sig;
  reg[27:0]v;reg[M+1:0]r;reg sticky;integer e,k,top,n;
  begin
   v=sig;e=exponent;
   if(v[27])begin v=m05_jam(v,1);e=e+1;end
   top=0;for(k=0;k<27;k=k+1)if(v[k])top=k;
   n=26-top;if(n>e-1)n=e-1;
   if(v!=0&&e>1)begin v=v<<n;e=e-n;end
   if(e<1)begin v=m05_jam(v,1-e);e=1;end
   sticky=0;for(k=0;k<28;k=k+1)if(k<25-M)sticky=sticky|v[k];
   r={1'b0,v[26-:(M+1)]}+(v[25-M]&&(sticky||v[26-M]));
   if(r[M+1])begin r=r>>1;e=e+1;end
   if(e>=255)pack_narrow={s,8'hff,23'b0};
   else if(r==0)pack_narrow={s,31'b0};
   else if(!r[M])pack_narrow={s,8'b0,r[M-1:0],{(23-M){1'b0}}};
   else pack_narrow={s,e[7:0],r[M-1:0],{(23-M){1'b0}}};
  end
 endfunction
 wire[31:0]qa=(SHARED&&!kernel_mode)?a:quantize(a);
 wire[31:0]qb=(SHARED&&!kernel_mode)?b:quantize(b);
 reg[P:0]ma,mb,na,nb;reg[2*P+1:0]product;
 reg signed[11:0]exponent,e2;
 reg sign,zero,bad,s2,z2,bad2,narrow1,narrow2;
 reg[27:0]sig;integer ea,eb,ta,tb,k;reg sticky;
 reg[31:0]shared_y;
 reg[M+8:0]narrow_y;
 // Isolate the added narrow rounder while a shared slot carries PRE.
 // The full-precision PRE rounder and all pipeline enables keep advancing.
 wire narrow_active=(!SHARED)||narrow2;
 wire[27:0]narrow_sig=narrow_active?sig:28'b0;
 wire signed[11:0]narrow_exponent=narrow_active?e2:12'sd0;
 wire[31:0]packed=!narrow_active?32'b0:(bad2?32'h7fc00000:(z2?{s2,31'b0}:pack_narrow(s2,$signed(narrow_exponent),narrow_sig)));
 always @*begin
  na={(qa[30:23]!=0),qa[22-:P]};nb={(qb[30:23]!=0),qb[22-:P]};
  ea=qa[30:23]==0?1:qa[30:23];eb=qb[30:23]==0?1:qb[30:23];ta=0;tb=0;
  for(k=0;k<=P;k=k+1)begin if(na[k])ta=k;if(nb[k])tb=k;end
  if(na!=0)begin na=na<<(P-ta);ea=ea-(P-ta);end
  if(nb!=0)begin nb=nb<<(P-tb);eb=eb-(P-tb);end
  if(2*P>=26)sig=product>>(2*P-26);else sig=product<<(26-2*P);
  sticky=0;
  for(k=0;k<2*P+2;k=k+1)if(k<2*P-26)sticky=sticky|product[k];
  sig[0]=sig[0]|sticky;
 end
 always @(posedge clk)if(ce)begin
  ma<=na;mb<=nb;exponent<=ea+eb-127;sign<=qa[31]^qb[31];
  zero<=qa[30:0]==0||qb[30:0]==0;bad<=qa[30:23]==255||qb[30:23]==255;
  narrow1<=kernel_mode;narrow2<=narrow1;
  product<=ma*mb;e2<=exponent;s2<=sign;z2<=zero;bad2<=bad;
  narrow_y<={packed[31:23],packed[22-:M]};
  if(SHARED)shared_y<=narrow2?packed:(bad2?32'h7fc00000:(z2?{s2,31'b0}:m05_pack(s2,$signed(e2),sig)));
 end
 generate if(SHARED)begin assign y=shared_y;end
 else begin assign y={narrow_y,{(23-M){1'b0}}};end endgenerate
endmodule

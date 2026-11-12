// Fixed V7 T3_Q500 production module; see external release documentation.
module m06_cluster_v4_reference(input wire clk,rst_n,start,input wire [3:0] program,
 input wire load_valid,input wire [9:0] load_addr,input wire [31:0] load_data,
 input wire [9:0] observe_addr,output wire [31:0] observe_data,
 output reg busy,done,numeric_error);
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
 reg [31:0] r[0:543];reg [11:0] pc;reg [2:0] state,kind;
 reg [11:0] mv,av,maskm,maska;wire [11:0] mo,ao;
 reg [31:0] ma[0:11],mb[0:11],aa[0:11],ab[0:11];
 reg [9:0] mdst[0:11],adst[0:11],md[0:11],ad[0:11];wire [31:0] my[0:11],ay[0:11];
 reg [9:0] copy_dst,special_dst;reg [31:0] copy_value,special_a;reg [2:0] special_op;
 wire sbusy,sdone,smv,sav;wire [31:0] sy,sma,smb,saa,sab;
 integer i;
 function integer phys;
  input [9:0] logical_addr;
  begin phys=logical_addr>=900?480+logical_addr-900:logical_addr;end
 endfunction
 assign observe_data=r[phys(observe_addr)];
 genvar g;generate for(g=0;g<12;g=g+1)begin:fp
  m06_fp32_mul mul(clk,rst_n,1'b1,(state==1&&mv[g])||(g==0&&smv),
   g==0&&sbusy?sma:ma[g],g==0&&sbusy?smb:mb[g],mo[g],my[g]);
  m06_fp32_add add(clk,rst_n,1'b1,(state==1&&av[g])||(g==0&&sav),
   g==0&&sbusy?saa:aa[g],g==0&&sbusy?sab:ab[g],ao[g],ay[g]);
 end endgenerate
 m06_special special(clk,rst_n,state==1&&kind==3,special_op,special_a,
  sbusy,sdone,sy,smv,sav,sma,smb,saa,sab,mo[0],ao[0],my[0],ay[0]);
 always @*begin
  kind=0;mv=0;av=0;copy_dst=0;copy_value=0;special_a=0;special_op=0;special_dst=0;
  for(i=0;i<12;i=i+1)begin ma[i]=0;mb[i]=0;aa[i]=0;ab[i]=0;mdst[i]=0;adst[i]=0;end
// Generated by M06/scripts/generate.py; no dataset-dependent microcode.
case(program)
4'd0:case(pc)
12'd0:begin // TANH
kind=3;special_op=3'd3;special_a=r[17];special_dst=128;
end
12'd1:begin // TANH
kind=3;special_op=3'd3;special_a=r[18];special_dst=129;
end
12'd2:begin // TANH
kind=3;special_op=3'd3;special_a=r[19];special_dst=130;
end
12'd3:begin // EXP
kind=3;special_op=3'd2;special_a=r[3];special_dst=131;
end
12'd4:begin // EXP
kind=3;special_op=3'd2;special_a=r[4];special_dst=132;
end
12'd5:begin // EXP
kind=3;special_op=3'd2;special_a=r[5];special_dst=133;
end
12'd6:begin // M
kind=1;
mv[0]=1;ma[0]=r[6];mb[0]=r[6];mdst[0]=134;
mv[1]=1;ma[1]=r[7];mb[1]=r[7];mdst[1]=135;
mv[2]=1;ma[2]=r[8];mb[2]=r[8];mdst[2]=136;
mv[3]=1;ma[3]=r[9];mb[3]=r[9];mdst[3]=137;
end
12'd7:begin // M
kind=1;
mv[0]=1;ma[0]=r[134];mb[0]=32'h3f800000;mdst[0]=138;
mv[1]=1;ma[1]=r[135];mb[1]=32'h3f800000;mdst[1]=139;
mv[2]=1;ma[2]=r[136];mb[2]=32'h3f800000;mdst[2]=140;
mv[3]=1;ma[3]=r[137];mb[3]=32'h3f800000;mdst[3]=141;
end
12'd8:begin // A
kind=1;
av[0]=1;aa[0]=r[138];ab[0]=r[139];adst[0]=142;
av[1]=1;aa[1]=r[140];ab[1]=r[141];adst[1]=143;
end
12'd9:begin // A
kind=1;
av[0]=1;aa[0]=r[142];ab[0]=r[143];adst[0]=144;
end
12'd10:begin // SQRT
kind=3;special_op=3'd1;special_a=r[144];special_dst=145;
end
12'd11:begin // RECIP
kind=3;special_op=3'd0;special_a=r[145];special_dst=146;
end
12'd12:begin // M
kind=1;
mv[0]=1;ma[0]=r[6];mb[0]=r[146];mdst[0]=147;
mv[1]=1;ma[1]=r[7];mb[1]=r[146];mdst[1]=148;
mv[2]=1;ma[2]=r[8];mb[2]=r[146];mdst[2]=149;
mv[3]=1;ma[3]=r[9];mb[3]=r[146];mdst[3]=150;
end
12'd13:begin // M
kind=1;
mv[0]=1;ma[0]=r[148];mb[0]=r[148];mdst[0]=151;
mv[1]=1;ma[1]=r[149];mb[1]=r[149];mdst[1]=152;
mv[2]=1;ma[2]=r[150];mb[2]=r[150];mdst[2]=153;
mv[3]=1;ma[3]=r[148];mb[3]=r[149];mdst[3]=154;
mv[4]=1;ma[4]=r[148];mb[4]=r[150];mdst[4]=155;
mv[5]=1;ma[5]=r[149];mb[5]=r[150];mdst[5]=156;
mv[6]=1;ma[6]=r[147];mb[6]=r[148];mdst[6]=157;
mv[7]=1;ma[7]=r[147];mb[7]=r[149];mdst[7]=158;
mv[8]=1;ma[8]=r[147];mb[8]=r[150];mdst[8]=159;
end
12'd14:begin // A
kind=1;
av[0]=1;aa[0]=r[152];ab[0]=r[153];adst[0]=160;
av[1]=1;aa[1]=r[151];ab[1]=r[153];adst[1]=161;
av[2]=1;aa[2]=r[151];ab[2]=r[152];adst[2]=162;
av[3]=1;aa[3]=r[154];ab[3]=(r[159]^32'h80000000);adst[3]=163;
av[4]=1;aa[4]=r[155];ab[4]=r[158];adst[4]=164;
av[5]=1;aa[5]=r[154];ab[5]=r[159];adst[5]=165;
av[6]=1;aa[6]=r[156];ab[6]=(r[157]^32'h80000000);adst[6]=166;
av[7]=1;aa[7]=r[155];ab[7]=(r[158]^32'h80000000);adst[7]=167;
av[8]=1;aa[8]=r[156];ab[8]=r[157];adst[8]=168;
end
12'd15:begin // M
kind=1;
mv[0]=1;ma[0]=r[160];mb[0]=32'h40000000;mdst[0]=169;
mv[1]=1;ma[1]=r[161];mb[1]=32'h40000000;mdst[1]=170;
mv[2]=1;ma[2]=r[162];mb[2]=32'h40000000;mdst[2]=171;
mv[3]=1;ma[3]=r[163];mb[3]=32'h40000000;mdst[3]=172;
mv[4]=1;ma[4]=r[164];mb[4]=32'h40000000;mdst[4]=173;
mv[5]=1;ma[5]=r[165];mb[5]=32'h40000000;mdst[5]=174;
mv[6]=1;ma[6]=r[166];mb[6]=32'h40000000;mdst[6]=175;
mv[7]=1;ma[7]=r[167];mb[7]=32'h40000000;mdst[7]=176;
mv[8]=1;ma[8]=r[168];mb[8]=32'h40000000;mdst[8]=177;
end
12'd16:begin // A
kind=1;
av[0]=1;aa[0]=32'h3f800000;ab[0]=(r[169]^32'h80000000);adst[0]=178;
av[1]=1;aa[1]=32'h3f800000;ab[1]=(r[170]^32'h80000000);adst[1]=179;
av[2]=1;aa[2]=32'h3f800000;ab[2]=(r[171]^32'h80000000);adst[2]=180;
end
12'd17:begin // M
kind=1;
mv[0]=1;ma[0]=r[131];mb[0]=r[131];mdst[0]=181;
mv[1]=1;ma[1]=r[132];mb[1]=r[132];mdst[1]=182;
mv[2]=1;ma[2]=r[133];mb[2]=r[133];mdst[2]=183;
end
12'd18:begin // M
kind=1;
mv[0]=1;ma[0]=r[178];mb[0]=r[181];mdst[0]=184;
mv[1]=1;ma[1]=r[172];mb[1]=r[182];mdst[1]=185;
mv[2]=1;ma[2]=r[173];mb[2]=r[183];mdst[2]=186;
mv[3]=1;ma[3]=r[174];mb[3]=r[181];mdst[3]=187;
mv[4]=1;ma[4]=r[179];mb[4]=r[182];mdst[4]=188;
mv[5]=1;ma[5]=r[175];mb[5]=r[183];mdst[5]=189;
mv[6]=1;ma[6]=r[176];mb[6]=r[181];mdst[6]=190;
mv[7]=1;ma[7]=r[177];mb[7]=r[182];mdst[7]=191;
mv[8]=1;ma[8]=r[180];mb[8]=r[183];mdst[8]=192;
end
12'd19:begin // M
kind=1;
mv[0]=1;ma[0]=r[184];mb[0]=r[178];mdst[0]=193;
mv[1]=1;ma[1]=r[185];mb[1]=r[172];mdst[1]=194;
mv[2]=1;ma[2]=r[186];mb[2]=r[173];mdst[2]=195;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=196;
mv[4]=1;ma[4]=r[184];mb[4]=r[174];mdst[4]=197;
mv[5]=1;ma[5]=r[185];mb[5]=r[179];mdst[5]=198;
mv[6]=1;ma[6]=r[186];mb[6]=r[175];mdst[6]=199;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=200;
mv[8]=1;ma[8]=r[184];mb[8]=r[176];mdst[8]=201;
mv[9]=1;ma[9]=r[185];mb[9]=r[177];mdst[9]=202;
mv[10]=1;ma[10]=r[186];mb[10]=r[180];mdst[10]=203;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=204;
end
12'd20:begin // M
kind=1;
mv[0]=1;ma[0]=r[187];mb[0]=r[178];mdst[0]=205;
mv[1]=1;ma[1]=r[188];mb[1]=r[172];mdst[1]=206;
mv[2]=1;ma[2]=r[189];mb[2]=r[173];mdst[2]=207;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=208;
mv[4]=1;ma[4]=r[187];mb[4]=r[174];mdst[4]=209;
mv[5]=1;ma[5]=r[188];mb[5]=r[179];mdst[5]=210;
mv[6]=1;ma[6]=r[189];mb[6]=r[175];mdst[6]=211;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=212;
mv[8]=1;ma[8]=r[187];mb[8]=r[176];mdst[8]=213;
mv[9]=1;ma[9]=r[188];mb[9]=r[177];mdst[9]=214;
mv[10]=1;ma[10]=r[189];mb[10]=r[180];mdst[10]=215;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=216;
end
12'd21:begin // M
kind=1;
mv[0]=1;ma[0]=r[190];mb[0]=r[178];mdst[0]=217;
mv[1]=1;ma[1]=r[191];mb[1]=r[172];mdst[1]=218;
mv[2]=1;ma[2]=r[192];mb[2]=r[173];mdst[2]=219;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=220;
mv[4]=1;ma[4]=r[190];mb[4]=r[174];mdst[4]=221;
mv[5]=1;ma[5]=r[191];mb[5]=r[179];mdst[5]=222;
mv[6]=1;ma[6]=r[192];mb[6]=r[175];mdst[6]=223;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=224;
mv[8]=1;ma[8]=r[190];mb[8]=r[176];mdst[8]=225;
mv[9]=1;ma[9]=r[191];mb[9]=r[177];mdst[9]=226;
mv[10]=1;ma[10]=r[192];mb[10]=r[180];mdst[10]=227;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=228;
end
12'd22:begin // A
kind=1;
av[0]=1;aa[0]=r[193];ab[0]=r[194];adst[0]=229;
av[1]=1;aa[1]=r[195];ab[1]=r[196];adst[1]=230;
av[2]=1;aa[2]=r[197];ab[2]=r[198];adst[2]=231;
av[3]=1;aa[3]=r[199];ab[3]=r[200];adst[3]=232;
av[4]=1;aa[4]=r[201];ab[4]=r[202];adst[4]=233;
av[5]=1;aa[5]=r[203];ab[5]=r[204];adst[5]=234;
av[6]=1;aa[6]=r[205];ab[6]=r[206];adst[6]=235;
av[7]=1;aa[7]=r[207];ab[7]=r[208];adst[7]=236;
av[8]=1;aa[8]=r[209];ab[8]=r[210];adst[8]=237;
av[9]=1;aa[9]=r[211];ab[9]=r[212];adst[9]=238;
av[10]=1;aa[10]=r[213];ab[10]=r[214];adst[10]=239;
av[11]=1;aa[11]=r[215];ab[11]=r[216];adst[11]=240;
end
12'd23:begin // A
kind=1;
av[0]=1;aa[0]=r[217];ab[0]=r[218];adst[0]=241;
av[1]=1;aa[1]=r[219];ab[1]=r[220];adst[1]=242;
av[2]=1;aa[2]=r[221];ab[2]=r[222];adst[2]=243;
av[3]=1;aa[3]=r[223];ab[3]=r[224];adst[3]=244;
av[4]=1;aa[4]=r[225];ab[4]=r[226];adst[4]=245;
av[5]=1;aa[5]=r[227];ab[5]=r[228];adst[5]=246;
end
12'd24:begin // A
kind=1;
av[0]=1;aa[0]=r[229];ab[0]=r[230];adst[0]=247;
av[1]=1;aa[1]=r[231];ab[1]=r[232];adst[1]=248;
av[2]=1;aa[2]=r[233];ab[2]=r[234];adst[2]=249;
av[3]=1;aa[3]=r[235];ab[3]=r[236];adst[3]=250;
av[4]=1;aa[4]=r[237];ab[4]=r[238];adst[4]=251;
av[5]=1;aa[5]=r[239];ab[5]=r[240];adst[5]=252;
av[6]=1;aa[6]=r[241];ab[6]=r[242];adst[6]=253;
av[7]=1;aa[7]=r[243];ab[7]=r[244];adst[7]=254;
av[8]=1;aa[8]=r[245];ab[8]=r[246];adst[8]=255;
end
12'd25:begin // M
kind=1;
mv[0]=1;ma[0]=r[20];mb[0]=r[247];mdst[0]=256;
mv[1]=1;ma[1]=r[21];mb[1]=r[250];mdst[1]=257;
mv[2]=1;ma[2]=r[22];mb[2]=r[253];mdst[2]=258;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=259;
mv[4]=1;ma[4]=r[20];mb[4]=r[248];mdst[4]=260;
mv[5]=1;ma[5]=r[21];mb[5]=r[251];mdst[5]=261;
mv[6]=1;ma[6]=r[22];mb[6]=r[254];mdst[6]=262;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=263;
mv[8]=1;ma[8]=r[20];mb[8]=r[249];mdst[8]=264;
mv[9]=1;ma[9]=r[21];mb[9]=r[252];mdst[9]=265;
mv[10]=1;ma[10]=r[22];mb[10]=r[255];mdst[10]=266;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=267;
end
12'd26:begin // M
kind=1;
mv[0]=1;ma[0]=r[24];mb[0]=r[247];mdst[0]=268;
mv[1]=1;ma[1]=r[25];mb[1]=r[250];mdst[1]=269;
mv[2]=1;ma[2]=r[26];mb[2]=r[253];mdst[2]=270;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=271;
mv[4]=1;ma[4]=r[24];mb[4]=r[248];mdst[4]=272;
mv[5]=1;ma[5]=r[25];mb[5]=r[251];mdst[5]=273;
mv[6]=1;ma[6]=r[26];mb[6]=r[254];mdst[6]=274;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=275;
mv[8]=1;ma[8]=r[24];mb[8]=r[249];mdst[8]=276;
mv[9]=1;ma[9]=r[25];mb[9]=r[252];mdst[9]=277;
mv[10]=1;ma[10]=r[26];mb[10]=r[255];mdst[10]=278;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=279;
end
12'd27:begin // M
kind=1;
mv[0]=1;ma[0]=r[28];mb[0]=r[247];mdst[0]=280;
mv[1]=1;ma[1]=r[29];mb[1]=r[250];mdst[1]=281;
mv[2]=1;ma[2]=r[30];mb[2]=r[253];mdst[2]=282;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=283;
mv[4]=1;ma[4]=r[28];mb[4]=r[248];mdst[4]=284;
mv[5]=1;ma[5]=r[29];mb[5]=r[251];mdst[5]=285;
mv[6]=1;ma[6]=r[30];mb[6]=r[254];mdst[6]=286;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=287;
mv[8]=1;ma[8]=r[28];mb[8]=r[249];mdst[8]=288;
mv[9]=1;ma[9]=r[29];mb[9]=r[252];mdst[9]=289;
mv[10]=1;ma[10]=r[30];mb[10]=r[255];mdst[10]=290;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=291;
end
12'd28:begin // A
kind=1;
av[0]=1;aa[0]=r[256];ab[0]=r[257];adst[0]=292;
av[1]=1;aa[1]=r[258];ab[1]=r[259];adst[1]=293;
av[2]=1;aa[2]=r[260];ab[2]=r[261];adst[2]=294;
av[3]=1;aa[3]=r[262];ab[3]=r[263];adst[3]=295;
av[4]=1;aa[4]=r[264];ab[4]=r[265];adst[4]=296;
av[5]=1;aa[5]=r[266];ab[5]=r[267];adst[5]=297;
av[6]=1;aa[6]=r[268];ab[6]=r[269];adst[6]=298;
av[7]=1;aa[7]=r[270];ab[7]=r[271];adst[7]=299;
av[8]=1;aa[8]=r[272];ab[8]=r[273];adst[8]=300;
av[9]=1;aa[9]=r[274];ab[9]=r[275];adst[9]=301;
av[10]=1;aa[10]=r[276];ab[10]=r[277];adst[10]=302;
av[11]=1;aa[11]=r[278];ab[11]=r[279];adst[11]=303;
end
12'd29:begin // A
kind=1;
av[0]=1;aa[0]=r[280];ab[0]=r[281];adst[0]=304;
av[1]=1;aa[1]=r[282];ab[1]=r[283];adst[1]=305;
av[2]=1;aa[2]=r[284];ab[2]=r[285];adst[2]=306;
av[3]=1;aa[3]=r[286];ab[3]=r[287];adst[3]=307;
av[4]=1;aa[4]=r[288];ab[4]=r[289];adst[4]=308;
av[5]=1;aa[5]=r[290];ab[5]=r[291];adst[5]=309;
end
12'd30:begin // A
kind=1;
av[0]=1;aa[0]=r[292];ab[0]=r[293];adst[0]=310;
av[1]=1;aa[1]=r[294];ab[1]=r[295];adst[1]=311;
av[2]=1;aa[2]=r[296];ab[2]=r[297];adst[2]=312;
av[3]=1;aa[3]=r[298];ab[3]=r[299];adst[3]=313;
av[4]=1;aa[4]=r[300];ab[4]=r[301];adst[4]=314;
av[5]=1;aa[5]=r[302];ab[5]=r[303];adst[5]=315;
av[6]=1;aa[6]=r[304];ab[6]=r[305];adst[6]=316;
av[7]=1;aa[7]=r[306];ab[7]=r[307];adst[7]=317;
av[8]=1;aa[8]=r[308];ab[8]=r[309];adst[8]=318;
end
12'd31:begin // M
kind=1;
mv[0]=1;ma[0]=r[310];mb[0]=r[20];mdst[0]=319;
mv[1]=1;ma[1]=r[311];mb[1]=r[21];mdst[1]=320;
mv[2]=1;ma[2]=r[312];mb[2]=r[22];mdst[2]=321;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=322;
mv[4]=1;ma[4]=r[310];mb[4]=r[24];mdst[4]=323;
mv[5]=1;ma[5]=r[311];mb[5]=r[25];mdst[5]=324;
mv[6]=1;ma[6]=r[312];mb[6]=r[26];mdst[6]=325;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=326;
mv[8]=1;ma[8]=r[310];mb[8]=r[28];mdst[8]=327;
mv[9]=1;ma[9]=r[311];mb[9]=r[29];mdst[9]=328;
mv[10]=1;ma[10]=r[312];mb[10]=r[30];mdst[10]=329;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=330;
end
12'd32:begin // M
kind=1;
mv[0]=1;ma[0]=r[313];mb[0]=r[20];mdst[0]=331;
mv[1]=1;ma[1]=r[314];mb[1]=r[21];mdst[1]=332;
mv[2]=1;ma[2]=r[315];mb[2]=r[22];mdst[2]=333;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=334;
mv[4]=1;ma[4]=r[313];mb[4]=r[24];mdst[4]=335;
mv[5]=1;ma[5]=r[314];mb[5]=r[25];mdst[5]=336;
mv[6]=1;ma[6]=r[315];mb[6]=r[26];mdst[6]=337;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=338;
mv[8]=1;ma[8]=r[313];mb[8]=r[28];mdst[8]=339;
mv[9]=1;ma[9]=r[314];mb[9]=r[29];mdst[9]=340;
mv[10]=1;ma[10]=r[315];mb[10]=r[30];mdst[10]=341;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=342;
end
12'd33:begin // M
kind=1;
mv[0]=1;ma[0]=r[316];mb[0]=r[20];mdst[0]=343;
mv[1]=1;ma[1]=r[317];mb[1]=r[21];mdst[1]=344;
mv[2]=1;ma[2]=r[318];mb[2]=r[22];mdst[2]=345;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=346;
mv[4]=1;ma[4]=r[316];mb[4]=r[24];mdst[4]=347;
mv[5]=1;ma[5]=r[317];mb[5]=r[25];mdst[5]=348;
mv[6]=1;ma[6]=r[318];mb[6]=r[26];mdst[6]=349;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=350;
mv[8]=1;ma[8]=r[316];mb[8]=r[28];mdst[8]=351;
mv[9]=1;ma[9]=r[317];mb[9]=r[29];mdst[9]=352;
mv[10]=1;ma[10]=r[318];mb[10]=r[30];mdst[10]=353;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=354;
end
12'd34:begin // A
kind=1;
av[0]=1;aa[0]=r[319];ab[0]=r[320];adst[0]=355;
av[1]=1;aa[1]=r[321];ab[1]=r[322];adst[1]=356;
av[2]=1;aa[2]=r[323];ab[2]=r[324];adst[2]=357;
av[3]=1;aa[3]=r[325];ab[3]=r[326];adst[3]=358;
av[4]=1;aa[4]=r[327];ab[4]=r[328];adst[4]=359;
av[5]=1;aa[5]=r[329];ab[5]=r[330];adst[5]=360;
av[6]=1;aa[6]=r[331];ab[6]=r[332];adst[6]=361;
av[7]=1;aa[7]=r[333];ab[7]=r[334];adst[7]=362;
av[8]=1;aa[8]=r[335];ab[8]=r[336];adst[8]=363;
av[9]=1;aa[9]=r[337];ab[9]=r[338];adst[9]=364;
av[10]=1;aa[10]=r[339];ab[10]=r[340];adst[10]=365;
av[11]=1;aa[11]=r[341];ab[11]=r[342];adst[11]=366;
end
12'd35:begin // A
kind=1;
av[0]=1;aa[0]=r[343];ab[0]=r[344];adst[0]=367;
av[1]=1;aa[1]=r[345];ab[1]=r[346];adst[1]=368;
av[2]=1;aa[2]=r[347];ab[2]=r[348];adst[2]=369;
av[3]=1;aa[3]=r[349];ab[3]=r[350];adst[3]=370;
av[4]=1;aa[4]=r[351];ab[4]=r[352];adst[4]=371;
av[5]=1;aa[5]=r[353];ab[5]=r[354];adst[5]=372;
end
12'd36:begin // A
kind=1;
av[0]=1;aa[0]=r[355];ab[0]=r[356];adst[0]=373;
av[1]=1;aa[1]=r[357];ab[1]=r[358];adst[1]=374;
av[2]=1;aa[2]=r[359];ab[2]=r[360];adst[2]=375;
av[3]=1;aa[3]=r[361];ab[3]=r[362];adst[3]=376;
av[4]=1;aa[4]=r[363];ab[4]=r[364];adst[4]=377;
av[5]=1;aa[5]=r[365];ab[5]=r[366];adst[5]=378;
av[6]=1;aa[6]=r[367];ab[6]=r[368];adst[6]=379;
av[7]=1;aa[7]=r[369];ab[7]=r[370];adst[7]=380;
av[8]=1;aa[8]=r[371];ab[8]=r[372];adst[8]=381;
end
12'd37:begin // M
kind=1;
mv[0]=1;ma[0]=r[128];mb[0]=32'h3c03126f;mdst[0]=382;
mv[1]=1;ma[1]=r[129];mb[1]=32'h3c03126f;mdst[1]=383;
mv[2]=1;ma[2]=r[130];mb[2]=32'h3c03126f;mdst[2]=384;
end
12'd38:begin // A
kind=1;
av[0]=1;aa[0]=r[14];ab[0]=r[0];adst[0]=385;
av[1]=1;aa[1]=r[15];ab[1]=r[1];adst[1]=386;
av[2]=1;aa[2]=r[16];ab[2]=r[2];adst[2]=387;
end
12'd39:begin // A
kind=1;
av[0]=1;aa[0]=r[385];ab[0]=r[382];adst[0]=388;
av[1]=1;aa[1]=r[386];ab[1]=r[383];adst[1]=389;
av[2]=1;aa[2]=r[387];ab[2]=r[384];adst[2]=390;
end
12'd40:begin // M
kind=1;
mv[0]=1;ma[0]=r[20];mb[0]=r[388];mdst[0]=391;
mv[1]=1;ma[1]=r[21];mb[1]=r[389];mdst[1]=392;
mv[2]=1;ma[2]=r[22];mb[2]=r[390];mdst[2]=393;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=394;
mv[4]=1;ma[4]=r[24];mb[4]=r[388];mdst[4]=395;
mv[5]=1;ma[5]=r[25];mb[5]=r[389];mdst[5]=396;
mv[6]=1;ma[6]=r[26];mb[6]=r[390];mdst[6]=397;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=398;
mv[8]=1;ma[8]=r[28];mb[8]=r[388];mdst[8]=399;
mv[9]=1;ma[9]=r[29];mb[9]=r[389];mdst[9]=400;
mv[10]=1;ma[10]=r[30];mb[10]=r[390];mdst[10]=401;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=402;
end
12'd41:begin // A
kind=1;
av[0]=1;aa[0]=r[391];ab[0]=r[392];adst[0]=403;
av[1]=1;aa[1]=r[393];ab[1]=r[394];adst[1]=404;
av[2]=1;aa[2]=r[395];ab[2]=r[396];adst[2]=405;
av[3]=1;aa[3]=r[397];ab[3]=r[398];adst[3]=406;
av[4]=1;aa[4]=r[399];ab[4]=r[400];adst[4]=407;
av[5]=1;aa[5]=r[401];ab[5]=r[402];adst[5]=408;
end
12'd42:begin // A
kind=1;
av[0]=1;aa[0]=r[403];ab[0]=r[404];adst[0]=409;
av[1]=1;aa[1]=r[405];ab[1]=r[406];adst[1]=410;
av[2]=1;aa[2]=r[407];ab[2]=r[408];adst[2]=411;
end
12'd43:begin // A
kind=1;
av[0]=1;aa[0]=r[409];ab[0]=r[23];adst[0]=412;
av[1]=1;aa[1]=r[410];ab[1]=r[27];adst[1]=413;
av[2]=1;aa[2]=r[411];ab[2]=r[31];adst[2]=414;
end
12'd44:begin // EXP
kind=3;special_op=3'd2;special_a={1'b1,r[10][30:0]};special_dst=415;
end
12'd45:begin // A
kind=1;
av[0]=1;aa[0]=32'h3f800000;ab[0]=r[415];adst[0]=416;
end
12'd46:begin // RECIP
kind=3;special_op=3'd0;special_a=r[416];special_dst=417;
end
12'd47:begin // M
kind=1;
mv[0]=1;ma[0]=r[415];mb[0]=r[417];mdst[0]=418;
end
12'd48:begin // COPY
kind=2;copy_dst=900;copy_value=r[412];
end
12'd49:begin // COPY
kind=2;copy_dst=901;copy_value=r[413];
end
12'd50:begin // COPY
kind=2;copy_dst=902;copy_value=r[414];
end
12'd51:begin // COPY
kind=2;copy_dst=903;copy_value=r[373];
end
12'd52:begin // COPY
kind=2;copy_dst=904;copy_value=r[374];
end
12'd53:begin // COPY
kind=2;copy_dst=905;copy_value=r[375];
end
12'd54:begin // COPY
kind=2;copy_dst=906;copy_value=r[377];
end
12'd55:begin // COPY
kind=2;copy_dst=907;copy_value=r[378];
end
12'd56:begin // COPY
kind=2;copy_dst=908;copy_value=r[381];
end
12'd57:begin // COPY
kind=2;copy_dst=909;copy_value=(r[10][31]?r[418]:r[417]);
end
12'd58:begin // COPY
kind=2;copy_dst=910;copy_value=r[11];
end
12'd59:begin // COPY
kind=2;copy_dst=911;copy_value=r[12];
end
12'd60:begin // COPY
kind=2;copy_dst=912;copy_value=r[13];
end
12'd61:begin // COPY
kind=2;copy_dst=920;copy_value=r[20];
end
12'd62:begin // COPY
kind=2;copy_dst=921;copy_value=r[24];
end
12'd63:begin // COPY
kind=2;copy_dst=922;copy_value=r[28];
end
12'd64:begin // COPY
kind=2;copy_dst=923;copy_value=r[21];
end
12'd65:begin // COPY
kind=2;copy_dst=924;copy_value=r[25];
end
12'd66:begin // COPY
kind=2;copy_dst=925;copy_value=r[29];
end
12'd67:begin // COPY
kind=2;copy_dst=926;copy_value=r[22];
end
12'd68:begin // COPY
kind=2;copy_dst=927;copy_value=r[26];
end
12'd69:begin // COPY
kind=2;copy_dst=928;copy_value=r[30];
end
default:kind=4;
endcase
4'd1:case(pc)
12'd0:begin // M
kind=1;
mv[0]=1;ma[0]=r[0];mb[0]=r[48];mdst[0]=128;
mv[1]=1;ma[1]=r[12];mb[1]=r[49];mdst[1]=129;
mv[2]=1;ma[2]=r[24];mb[2]=r[50];mdst[2]=130;
mv[3]=1;ma[3]=r[36];mb[3]=r[51];mdst[3]=131;
mv[4]=1;ma[4]=r[1];mb[4]=r[48];mdst[4]=132;
mv[5]=1;ma[5]=r[13];mb[5]=r[49];mdst[5]=133;
mv[6]=1;ma[6]=r[25];mb[6]=r[50];mdst[6]=134;
mv[7]=1;ma[7]=r[37];mb[7]=r[51];mdst[7]=135;
mv[8]=1;ma[8]=r[2];mb[8]=r[48];mdst[8]=136;
mv[9]=1;ma[9]=r[14];mb[9]=r[49];mdst[9]=137;
mv[10]=1;ma[10]=r[26];mb[10]=r[50];mdst[10]=138;
mv[11]=1;ma[11]=r[38];mb[11]=r[51];mdst[11]=139;
end
12'd1:begin // M
kind=1;
mv[0]=1;ma[0]=r[3];mb[0]=r[48];mdst[0]=140;
mv[1]=1;ma[1]=r[15];mb[1]=r[49];mdst[1]=141;
mv[2]=1;ma[2]=r[27];mb[2]=r[50];mdst[2]=142;
mv[3]=1;ma[3]=r[39];mb[3]=r[51];mdst[3]=143;
mv[4]=1;ma[4]=r[4];mb[4]=r[48];mdst[4]=144;
mv[5]=1;ma[5]=r[16];mb[5]=r[49];mdst[5]=145;
mv[6]=1;ma[6]=r[28];mb[6]=r[50];mdst[6]=146;
mv[7]=1;ma[7]=r[40];mb[7]=r[51];mdst[7]=147;
mv[8]=1;ma[8]=r[5];mb[8]=r[48];mdst[8]=148;
mv[9]=1;ma[9]=r[17];mb[9]=r[49];mdst[9]=149;
mv[10]=1;ma[10]=r[29];mb[10]=r[50];mdst[10]=150;
mv[11]=1;ma[11]=r[41];mb[11]=r[51];mdst[11]=151;
end
12'd2:begin // M
kind=1;
mv[0]=1;ma[0]=r[6];mb[0]=r[48];mdst[0]=152;
mv[1]=1;ma[1]=r[18];mb[1]=r[49];mdst[1]=153;
mv[2]=1;ma[2]=r[30];mb[2]=r[50];mdst[2]=154;
mv[3]=1;ma[3]=r[42];mb[3]=r[51];mdst[3]=155;
mv[4]=1;ma[4]=r[7];mb[4]=r[48];mdst[4]=156;
mv[5]=1;ma[5]=r[19];mb[5]=r[49];mdst[5]=157;
mv[6]=1;ma[6]=r[31];mb[6]=r[50];mdst[6]=158;
mv[7]=1;ma[7]=r[43];mb[7]=r[51];mdst[7]=159;
mv[8]=1;ma[8]=r[8];mb[8]=r[48];mdst[8]=160;
mv[9]=1;ma[9]=r[20];mb[9]=r[49];mdst[9]=161;
mv[10]=1;ma[10]=r[32];mb[10]=r[50];mdst[10]=162;
mv[11]=1;ma[11]=r[44];mb[11]=r[51];mdst[11]=163;
end
12'd3:begin // M
kind=1;
mv[0]=1;ma[0]=r[9];mb[0]=r[48];mdst[0]=164;
mv[1]=1;ma[1]=r[21];mb[1]=r[49];mdst[1]=165;
mv[2]=1;ma[2]=r[33];mb[2]=r[50];mdst[2]=166;
mv[3]=1;ma[3]=r[45];mb[3]=r[51];mdst[3]=167;
mv[4]=1;ma[4]=r[10];mb[4]=r[48];mdst[4]=168;
mv[5]=1;ma[5]=r[22];mb[5]=r[49];mdst[5]=169;
mv[6]=1;ma[6]=r[34];mb[6]=r[50];mdst[6]=170;
mv[7]=1;ma[7]=r[46];mb[7]=r[51];mdst[7]=171;
mv[8]=1;ma[8]=r[11];mb[8]=r[48];mdst[8]=172;
mv[9]=1;ma[9]=r[23];mb[9]=r[49];mdst[9]=173;
mv[10]=1;ma[10]=r[35];mb[10]=r[50];mdst[10]=174;
mv[11]=1;ma[11]=r[47];mb[11]=r[51];mdst[11]=175;
end
12'd4:begin // A
kind=1;
av[0]=1;aa[0]=r[128];ab[0]=r[129];adst[0]=176;
av[1]=1;aa[1]=r[130];ab[1]=r[131];adst[1]=177;
av[2]=1;aa[2]=r[132];ab[2]=r[133];adst[2]=178;
av[3]=1;aa[3]=r[134];ab[3]=r[135];adst[3]=179;
av[4]=1;aa[4]=r[136];ab[4]=r[137];adst[4]=180;
av[5]=1;aa[5]=r[138];ab[5]=r[139];adst[5]=181;
av[6]=1;aa[6]=r[140];ab[6]=r[141];adst[6]=182;
av[7]=1;aa[7]=r[142];ab[7]=r[143];adst[7]=183;
av[8]=1;aa[8]=r[144];ab[8]=r[145];adst[8]=184;
av[9]=1;aa[9]=r[146];ab[9]=r[147];adst[9]=185;
av[10]=1;aa[10]=r[148];ab[10]=r[149];adst[10]=186;
av[11]=1;aa[11]=r[150];ab[11]=r[151];adst[11]=187;
end
12'd5:begin // A
kind=1;
av[0]=1;aa[0]=r[152];ab[0]=r[153];adst[0]=188;
av[1]=1;aa[1]=r[154];ab[1]=r[155];adst[1]=189;
av[2]=1;aa[2]=r[156];ab[2]=r[157];adst[2]=190;
av[3]=1;aa[3]=r[158];ab[3]=r[159];adst[3]=191;
av[4]=1;aa[4]=r[160];ab[4]=r[161];adst[4]=192;
av[5]=1;aa[5]=r[162];ab[5]=r[163];adst[5]=193;
av[6]=1;aa[6]=r[164];ab[6]=r[165];adst[6]=194;
av[7]=1;aa[7]=r[166];ab[7]=r[167];adst[7]=195;
av[8]=1;aa[8]=r[168];ab[8]=r[169];adst[8]=196;
av[9]=1;aa[9]=r[170];ab[9]=r[171];adst[9]=197;
av[10]=1;aa[10]=r[172];ab[10]=r[173];adst[10]=198;
av[11]=1;aa[11]=r[174];ab[11]=r[175];adst[11]=199;
end
12'd6:begin // A
kind=1;
av[0]=1;aa[0]=r[176];ab[0]=r[177];adst[0]=200;
av[1]=1;aa[1]=r[178];ab[1]=r[179];adst[1]=201;
av[2]=1;aa[2]=r[180];ab[2]=r[181];adst[2]=202;
av[3]=1;aa[3]=r[182];ab[3]=r[183];adst[3]=203;
av[4]=1;aa[4]=r[184];ab[4]=r[185];adst[4]=204;
av[5]=1;aa[5]=r[186];ab[5]=r[187];adst[5]=205;
av[6]=1;aa[6]=r[188];ab[6]=r[189];adst[6]=206;
av[7]=1;aa[7]=r[190];ab[7]=r[191];adst[7]=207;
av[8]=1;aa[8]=r[192];ab[8]=r[193];adst[8]=208;
av[9]=1;aa[9]=r[194];ab[9]=r[195];adst[9]=209;
av[10]=1;aa[10]=r[196];ab[10]=r[197];adst[10]=210;
av[11]=1;aa[11]=r[198];ab[11]=r[199];adst[11]=211;
end
12'd7:begin // COPY
kind=2;copy_dst=900;copy_value=r[200];
end
12'd8:begin // COPY
kind=2;copy_dst=901;copy_value=r[201];
end
12'd9:begin // COPY
kind=2;copy_dst=902;copy_value=r[202];
end
12'd10:begin // COPY
kind=2;copy_dst=903;copy_value=r[203];
end
12'd11:begin // COPY
kind=2;copy_dst=904;copy_value=r[204];
end
12'd12:begin // COPY
kind=2;copy_dst=905;copy_value=r[205];
end
12'd13:begin // COPY
kind=2;copy_dst=906;copy_value=r[206];
end
12'd14:begin // COPY
kind=2;copy_dst=907;copy_value=r[207];
end
12'd15:begin // COPY
kind=2;copy_dst=908;copy_value=r[208];
end
12'd16:begin // COPY
kind=2;copy_dst=909;copy_value=r[209];
end
12'd17:begin // COPY
kind=2;copy_dst=910;copy_value=r[210];
end
12'd18:begin // COPY
kind=2;copy_dst=911;copy_value=r[211];
end
default:kind=4;
endcase
4'd2:case(pc)
12'd0:begin // M
kind=1;
mv[0]=1;ma[0]=r[0];mb[0]=r[72];mdst[0]=128;
mv[1]=1;ma[1]=r[1];mb[1]=r[72];mdst[1]=129;
mv[2]=1;ma[2]=r[2];mb[2]=r[72];mdst[2]=130;
mv[3]=1;ma[3]=r[3];mb[3]=r[72];mdst[3]=131;
mv[4]=1;ma[4]=r[4];mb[4]=r[72];mdst[4]=132;
mv[5]=1;ma[5]=r[5];mb[5]=r[72];mdst[5]=133;
mv[6]=1;ma[6]=r[6];mb[6]=r[72];mdst[6]=134;
mv[7]=1;ma[7]=r[7];mb[7]=r[72];mdst[7]=135;
mv[8]=1;ma[8]=r[8];mb[8]=r[72];mdst[8]=136;
mv[9]=1;ma[9]=r[9];mb[9]=r[72];mdst[9]=137;
mv[10]=1;ma[10]=r[10];mb[10]=r[72];mdst[10]=138;
mv[11]=1;ma[11]=r[11];mb[11]=r[72];mdst[11]=139;
end
12'd1:begin // M
kind=1;
mv[0]=1;ma[0]=r[12];mb[0]=r[72];mdst[0]=140;
mv[1]=1;ma[1]=r[13];mb[1]=r[72];mdst[1]=141;
mv[2]=1;ma[2]=r[14];mb[2]=r[72];mdst[2]=142;
mv[3]=1;ma[3]=r[15];mb[3]=r[72];mdst[3]=143;
mv[4]=1;ma[4]=r[16];mb[4]=r[72];mdst[4]=144;
mv[5]=1;ma[5]=r[17];mb[5]=r[72];mdst[5]=145;
mv[6]=1;ma[6]=r[18];mb[6]=r[72];mdst[6]=146;
mv[7]=1;ma[7]=r[19];mb[7]=r[72];mdst[7]=147;
mv[8]=1;ma[8]=r[20];mb[8]=r[72];mdst[8]=148;
mv[9]=1;ma[9]=r[21];mb[9]=r[72];mdst[9]=149;
mv[10]=1;ma[10]=r[22];mb[10]=r[72];mdst[10]=150;
mv[11]=1;ma[11]=r[23];mb[11]=r[72];mdst[11]=151;
end
12'd2:begin // M
kind=1;
mv[0]=1;ma[0]=r[24];mb[0]=r[72];mdst[0]=152;
mv[1]=1;ma[1]=r[25];mb[1]=r[72];mdst[1]=153;
mv[2]=1;ma[2]=r[26];mb[2]=r[72];mdst[2]=154;
mv[3]=1;ma[3]=r[27];mb[3]=r[72];mdst[3]=155;
mv[4]=1;ma[4]=r[28];mb[4]=r[72];mdst[4]=156;
mv[5]=1;ma[5]=r[29];mb[5]=r[72];mdst[5]=157;
mv[6]=1;ma[6]=r[30];mb[6]=r[72];mdst[6]=158;
mv[7]=1;ma[7]=r[31];mb[7]=r[72];mdst[7]=159;
mv[8]=1;ma[8]=r[32];mb[8]=r[72];mdst[8]=160;
mv[9]=1;ma[9]=r[33];mb[9]=r[72];mdst[9]=161;
mv[10]=1;ma[10]=r[34];mb[10]=r[72];mdst[10]=162;
mv[11]=1;ma[11]=r[35];mb[11]=r[72];mdst[11]=163;
end
12'd3:begin // M
kind=1;
mv[0]=1;ma[0]=r[36];mb[0]=r[73];mdst[0]=164;
mv[1]=1;ma[1]=r[37];mb[1]=r[73];mdst[1]=165;
mv[2]=1;ma[2]=r[38];mb[2]=r[73];mdst[2]=166;
mv[3]=1;ma[3]=r[39];mb[3]=r[73];mdst[3]=167;
mv[4]=1;ma[4]=r[40];mb[4]=r[73];mdst[4]=168;
mv[5]=1;ma[5]=r[41];mb[5]=r[73];mdst[5]=169;
mv[6]=1;ma[6]=r[42];mb[6]=r[73];mdst[6]=170;
mv[7]=1;ma[7]=r[43];mb[7]=r[73];mdst[7]=171;
mv[8]=1;ma[8]=r[44];mb[8]=r[73];mdst[8]=172;
mv[9]=1;ma[9]=r[45];mb[9]=r[73];mdst[9]=173;
mv[10]=1;ma[10]=r[46];mb[10]=r[73];mdst[10]=174;
mv[11]=1;ma[11]=r[47];mb[11]=r[73];mdst[11]=175;
end
12'd4:begin // M
kind=1;
mv[0]=1;ma[0]=r[48];mb[0]=r[73];mdst[0]=176;
mv[1]=1;ma[1]=r[49];mb[1]=r[73];mdst[1]=177;
mv[2]=1;ma[2]=r[50];mb[2]=r[73];mdst[2]=178;
mv[3]=1;ma[3]=r[51];mb[3]=r[73];mdst[3]=179;
mv[4]=1;ma[4]=r[52];mb[4]=r[73];mdst[4]=180;
mv[5]=1;ma[5]=r[53];mb[5]=r[73];mdst[5]=181;
mv[6]=1;ma[6]=r[54];mb[6]=r[73];mdst[6]=182;
mv[7]=1;ma[7]=r[55];mb[7]=r[73];mdst[7]=183;
mv[8]=1;ma[8]=r[56];mb[8]=r[73];mdst[8]=184;
mv[9]=1;ma[9]=r[57];mb[9]=r[73];mdst[9]=185;
mv[10]=1;ma[10]=r[58];mb[10]=r[73];mdst[10]=186;
mv[11]=1;ma[11]=r[59];mb[11]=r[73];mdst[11]=187;
end
12'd5:begin // M
kind=1;
mv[0]=1;ma[0]=r[60];mb[0]=r[73];mdst[0]=188;
mv[1]=1;ma[1]=r[61];mb[1]=r[73];mdst[1]=189;
mv[2]=1;ma[2]=r[62];mb[2]=r[73];mdst[2]=190;
mv[3]=1;ma[3]=r[63];mb[3]=r[73];mdst[3]=191;
mv[4]=1;ma[4]=r[64];mb[4]=r[73];mdst[4]=192;
mv[5]=1;ma[5]=r[65];mb[5]=r[73];mdst[5]=193;
mv[6]=1;ma[6]=r[66];mb[6]=r[73];mdst[6]=194;
mv[7]=1;ma[7]=r[67];mb[7]=r[73];mdst[7]=195;
mv[8]=1;ma[8]=r[68];mb[8]=r[73];mdst[8]=196;
mv[9]=1;ma[9]=r[69];mb[9]=r[73];mdst[9]=197;
mv[10]=1;ma[10]=r[70];mb[10]=r[73];mdst[10]=198;
mv[11]=1;ma[11]=r[71];mb[11]=r[73];mdst[11]=199;
end
12'd6:begin // A
kind=1;
av[0]=1;aa[0]=r[128];ab[0]=r[164];adst[0]=200;
av[1]=1;aa[1]=r[129];ab[1]=r[165];adst[1]=201;
av[2]=1;aa[2]=r[130];ab[2]=r[166];adst[2]=202;
av[3]=1;aa[3]=r[131];ab[3]=r[167];adst[3]=203;
av[4]=1;aa[4]=r[132];ab[4]=r[168];adst[4]=204;
av[5]=1;aa[5]=r[133];ab[5]=r[169];adst[5]=205;
av[6]=1;aa[6]=r[134];ab[6]=r[170];adst[6]=206;
av[7]=1;aa[7]=r[135];ab[7]=r[171];adst[7]=207;
av[8]=1;aa[8]=r[136];ab[8]=r[172];adst[8]=208;
av[9]=1;aa[9]=r[137];ab[9]=r[173];adst[9]=209;
av[10]=1;aa[10]=r[138];ab[10]=r[174];adst[10]=210;
av[11]=1;aa[11]=r[139];ab[11]=r[175];adst[11]=211;
end
12'd7:begin // A
kind=1;
av[0]=1;aa[0]=r[140];ab[0]=r[176];adst[0]=212;
av[1]=1;aa[1]=r[141];ab[1]=r[177];adst[1]=213;
av[2]=1;aa[2]=r[142];ab[2]=r[178];adst[2]=214;
av[3]=1;aa[3]=r[143];ab[3]=r[179];adst[3]=215;
av[4]=1;aa[4]=r[144];ab[4]=r[180];adst[4]=216;
av[5]=1;aa[5]=r[145];ab[5]=r[181];adst[5]=217;
av[6]=1;aa[6]=r[146];ab[6]=r[182];adst[6]=218;
av[7]=1;aa[7]=r[147];ab[7]=r[183];adst[7]=219;
av[8]=1;aa[8]=r[148];ab[8]=r[184];adst[8]=220;
av[9]=1;aa[9]=r[149];ab[9]=r[185];adst[9]=221;
av[10]=1;aa[10]=r[150];ab[10]=r[186];adst[10]=222;
av[11]=1;aa[11]=r[151];ab[11]=r[187];adst[11]=223;
end
12'd8:begin // A
kind=1;
av[0]=1;aa[0]=r[152];ab[0]=r[188];adst[0]=224;
av[1]=1;aa[1]=r[153];ab[1]=r[189];adst[1]=225;
av[2]=1;aa[2]=r[154];ab[2]=r[190];adst[2]=226;
av[3]=1;aa[3]=r[155];ab[3]=r[191];adst[3]=227;
av[4]=1;aa[4]=r[156];ab[4]=r[192];adst[4]=228;
av[5]=1;aa[5]=r[157];ab[5]=r[193];adst[5]=229;
av[6]=1;aa[6]=r[158];ab[6]=r[194];adst[6]=230;
av[7]=1;aa[7]=r[159];ab[7]=r[195];adst[7]=231;
av[8]=1;aa[8]=r[160];ab[8]=r[196];adst[8]=232;
av[9]=1;aa[9]=r[161];ab[9]=r[197];adst[9]=233;
av[10]=1;aa[10]=r[162];ab[10]=r[198];adst[10]=234;
av[11]=1;aa[11]=r[163];ab[11]=r[199];adst[11]=235;
end
12'd9:begin // COPY
kind=2;copy_dst=900;copy_value=r[200];
end
12'd10:begin // COPY
kind=2;copy_dst=901;copy_value=r[201];
end
12'd11:begin // COPY
kind=2;copy_dst=902;copy_value=r[202];
end
12'd12:begin // COPY
kind=2;copy_dst=903;copy_value=r[203];
end
12'd13:begin // COPY
kind=2;copy_dst=904;copy_value=r[204];
end
12'd14:begin // COPY
kind=2;copy_dst=905;copy_value=r[205];
end
12'd15:begin // COPY
kind=2;copy_dst=906;copy_value=r[206];
end
12'd16:begin // COPY
kind=2;copy_dst=907;copy_value=r[207];
end
12'd17:begin // COPY
kind=2;copy_dst=908;copy_value=r[208];
end
12'd18:begin // COPY
kind=2;copy_dst=909;copy_value=r[209];
end
12'd19:begin // COPY
kind=2;copy_dst=910;copy_value=r[210];
end
12'd20:begin // COPY
kind=2;copy_dst=911;copy_value=r[211];
end
12'd21:begin // COPY
kind=2;copy_dst=912;copy_value=r[212];
end
12'd22:begin // COPY
kind=2;copy_dst=913;copy_value=r[213];
end
12'd23:begin // COPY
kind=2;copy_dst=914;copy_value=r[214];
end
12'd24:begin // COPY
kind=2;copy_dst=915;copy_value=r[215];
end
12'd25:begin // COPY
kind=2;copy_dst=916;copy_value=r[216];
end
12'd26:begin // COPY
kind=2;copy_dst=917;copy_value=r[217];
end
12'd27:begin // COPY
kind=2;copy_dst=918;copy_value=r[218];
end
12'd28:begin // COPY
kind=2;copy_dst=919;copy_value=r[219];
end
12'd29:begin // COPY
kind=2;copy_dst=920;copy_value=r[220];
end
12'd30:begin // COPY
kind=2;copy_dst=921;copy_value=r[221];
end
12'd31:begin // COPY
kind=2;copy_dst=922;copy_value=r[222];
end
12'd32:begin // COPY
kind=2;copy_dst=923;copy_value=r[223];
end
12'd33:begin // COPY
kind=2;copy_dst=924;copy_value=r[224];
end
12'd34:begin // COPY
kind=2;copy_dst=925;copy_value=r[225];
end
12'd35:begin // COPY
kind=2;copy_dst=926;copy_value=r[226];
end
12'd36:begin // COPY
kind=2;copy_dst=927;copy_value=r[227];
end
12'd37:begin // COPY
kind=2;copy_dst=928;copy_value=r[228];
end
12'd38:begin // COPY
kind=2;copy_dst=929;copy_value=r[229];
end
12'd39:begin // COPY
kind=2;copy_dst=930;copy_value=r[230];
end
12'd40:begin // COPY
kind=2;copy_dst=931;copy_value=r[231];
end
12'd41:begin // COPY
kind=2;copy_dst=932;copy_value=r[232];
end
12'd42:begin // COPY
kind=2;copy_dst=933;copy_value=r[233];
end
12'd43:begin // COPY
kind=2;copy_dst=934;copy_value=r[234];
end
12'd44:begin // COPY
kind=2;copy_dst=935;copy_value=r[235];
end
default:kind=4;
endcase
4'd3:case(pc)
12'd0:begin // COPY
kind=2;copy_dst=128;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?r[4]:r[0]);
end
12'd1:begin // COPY
kind=2;copy_dst=129;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?r[0]:r[4]);
end
12'd2:begin // COPY
kind=2;copy_dst=130;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?r[5]:r[1]);
end
12'd3:begin // COPY
kind=2;copy_dst=131;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?r[1]:r[5]);
end
12'd4:begin // COPY
kind=2;copy_dst=132;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?r[6]:r[2]);
end
12'd5:begin // COPY
kind=2;copy_dst=133;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?r[2]:r[6]);
end
12'd6:begin // COPY
kind=2;copy_dst=134;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?r[7]:r[3]);
end
12'd7:begin // COPY
kind=2;copy_dst=135;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?r[3]:r[7]);
end
12'd8:begin // COPY
kind=2;copy_dst=136;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?32'h00000000:32'h3f800000);
end
12'd9:begin // COPY
kind=2;copy_dst=137;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?32'h3f800000:32'h00000000);
end
12'd10:begin // COPY
kind=2;copy_dst=138;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?32'h3f800000:32'h00000000);
end
12'd11:begin // COPY
kind=2;copy_dst=139;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?32'h00000000:32'h3f800000);
end
12'd12:begin // COPY
kind=2;copy_dst=140;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?32'h00000000:32'h00000000);
end
12'd13:begin // COPY
kind=2;copy_dst=141;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?32'h00000000:32'h00000000);
end
12'd14:begin // COPY
kind=2;copy_dst=142;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?32'h00000000:32'h00000000);
end
12'd15:begin // COPY
kind=2;copy_dst=143;copy_value=(((r[0]&32'h7fffffff)<(r[4]&32'h7fffffff))?32'h00000000:32'h00000000);
end
12'd16:begin // COPY
kind=2;copy_dst=144;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?r[8]:r[128]);
end
12'd17:begin // COPY
kind=2;copy_dst=145;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?r[128]:r[8]);
end
12'd18:begin // COPY
kind=2;copy_dst=146;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?r[9]:r[130]);
end
12'd19:begin // COPY
kind=2;copy_dst=147;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?r[130]:r[9]);
end
12'd20:begin // COPY
kind=2;copy_dst=148;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?r[10]:r[132]);
end
12'd21:begin // COPY
kind=2;copy_dst=149;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?r[132]:r[10]);
end
12'd22:begin // COPY
kind=2;copy_dst=150;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?r[11]:r[134]);
end
12'd23:begin // COPY
kind=2;copy_dst=151;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?r[134]:r[11]);
end
12'd24:begin // COPY
kind=2;copy_dst=152;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?32'h00000000:r[136]);
end
12'd25:begin // COPY
kind=2;copy_dst=153;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?r[136]:32'h00000000);
end
12'd26:begin // COPY
kind=2;copy_dst=154;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?32'h00000000:r[138]);
end
12'd27:begin // COPY
kind=2;copy_dst=155;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?r[138]:32'h00000000);
end
12'd28:begin // COPY
kind=2;copy_dst=156;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?32'h3f800000:r[140]);
end
12'd29:begin // COPY
kind=2;copy_dst=157;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?r[140]:32'h3f800000);
end
12'd30:begin // COPY
kind=2;copy_dst=158;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?32'h00000000:r[142]);
end
12'd31:begin // COPY
kind=2;copy_dst=159;copy_value=(((r[128]&32'h7fffffff)<(r[8]&32'h7fffffff))?r[142]:32'h00000000);
end
12'd32:begin // COPY
kind=2;copy_dst=160;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?r[12]:r[144]);
end
12'd33:begin // COPY
kind=2;copy_dst=161;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?r[144]:r[12]);
end
12'd34:begin // COPY
kind=2;copy_dst=162;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?r[13]:r[146]);
end
12'd35:begin // COPY
kind=2;copy_dst=163;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?r[146]:r[13]);
end
12'd36:begin // COPY
kind=2;copy_dst=164;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?r[14]:r[148]);
end
12'd37:begin // COPY
kind=2;copy_dst=165;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?r[148]:r[14]);
end
12'd38:begin // COPY
kind=2;copy_dst=166;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?r[15]:r[150]);
end
12'd39:begin // COPY
kind=2;copy_dst=167;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?r[150]:r[15]);
end
12'd40:begin // COPY
kind=2;copy_dst=168;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?32'h00000000:r[152]);
end
12'd41:begin // COPY
kind=2;copy_dst=169;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?r[152]:32'h00000000);
end
12'd42:begin // COPY
kind=2;copy_dst=170;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?32'h00000000:r[154]);
end
12'd43:begin // COPY
kind=2;copy_dst=171;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?r[154]:32'h00000000);
end
12'd44:begin // COPY
kind=2;copy_dst=172;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?32'h00000000:r[156]);
end
12'd45:begin // COPY
kind=2;copy_dst=173;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?r[156]:32'h00000000);
end
12'd46:begin // COPY
kind=2;copy_dst=174;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?32'h3f800000:r[158]);
end
12'd47:begin // COPY
kind=2;copy_dst=175;copy_value=(((r[144]&32'h7fffffff)<(r[12]&32'h7fffffff))?r[158]:32'h3f800000);
end
12'd48:begin // RECIP
kind=3;special_op=3'd0;special_a=r[160];special_dst=176;
end
12'd49:begin // M
kind=1;
mv[0]=1;ma[0]=r[160];mb[0]=r[176];mdst[0]=177;
mv[1]=1;ma[1]=r[162];mb[1]=r[176];mdst[1]=178;
mv[2]=1;ma[2]=r[164];mb[2]=r[176];mdst[2]=179;
mv[3]=1;ma[3]=r[166];mb[3]=r[176];mdst[3]=180;
mv[4]=1;ma[4]=r[168];mb[4]=r[176];mdst[4]=181;
mv[5]=1;ma[5]=r[170];mb[5]=r[176];mdst[5]=182;
mv[6]=1;ma[6]=r[172];mb[6]=r[176];mdst[6]=183;
mv[7]=1;ma[7]=r[174];mb[7]=r[176];mdst[7]=184;
end
12'd50:begin // M
kind=1;
mv[0]=1;ma[0]=r[177];mb[0]=r[129];mdst[0]=185;
mv[1]=1;ma[1]=r[178];mb[1]=r[129];mdst[1]=186;
mv[2]=1;ma[2]=r[179];mb[2]=r[129];mdst[2]=187;
mv[3]=1;ma[3]=r[180];mb[3]=r[129];mdst[3]=188;
mv[4]=1;ma[4]=r[181];mb[4]=r[129];mdst[4]=189;
mv[5]=1;ma[5]=r[182];mb[5]=r[129];mdst[5]=190;
mv[6]=1;ma[6]=r[183];mb[6]=r[129];mdst[6]=191;
mv[7]=1;ma[7]=r[184];mb[7]=r[129];mdst[7]=192;
end
12'd51:begin // A
kind=1;
av[0]=1;aa[0]=r[129];ab[0]=(r[185]^32'h80000000);adst[0]=193;
av[1]=1;aa[1]=r[131];ab[1]=(r[186]^32'h80000000);adst[1]=194;
av[2]=1;aa[2]=r[133];ab[2]=(r[187]^32'h80000000);adst[2]=195;
av[3]=1;aa[3]=r[135];ab[3]=(r[188]^32'h80000000);adst[3]=196;
av[4]=1;aa[4]=r[137];ab[4]=(r[189]^32'h80000000);adst[4]=197;
av[5]=1;aa[5]=r[139];ab[5]=(r[190]^32'h80000000);adst[5]=198;
av[6]=1;aa[6]=r[141];ab[6]=(r[191]^32'h80000000);adst[6]=199;
av[7]=1;aa[7]=r[143];ab[7]=(r[192]^32'h80000000);adst[7]=200;
end
12'd52:begin // M
kind=1;
mv[0]=1;ma[0]=r[177];mb[0]=r[145];mdst[0]=201;
mv[1]=1;ma[1]=r[178];mb[1]=r[145];mdst[1]=202;
mv[2]=1;ma[2]=r[179];mb[2]=r[145];mdst[2]=203;
mv[3]=1;ma[3]=r[180];mb[3]=r[145];mdst[3]=204;
mv[4]=1;ma[4]=r[181];mb[4]=r[145];mdst[4]=205;
mv[5]=1;ma[5]=r[182];mb[5]=r[145];mdst[5]=206;
mv[6]=1;ma[6]=r[183];mb[6]=r[145];mdst[6]=207;
mv[7]=1;ma[7]=r[184];mb[7]=r[145];mdst[7]=208;
end
12'd53:begin // A
kind=1;
av[0]=1;aa[0]=r[145];ab[0]=(r[201]^32'h80000000);adst[0]=209;
av[1]=1;aa[1]=r[147];ab[1]=(r[202]^32'h80000000);adst[1]=210;
av[2]=1;aa[2]=r[149];ab[2]=(r[203]^32'h80000000);adst[2]=211;
av[3]=1;aa[3]=r[151];ab[3]=(r[204]^32'h80000000);adst[3]=212;
av[4]=1;aa[4]=r[153];ab[4]=(r[205]^32'h80000000);adst[4]=213;
av[5]=1;aa[5]=r[155];ab[5]=(r[206]^32'h80000000);adst[5]=214;
av[6]=1;aa[6]=r[157];ab[6]=(r[207]^32'h80000000);adst[6]=215;
av[7]=1;aa[7]=r[159];ab[7]=(r[208]^32'h80000000);adst[7]=216;
end
12'd54:begin // M
kind=1;
mv[0]=1;ma[0]=r[177];mb[0]=r[161];mdst[0]=217;
mv[1]=1;ma[1]=r[178];mb[1]=r[161];mdst[1]=218;
mv[2]=1;ma[2]=r[179];mb[2]=r[161];mdst[2]=219;
mv[3]=1;ma[3]=r[180];mb[3]=r[161];mdst[3]=220;
mv[4]=1;ma[4]=r[181];mb[4]=r[161];mdst[4]=221;
mv[5]=1;ma[5]=r[182];mb[5]=r[161];mdst[5]=222;
mv[6]=1;ma[6]=r[183];mb[6]=r[161];mdst[6]=223;
mv[7]=1;ma[7]=r[184];mb[7]=r[161];mdst[7]=224;
end
12'd55:begin // A
kind=1;
av[0]=1;aa[0]=r[161];ab[0]=(r[217]^32'h80000000);adst[0]=225;
av[1]=1;aa[1]=r[163];ab[1]=(r[218]^32'h80000000);adst[1]=226;
av[2]=1;aa[2]=r[165];ab[2]=(r[219]^32'h80000000);adst[2]=227;
av[3]=1;aa[3]=r[167];ab[3]=(r[220]^32'h80000000);adst[3]=228;
av[4]=1;aa[4]=r[169];ab[4]=(r[221]^32'h80000000);adst[4]=229;
av[5]=1;aa[5]=r[171];ab[5]=(r[222]^32'h80000000);adst[5]=230;
av[6]=1;aa[6]=r[173];ab[6]=(r[223]^32'h80000000);adst[6]=231;
av[7]=1;aa[7]=r[175];ab[7]=(r[224]^32'h80000000);adst[7]=232;
end
12'd56:begin // COPY
kind=2;copy_dst=233;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[209]:r[193]);
end
12'd57:begin // COPY
kind=2;copy_dst=234;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[193]:r[209]);
end
12'd58:begin // COPY
kind=2;copy_dst=235;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[210]:r[194]);
end
12'd59:begin // COPY
kind=2;copy_dst=236;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[194]:r[210]);
end
12'd60:begin // COPY
kind=2;copy_dst=237;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[211]:r[195]);
end
12'd61:begin // COPY
kind=2;copy_dst=238;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[195]:r[211]);
end
12'd62:begin // COPY
kind=2;copy_dst=239;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[212]:r[196]);
end
12'd63:begin // COPY
kind=2;copy_dst=240;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[196]:r[212]);
end
12'd64:begin // COPY
kind=2;copy_dst=241;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[213]:r[197]);
end
12'd65:begin // COPY
kind=2;copy_dst=242;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[197]:r[213]);
end
12'd66:begin // COPY
kind=2;copy_dst=243;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[214]:r[198]);
end
12'd67:begin // COPY
kind=2;copy_dst=244;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[198]:r[214]);
end
12'd68:begin // COPY
kind=2;copy_dst=245;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[215]:r[199]);
end
12'd69:begin // COPY
kind=2;copy_dst=246;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[199]:r[215]);
end
12'd70:begin // COPY
kind=2;copy_dst=247;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[216]:r[200]);
end
12'd71:begin // COPY
kind=2;copy_dst=248;copy_value=(((r[194]&32'h7fffffff)<(r[210]&32'h7fffffff))?r[200]:r[216]);
end
12'd72:begin // COPY
kind=2;copy_dst=249;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[225]:r[233]);
end
12'd73:begin // COPY
kind=2;copy_dst=250;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[233]:r[225]);
end
12'd74:begin // COPY
kind=2;copy_dst=251;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[226]:r[235]);
end
12'd75:begin // COPY
kind=2;copy_dst=252;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[235]:r[226]);
end
12'd76:begin // COPY
kind=2;copy_dst=253;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[227]:r[237]);
end
12'd77:begin // COPY
kind=2;copy_dst=254;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[237]:r[227]);
end
12'd78:begin // COPY
kind=2;copy_dst=255;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[228]:r[239]);
end
12'd79:begin // COPY
kind=2;copy_dst=256;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[239]:r[228]);
end
12'd80:begin // COPY
kind=2;copy_dst=257;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[229]:r[241]);
end
12'd81:begin // COPY
kind=2;copy_dst=258;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[241]:r[229]);
end
12'd82:begin // COPY
kind=2;copy_dst=259;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[230]:r[243]);
end
12'd83:begin // COPY
kind=2;copy_dst=260;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[243]:r[230]);
end
12'd84:begin // COPY
kind=2;copy_dst=261;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[231]:r[245]);
end
12'd85:begin // COPY
kind=2;copy_dst=262;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[245]:r[231]);
end
12'd86:begin // COPY
kind=2;copy_dst=263;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[232]:r[247]);
end
12'd87:begin // COPY
kind=2;copy_dst=264;copy_value=(((r[235]&32'h7fffffff)<(r[226]&32'h7fffffff))?r[247]:r[232]);
end
12'd88:begin // RECIP
kind=3;special_op=3'd0;special_a=r[251];special_dst=265;
end
12'd89:begin // M
kind=1;
mv[0]=1;ma[0]=r[249];mb[0]=r[265];mdst[0]=266;
mv[1]=1;ma[1]=r[251];mb[1]=r[265];mdst[1]=267;
mv[2]=1;ma[2]=r[253];mb[2]=r[265];mdst[2]=268;
mv[3]=1;ma[3]=r[255];mb[3]=r[265];mdst[3]=269;
mv[4]=1;ma[4]=r[257];mb[4]=r[265];mdst[4]=270;
mv[5]=1;ma[5]=r[259];mb[5]=r[265];mdst[5]=271;
mv[6]=1;ma[6]=r[261];mb[6]=r[265];mdst[6]=272;
mv[7]=1;ma[7]=r[263];mb[7]=r[265];mdst[7]=273;
end
12'd90:begin // M
kind=1;
mv[0]=1;ma[0]=r[266];mb[0]=r[178];mdst[0]=274;
mv[1]=1;ma[1]=r[267];mb[1]=r[178];mdst[1]=275;
mv[2]=1;ma[2]=r[268];mb[2]=r[178];mdst[2]=276;
mv[3]=1;ma[3]=r[269];mb[3]=r[178];mdst[3]=277;
mv[4]=1;ma[4]=r[270];mb[4]=r[178];mdst[4]=278;
mv[5]=1;ma[5]=r[271];mb[5]=r[178];mdst[5]=279;
mv[6]=1;ma[6]=r[272];mb[6]=r[178];mdst[6]=280;
mv[7]=1;ma[7]=r[273];mb[7]=r[178];mdst[7]=281;
end
12'd91:begin // A
kind=1;
av[0]=1;aa[0]=r[177];ab[0]=(r[274]^32'h80000000);adst[0]=282;
av[1]=1;aa[1]=r[178];ab[1]=(r[275]^32'h80000000);adst[1]=283;
av[2]=1;aa[2]=r[179];ab[2]=(r[276]^32'h80000000);adst[2]=284;
av[3]=1;aa[3]=r[180];ab[3]=(r[277]^32'h80000000);adst[3]=285;
av[4]=1;aa[4]=r[181];ab[4]=(r[278]^32'h80000000);adst[4]=286;
av[5]=1;aa[5]=r[182];ab[5]=(r[279]^32'h80000000);adst[5]=287;
av[6]=1;aa[6]=r[183];ab[6]=(r[280]^32'h80000000);adst[6]=288;
av[7]=1;aa[7]=r[184];ab[7]=(r[281]^32'h80000000);adst[7]=289;
end
12'd92:begin // M
kind=1;
mv[0]=1;ma[0]=r[266];mb[0]=r[236];mdst[0]=290;
mv[1]=1;ma[1]=r[267];mb[1]=r[236];mdst[1]=291;
mv[2]=1;ma[2]=r[268];mb[2]=r[236];mdst[2]=292;
mv[3]=1;ma[3]=r[269];mb[3]=r[236];mdst[3]=293;
mv[4]=1;ma[4]=r[270];mb[4]=r[236];mdst[4]=294;
mv[5]=1;ma[5]=r[271];mb[5]=r[236];mdst[5]=295;
mv[6]=1;ma[6]=r[272];mb[6]=r[236];mdst[6]=296;
mv[7]=1;ma[7]=r[273];mb[7]=r[236];mdst[7]=297;
end
12'd93:begin // A
kind=1;
av[0]=1;aa[0]=r[234];ab[0]=(r[290]^32'h80000000);adst[0]=298;
av[1]=1;aa[1]=r[236];ab[1]=(r[291]^32'h80000000);adst[1]=299;
av[2]=1;aa[2]=r[238];ab[2]=(r[292]^32'h80000000);adst[2]=300;
av[3]=1;aa[3]=r[240];ab[3]=(r[293]^32'h80000000);adst[3]=301;
av[4]=1;aa[4]=r[242];ab[4]=(r[294]^32'h80000000);adst[4]=302;
av[5]=1;aa[5]=r[244];ab[5]=(r[295]^32'h80000000);adst[5]=303;
av[6]=1;aa[6]=r[246];ab[6]=(r[296]^32'h80000000);adst[6]=304;
av[7]=1;aa[7]=r[248];ab[7]=(r[297]^32'h80000000);adst[7]=305;
end
12'd94:begin // M
kind=1;
mv[0]=1;ma[0]=r[266];mb[0]=r[252];mdst[0]=306;
mv[1]=1;ma[1]=r[267];mb[1]=r[252];mdst[1]=307;
mv[2]=1;ma[2]=r[268];mb[2]=r[252];mdst[2]=308;
mv[3]=1;ma[3]=r[269];mb[3]=r[252];mdst[3]=309;
mv[4]=1;ma[4]=r[270];mb[4]=r[252];mdst[4]=310;
mv[5]=1;ma[5]=r[271];mb[5]=r[252];mdst[5]=311;
mv[6]=1;ma[6]=r[272];mb[6]=r[252];mdst[6]=312;
mv[7]=1;ma[7]=r[273];mb[7]=r[252];mdst[7]=313;
end
12'd95:begin // A
kind=1;
av[0]=1;aa[0]=r[250];ab[0]=(r[306]^32'h80000000);adst[0]=314;
av[1]=1;aa[1]=r[252];ab[1]=(r[307]^32'h80000000);adst[1]=315;
av[2]=1;aa[2]=r[254];ab[2]=(r[308]^32'h80000000);adst[2]=316;
av[3]=1;aa[3]=r[256];ab[3]=(r[309]^32'h80000000);adst[3]=317;
av[4]=1;aa[4]=r[258];ab[4]=(r[310]^32'h80000000);adst[4]=318;
av[5]=1;aa[5]=r[260];ab[5]=(r[311]^32'h80000000);adst[5]=319;
av[6]=1;aa[6]=r[262];ab[6]=(r[312]^32'h80000000);adst[6]=320;
av[7]=1;aa[7]=r[264];ab[7]=(r[313]^32'h80000000);adst[7]=321;
end
12'd96:begin // COPY
kind=2;copy_dst=322;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[314]:r[298]);
end
12'd97:begin // COPY
kind=2;copy_dst=323;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[298]:r[314]);
end
12'd98:begin // COPY
kind=2;copy_dst=324;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[315]:r[299]);
end
12'd99:begin // COPY
kind=2;copy_dst=325;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[299]:r[315]);
end
12'd100:begin // COPY
kind=2;copy_dst=326;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[316]:r[300]);
end
12'd101:begin // COPY
kind=2;copy_dst=327;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[300]:r[316]);
end
12'd102:begin // COPY
kind=2;copy_dst=328;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[317]:r[301]);
end
12'd103:begin // COPY
kind=2;copy_dst=329;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[301]:r[317]);
end
12'd104:begin // COPY
kind=2;copy_dst=330;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[318]:r[302]);
end
12'd105:begin // COPY
kind=2;copy_dst=331;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[302]:r[318]);
end
12'd106:begin // COPY
kind=2;copy_dst=332;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[319]:r[303]);
end
12'd107:begin // COPY
kind=2;copy_dst=333;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[303]:r[319]);
end
12'd108:begin // COPY
kind=2;copy_dst=334;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[320]:r[304]);
end
12'd109:begin // COPY
kind=2;copy_dst=335;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[304]:r[320]);
end
12'd110:begin // COPY
kind=2;copy_dst=336;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[321]:r[305]);
end
12'd111:begin // COPY
kind=2;copy_dst=337;copy_value=(((r[300]&32'h7fffffff)<(r[316]&32'h7fffffff))?r[305]:r[321]);
end
12'd112:begin // RECIP
kind=3;special_op=3'd0;special_a=r[326];special_dst=338;
end
12'd113:begin // M
kind=1;
mv[0]=1;ma[0]=r[322];mb[0]=r[338];mdst[0]=339;
mv[1]=1;ma[1]=r[324];mb[1]=r[338];mdst[1]=340;
mv[2]=1;ma[2]=r[326];mb[2]=r[338];mdst[2]=341;
mv[3]=1;ma[3]=r[328];mb[3]=r[338];mdst[3]=342;
mv[4]=1;ma[4]=r[330];mb[4]=r[338];mdst[4]=343;
mv[5]=1;ma[5]=r[332];mb[5]=r[338];mdst[5]=344;
mv[6]=1;ma[6]=r[334];mb[6]=r[338];mdst[6]=345;
mv[7]=1;ma[7]=r[336];mb[7]=r[338];mdst[7]=346;
end
12'd114:begin // M
kind=1;
mv[0]=1;ma[0]=r[339];mb[0]=r[284];mdst[0]=347;
mv[1]=1;ma[1]=r[340];mb[1]=r[284];mdst[1]=348;
mv[2]=1;ma[2]=r[341];mb[2]=r[284];mdst[2]=349;
mv[3]=1;ma[3]=r[342];mb[3]=r[284];mdst[3]=350;
mv[4]=1;ma[4]=r[343];mb[4]=r[284];mdst[4]=351;
mv[5]=1;ma[5]=r[344];mb[5]=r[284];mdst[5]=352;
mv[6]=1;ma[6]=r[345];mb[6]=r[284];mdst[6]=353;
mv[7]=1;ma[7]=r[346];mb[7]=r[284];mdst[7]=354;
end
12'd115:begin // A
kind=1;
av[0]=1;aa[0]=r[282];ab[0]=(r[347]^32'h80000000);adst[0]=355;
av[1]=1;aa[1]=r[283];ab[1]=(r[348]^32'h80000000);adst[1]=356;
av[2]=1;aa[2]=r[284];ab[2]=(r[349]^32'h80000000);adst[2]=357;
av[3]=1;aa[3]=r[285];ab[3]=(r[350]^32'h80000000);adst[3]=358;
av[4]=1;aa[4]=r[286];ab[4]=(r[351]^32'h80000000);adst[4]=359;
av[5]=1;aa[5]=r[287];ab[5]=(r[352]^32'h80000000);adst[5]=360;
av[6]=1;aa[6]=r[288];ab[6]=(r[353]^32'h80000000);adst[6]=361;
av[7]=1;aa[7]=r[289];ab[7]=(r[354]^32'h80000000);adst[7]=362;
end
12'd116:begin // M
kind=1;
mv[0]=1;ma[0]=r[339];mb[0]=r[268];mdst[0]=363;
mv[1]=1;ma[1]=r[340];mb[1]=r[268];mdst[1]=364;
mv[2]=1;ma[2]=r[341];mb[2]=r[268];mdst[2]=365;
mv[3]=1;ma[3]=r[342];mb[3]=r[268];mdst[3]=366;
mv[4]=1;ma[4]=r[343];mb[4]=r[268];mdst[4]=367;
mv[5]=1;ma[5]=r[344];mb[5]=r[268];mdst[5]=368;
mv[6]=1;ma[6]=r[345];mb[6]=r[268];mdst[6]=369;
mv[7]=1;ma[7]=r[346];mb[7]=r[268];mdst[7]=370;
end
12'd117:begin // A
kind=1;
av[0]=1;aa[0]=r[266];ab[0]=(r[363]^32'h80000000);adst[0]=371;
av[1]=1;aa[1]=r[267];ab[1]=(r[364]^32'h80000000);adst[1]=372;
av[2]=1;aa[2]=r[268];ab[2]=(r[365]^32'h80000000);adst[2]=373;
av[3]=1;aa[3]=r[269];ab[3]=(r[366]^32'h80000000);adst[3]=374;
av[4]=1;aa[4]=r[270];ab[4]=(r[367]^32'h80000000);adst[4]=375;
av[5]=1;aa[5]=r[271];ab[5]=(r[368]^32'h80000000);adst[5]=376;
av[6]=1;aa[6]=r[272];ab[6]=(r[369]^32'h80000000);adst[6]=377;
av[7]=1;aa[7]=r[273];ab[7]=(r[370]^32'h80000000);adst[7]=378;
end
12'd118:begin // M
kind=1;
mv[0]=1;ma[0]=r[339];mb[0]=r[327];mdst[0]=379;
mv[1]=1;ma[1]=r[340];mb[1]=r[327];mdst[1]=380;
mv[2]=1;ma[2]=r[341];mb[2]=r[327];mdst[2]=381;
mv[3]=1;ma[3]=r[342];mb[3]=r[327];mdst[3]=382;
mv[4]=1;ma[4]=r[343];mb[4]=r[327];mdst[4]=383;
mv[5]=1;ma[5]=r[344];mb[5]=r[327];mdst[5]=384;
mv[6]=1;ma[6]=r[345];mb[6]=r[327];mdst[6]=385;
mv[7]=1;ma[7]=r[346];mb[7]=r[327];mdst[7]=386;
end
12'd119:begin // A
kind=1;
av[0]=1;aa[0]=r[323];ab[0]=(r[379]^32'h80000000);adst[0]=387;
av[1]=1;aa[1]=r[325];ab[1]=(r[380]^32'h80000000);adst[1]=388;
av[2]=1;aa[2]=r[327];ab[2]=(r[381]^32'h80000000);adst[2]=389;
av[3]=1;aa[3]=r[329];ab[3]=(r[382]^32'h80000000);adst[3]=390;
av[4]=1;aa[4]=r[331];ab[4]=(r[383]^32'h80000000);adst[4]=391;
av[5]=1;aa[5]=r[333];ab[5]=(r[384]^32'h80000000);adst[5]=392;
av[6]=1;aa[6]=r[335];ab[6]=(r[385]^32'h80000000);adst[6]=393;
av[7]=1;aa[7]=r[337];ab[7]=(r[386]^32'h80000000);adst[7]=394;
end
12'd120:begin // RECIP
kind=3;special_op=3'd0;special_a=r[390];special_dst=395;
end
12'd121:begin // M
kind=1;
mv[0]=1;ma[0]=r[387];mb[0]=r[395];mdst[0]=396;
mv[1]=1;ma[1]=r[388];mb[1]=r[395];mdst[1]=397;
mv[2]=1;ma[2]=r[389];mb[2]=r[395];mdst[2]=398;
mv[3]=1;ma[3]=r[390];mb[3]=r[395];mdst[3]=399;
mv[4]=1;ma[4]=r[391];mb[4]=r[395];mdst[4]=400;
mv[5]=1;ma[5]=r[392];mb[5]=r[395];mdst[5]=401;
mv[6]=1;ma[6]=r[393];mb[6]=r[395];mdst[6]=402;
mv[7]=1;ma[7]=r[394];mb[7]=r[395];mdst[7]=403;
end
12'd122:begin // M
kind=1;
mv[0]=1;ma[0]=r[396];mb[0]=r[358];mdst[0]=404;
mv[1]=1;ma[1]=r[397];mb[1]=r[358];mdst[1]=405;
mv[2]=1;ma[2]=r[398];mb[2]=r[358];mdst[2]=406;
mv[3]=1;ma[3]=r[399];mb[3]=r[358];mdst[3]=407;
mv[4]=1;ma[4]=r[400];mb[4]=r[358];mdst[4]=408;
mv[5]=1;ma[5]=r[401];mb[5]=r[358];mdst[5]=409;
mv[6]=1;ma[6]=r[402];mb[6]=r[358];mdst[6]=410;
mv[7]=1;ma[7]=r[403];mb[7]=r[358];mdst[7]=411;
end
12'd123:begin // A
kind=1;
av[0]=1;aa[0]=r[355];ab[0]=(r[404]^32'h80000000);adst[0]=412;
av[1]=1;aa[1]=r[356];ab[1]=(r[405]^32'h80000000);adst[1]=413;
av[2]=1;aa[2]=r[357];ab[2]=(r[406]^32'h80000000);adst[2]=414;
av[3]=1;aa[3]=r[358];ab[3]=(r[407]^32'h80000000);adst[3]=415;
av[4]=1;aa[4]=r[359];ab[4]=(r[408]^32'h80000000);adst[4]=416;
av[5]=1;aa[5]=r[360];ab[5]=(r[409]^32'h80000000);adst[5]=417;
av[6]=1;aa[6]=r[361];ab[6]=(r[410]^32'h80000000);adst[6]=418;
av[7]=1;aa[7]=r[362];ab[7]=(r[411]^32'h80000000);adst[7]=419;
end
12'd124:begin // M
kind=1;
mv[0]=1;ma[0]=r[396];mb[0]=r[374];mdst[0]=420;
mv[1]=1;ma[1]=r[397];mb[1]=r[374];mdst[1]=421;
mv[2]=1;ma[2]=r[398];mb[2]=r[374];mdst[2]=422;
mv[3]=1;ma[3]=r[399];mb[3]=r[374];mdst[3]=423;
mv[4]=1;ma[4]=r[400];mb[4]=r[374];mdst[4]=424;
mv[5]=1;ma[5]=r[401];mb[5]=r[374];mdst[5]=425;
mv[6]=1;ma[6]=r[402];mb[6]=r[374];mdst[6]=426;
mv[7]=1;ma[7]=r[403];mb[7]=r[374];mdst[7]=427;
end
12'd125:begin // A
kind=1;
av[0]=1;aa[0]=r[371];ab[0]=(r[420]^32'h80000000);adst[0]=428;
av[1]=1;aa[1]=r[372];ab[1]=(r[421]^32'h80000000);adst[1]=429;
av[2]=1;aa[2]=r[373];ab[2]=(r[422]^32'h80000000);adst[2]=430;
av[3]=1;aa[3]=r[374];ab[3]=(r[423]^32'h80000000);adst[3]=431;
av[4]=1;aa[4]=r[375];ab[4]=(r[424]^32'h80000000);adst[4]=432;
av[5]=1;aa[5]=r[376];ab[5]=(r[425]^32'h80000000);adst[5]=433;
av[6]=1;aa[6]=r[377];ab[6]=(r[426]^32'h80000000);adst[6]=434;
av[7]=1;aa[7]=r[378];ab[7]=(r[427]^32'h80000000);adst[7]=435;
end
12'd126:begin // M
kind=1;
mv[0]=1;ma[0]=r[396];mb[0]=r[342];mdst[0]=436;
mv[1]=1;ma[1]=r[397];mb[1]=r[342];mdst[1]=437;
mv[2]=1;ma[2]=r[398];mb[2]=r[342];mdst[2]=438;
mv[3]=1;ma[3]=r[399];mb[3]=r[342];mdst[3]=439;
mv[4]=1;ma[4]=r[400];mb[4]=r[342];mdst[4]=440;
mv[5]=1;ma[5]=r[401];mb[5]=r[342];mdst[5]=441;
mv[6]=1;ma[6]=r[402];mb[6]=r[342];mdst[6]=442;
mv[7]=1;ma[7]=r[403];mb[7]=r[342];mdst[7]=443;
end
12'd127:begin // A
kind=1;
av[0]=1;aa[0]=r[339];ab[0]=(r[436]^32'h80000000);adst[0]=444;
av[1]=1;aa[1]=r[340];ab[1]=(r[437]^32'h80000000);adst[1]=445;
av[2]=1;aa[2]=r[341];ab[2]=(r[438]^32'h80000000);adst[2]=446;
av[3]=1;aa[3]=r[342];ab[3]=(r[439]^32'h80000000);adst[3]=447;
av[4]=1;aa[4]=r[343];ab[4]=(r[440]^32'h80000000);adst[4]=448;
av[5]=1;aa[5]=r[344];ab[5]=(r[441]^32'h80000000);adst[5]=449;
av[6]=1;aa[6]=r[345];ab[6]=(r[442]^32'h80000000);adst[6]=450;
av[7]=1;aa[7]=r[346];ab[7]=(r[443]^32'h80000000);adst[7]=451;
end
12'd128:begin // COPY
kind=2;copy_dst=900;copy_value=r[416];
end
12'd129:begin // COPY
kind=2;copy_dst=901;copy_value=r[417];
end
12'd130:begin // COPY
kind=2;copy_dst=902;copy_value=r[418];
end
12'd131:begin // COPY
kind=2;copy_dst=903;copy_value=r[419];
end
12'd132:begin // COPY
kind=2;copy_dst=904;copy_value=r[432];
end
12'd133:begin // COPY
kind=2;copy_dst=905;copy_value=r[433];
end
12'd134:begin // COPY
kind=2;copy_dst=906;copy_value=r[434];
end
12'd135:begin // COPY
kind=2;copy_dst=907;copy_value=r[435];
end
12'd136:begin // COPY
kind=2;copy_dst=908;copy_value=r[448];
end
12'd137:begin // COPY
kind=2;copy_dst=909;copy_value=r[449];
end
12'd138:begin // COPY
kind=2;copy_dst=910;copy_value=r[450];
end
12'd139:begin // COPY
kind=2;copy_dst=911;copy_value=r[451];
end
12'd140:begin // COPY
kind=2;copy_dst=912;copy_value=r[400];
end
12'd141:begin // COPY
kind=2;copy_dst=913;copy_value=r[401];
end
12'd142:begin // COPY
kind=2;copy_dst=914;copy_value=r[402];
end
12'd143:begin // COPY
kind=2;copy_dst=915;copy_value=r[403];
end
default:kind=4;
endcase
4'd4:case(pc)
12'd0:begin // M
kind=1;
mv[0]=1;ma[0]=r[0];mb[0]=r[0];mdst[0]=128;
mv[1]=1;ma[1]=r[1];mb[1]=r[1];mdst[1]=129;
mv[2]=1;ma[2]=r[2];mb[2]=r[2];mdst[2]=130;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=131;
end
12'd1:begin // A
kind=1;
av[0]=1;aa[0]=r[128];ab[0]=r[129];adst[0]=132;
av[1]=1;aa[1]=r[130];ab[1]=r[131];adst[1]=133;
end
12'd2:begin // A
kind=1;
av[0]=1;aa[0]=r[132];ab[0]=r[133];adst[0]=134;
end
12'd3:begin // SQRT
kind=3;special_op=3'd1;special_a=r[134];special_dst=135;
end
12'd4:begin // M
kind=1;
mv[0]=1;ma[0]=r[135];mb[0]=32'h3f000000;mdst[0]=136;
end
12'd5:begin // SIN
kind=3;special_op=3'd4;special_a=r[136];special_dst=137;
end
12'd6:begin // COS
kind=3;special_op=3'd5;special_a=r[136];special_dst=138;
end
12'd7:begin // RECIP
kind=3;special_op=3'd0;special_a=(r[135][30:0]==0?32'h3f800000:r[135]);special_dst=139;
end
12'd8:begin // M
kind=1;
mv[0]=1;ma[0]=r[137];mb[0]=r[139];mdst[0]=140;
end
12'd9:begin // M
kind=1;
mv[0]=1;ma[0]=r[134];mb[0]=r[134];mdst[0]=141;
end
12'd10:begin // M
kind=1;
mv[0]=1;ma[0]=r[134];mb[0]=32'h3caaaaab;mdst[0]=142;
end
12'd11:begin // A
kind=1;
av[0]=1;aa[0]=32'h3f000000;ab[0]=(r[142]^32'h80000000);adst[0]=143;
end
12'd12:begin // M
kind=1;
mv[0]=1;ma[0]=r[141];mb[0]=32'h39888889;mdst[0]=144;
end
12'd13:begin // A
kind=1;
av[0]=1;aa[0]=r[143];ab[0]=r[144];adst[0]=145;
end
12'd14:begin // M
kind=1;
mv[0]=1;ma[0]=r[134];mb[0]=32'h3e000000;mdst[0]=146;
end
12'd15:begin // A
kind=1;
av[0]=1;aa[0]=32'h3f800000;ab[0]=(r[146]^32'h80000000);adst[0]=147;
end
12'd16:begin // M
kind=1;
mv[0]=1;ma[0]=r[141];mb[0]=32'h3b2aaaab;mdst[0]=148;
end
12'd17:begin // A
kind=1;
av[0]=1;aa[0]=r[147];ab[0]=r[148];adst[0]=149;
end
12'd18:begin // M
kind=1;
mv[0]=1;ma[0]=r[0];mb[0]=(r[135]<32'h3a800000 ? r[145]:r[140]);mdst[0]=150;
mv[1]=1;ma[1]=r[1];mb[1]=(r[135]<32'h3a800000 ? r[145]:r[140]);mdst[1]=151;
mv[2]=1;ma[2]=r[2];mb[2]=(r[135]<32'h3a800000 ? r[145]:r[140]);mdst[2]=152;
end
12'd19:begin // M
kind=1;
mv[0]=1;ma[0]=r[3];mb[0]=r[3];mdst[0]=153;
mv[1]=1;ma[1]=r[4];mb[1]=r[4];mdst[1]=154;
mv[2]=1;ma[2]=r[5];mb[2]=r[5];mdst[2]=155;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=156;
end
12'd20:begin // A
kind=1;
av[0]=1;aa[0]=r[153];ab[0]=r[154];adst[0]=157;
av[1]=1;aa[1]=r[155];ab[1]=r[156];adst[1]=158;
end
12'd21:begin // A
kind=1;
av[0]=1;aa[0]=r[157];ab[0]=r[158];adst[0]=159;
end
12'd22:begin // SQRT
kind=3;special_op=3'd1;special_a=r[159];special_dst=160;
end
12'd23:begin // M
kind=1;
mv[0]=1;ma[0]=r[160];mb[0]=32'h3f000000;mdst[0]=161;
end
12'd24:begin // SIN
kind=3;special_op=3'd4;special_a=r[161];special_dst=162;
end
12'd25:begin // COS
kind=3;special_op=3'd5;special_a=r[161];special_dst=163;
end
12'd26:begin // RECIP
kind=3;special_op=3'd0;special_a=(r[160][30:0]==0?32'h3f800000:r[160]);special_dst=164;
end
12'd27:begin // M
kind=1;
mv[0]=1;ma[0]=r[162];mb[0]=r[164];mdst[0]=165;
end
12'd28:begin // M
kind=1;
mv[0]=1;ma[0]=r[159];mb[0]=r[159];mdst[0]=166;
end
12'd29:begin // M
kind=1;
mv[0]=1;ma[0]=r[159];mb[0]=32'h3caaaaab;mdst[0]=167;
end
12'd30:begin // A
kind=1;
av[0]=1;aa[0]=32'h3f000000;ab[0]=(r[167]^32'h80000000);adst[0]=168;
end
12'd31:begin // M
kind=1;
mv[0]=1;ma[0]=r[166];mb[0]=32'h39888889;mdst[0]=169;
end
12'd32:begin // A
kind=1;
av[0]=1;aa[0]=r[168];ab[0]=r[169];adst[0]=170;
end
12'd33:begin // M
kind=1;
mv[0]=1;ma[0]=r[159];mb[0]=32'h3e000000;mdst[0]=171;
end
12'd34:begin // A
kind=1;
av[0]=1;aa[0]=32'h3f800000;ab[0]=(r[171]^32'h80000000);adst[0]=172;
end
12'd35:begin // M
kind=1;
mv[0]=1;ma[0]=r[166];mb[0]=32'h3b2aaaab;mdst[0]=173;
end
12'd36:begin // A
kind=1;
av[0]=1;aa[0]=r[172];ab[0]=r[173];adst[0]=174;
end
12'd37:begin // M
kind=1;
mv[0]=1;ma[0]=r[3];mb[0]=(r[160]<32'h3a800000 ? r[170]:r[165]);mdst[0]=175;
mv[1]=1;ma[1]=r[4];mb[1]=(r[160]<32'h3a800000 ? r[170]:r[165]);mdst[1]=176;
mv[2]=1;ma[2]=r[5];mb[2]=(r[160]<32'h3a800000 ? r[170]:r[165]);mdst[2]=177;
end
12'd38:begin // M
kind=1;
mv[0]=1;ma[0]=(r[135]<32'h3a800000 ? r[149]:r[138]);mb[0]=(r[160]<32'h3a800000 ? r[174]:r[163]);mdst[0]=178;
mv[1]=1;ma[1]=r[150];mb[1]=r[175];mdst[1]=179;
mv[2]=1;ma[2]=r[151];mb[2]=r[176];mdst[2]=180;
mv[3]=1;ma[3]=r[152];mb[3]=r[177];mdst[3]=181;
mv[4]=1;ma[4]=r[150];mb[4]=(r[160]<32'h3a800000 ? r[174]:r[163]);mdst[4]=182;
mv[5]=1;ma[5]=(r[135]<32'h3a800000 ? r[149]:r[138]);mb[5]=(r[175]^32'h80000000);mdst[5]=183;
mv[6]=1;ma[6]=r[152];mb[6]=r[176];mdst[6]=184;
mv[7]=1;ma[7]=r[151];mb[7]=(r[177]^32'h80000000);mdst[7]=185;
mv[8]=1;ma[8]=r[151];mb[8]=(r[160]<32'h3a800000 ? r[174]:r[163]);mdst[8]=186;
mv[9]=1;ma[9]=r[152];mb[9]=(r[175]^32'h80000000);mdst[9]=187;
mv[10]=1;ma[10]=(r[135]<32'h3a800000 ? r[149]:r[138]);mb[10]=(r[176]^32'h80000000);mdst[10]=188;
mv[11]=1;ma[11]=r[150];mb[11]=r[177];mdst[11]=189;
end
12'd39:begin // M
kind=1;
mv[0]=1;ma[0]=r[152];mb[0]=(r[160]<32'h3a800000 ? r[174]:r[163]);mdst[0]=190;
mv[1]=1;ma[1]=r[151];mb[1]=r[175];mdst[1]=191;
mv[2]=1;ma[2]=r[150];mb[2]=(r[176]^32'h80000000);mdst[2]=192;
mv[3]=1;ma[3]=(r[135]<32'h3a800000 ? r[149]:r[138]);mb[3]=(r[177]^32'h80000000);mdst[3]=193;
end
12'd40:begin // A
kind=1;
av[0]=1;aa[0]=r[178];ab[0]=r[179];adst[0]=194;
av[1]=1;aa[1]=r[180];ab[1]=r[181];adst[1]=195;
av[2]=1;aa[2]=r[182];ab[2]=r[183];adst[2]=196;
av[3]=1;aa[3]=r[184];ab[3]=r[185];adst[3]=197;
av[4]=1;aa[4]=r[186];ab[4]=r[187];adst[4]=198;
av[5]=1;aa[5]=r[188];ab[5]=r[189];adst[5]=199;
av[6]=1;aa[6]=r[190];ab[6]=r[191];adst[6]=200;
av[7]=1;aa[7]=r[192];ab[7]=r[193];adst[7]=201;
end
12'd41:begin // A
kind=1;
av[0]=1;aa[0]=r[194];ab[0]=r[195];adst[0]=202;
av[1]=1;aa[1]=r[196];ab[1]=r[197];adst[1]=203;
av[2]=1;aa[2]=r[198];ab[2]=r[199];adst[2]=204;
av[3]=1;aa[3]=r[200];ab[3]=r[201];adst[3]=205;
end
12'd42:begin // M
kind=1;
mv[0]=1;ma[0]=(r[202][31]?(r[203]^32'h80000000):r[203]);mb[0]=(r[202][31]?(r[203]^32'h80000000):r[203]);mdst[0]=206;
mv[1]=1;ma[1]=(r[202][31]?(r[204]^32'h80000000):r[204]);mb[1]=(r[202][31]?(r[204]^32'h80000000):r[204]);mdst[1]=207;
mv[2]=1;ma[2]=(r[202][31]?(r[205]^32'h80000000):r[205]);mb[2]=(r[202][31]?(r[205]^32'h80000000):r[205]);mdst[2]=208;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=209;
end
12'd43:begin // A
kind=1;
av[0]=1;aa[0]=r[206];ab[0]=r[207];adst[0]=210;
av[1]=1;aa[1]=r[208];ab[1]=r[209];adst[1]=211;
end
12'd44:begin // A
kind=1;
av[0]=1;aa[0]=r[210];ab[0]=r[211];adst[0]=212;
end
12'd45:begin // SQRT
kind=3;special_op=3'd1;special_a=r[212];special_dst=213;
end
12'd46:begin // RECIP
kind=3;special_op=3'd0;special_a=({1'b0,r[202][30:0]}==0?32'h3f800000:{1'b0,r[202][30:0]});special_dst=214;
end
12'd47:begin // M
kind=1;
mv[0]=1;ma[0]=r[213];mb[0]=r[214];mdst[0]=215;
end
12'd48:begin // ATAN
kind=3;special_op=3'd6;special_a=r[215];special_dst=216;
end
12'd49:begin // M
kind=1;
mv[0]=1;ma[0]=({1'b0,r[202][30:0]}==0?32'h3fc90fdb:r[216]);mb[0]=32'h40000000;mdst[0]=217;
end
12'd50:begin // RECIP
kind=3;special_op=3'd0;special_a=(r[213][30:0]==0?32'h3f800000:r[213]);special_dst=218;
end
12'd51:begin // M
kind=1;
mv[0]=1;ma[0]=r[217];mb[0]=r[218];mdst[0]=219;
end
12'd52:begin // M
kind=1;
mv[0]=1;ma[0]=(r[202][31]?(r[203]^32'h80000000):r[203]);mb[0]=r[219];mdst[0]=220;
mv[1]=1;ma[1]=(r[202][31]?(r[204]^32'h80000000):r[204]);mb[1]=r[219];mdst[1]=221;
mv[2]=1;ma[2]=(r[202][31]?(r[205]^32'h80000000):r[205]);mb[2]=r[219];mdst[2]=222;
end
12'd53:begin // COPY
kind=2;copy_dst=900;copy_value=r[220];
end
12'd54:begin // COPY
kind=2;copy_dst=901;copy_value=r[221];
end
12'd55:begin // COPY
kind=2;copy_dst=902;copy_value=r[222];
end
default:kind=4;
endcase
4'd5:case(pc)
12'd0:begin // M
kind=1;
mv[0]=1;ma[0]=r[0];mb[0]=r[24];mdst[0]=128;
mv[1]=1;ma[1]=r[1];mb[1]=r[25];mdst[1]=129;
mv[2]=1;ma[2]=r[2];mb[2]=r[26];mdst[2]=130;
mv[3]=1;ma[3]=r[3];mb[3]=32'h3f800000;mdst[3]=131;
mv[4]=1;ma[4]=r[4];mb[4]=r[24];mdst[4]=132;
mv[5]=1;ma[5]=r[5];mb[5]=r[25];mdst[5]=133;
mv[6]=1;ma[6]=r[6];mb[6]=r[26];mdst[6]=134;
mv[7]=1;ma[7]=r[7];mb[7]=32'h3f800000;mdst[7]=135;
mv[8]=1;ma[8]=r[8];mb[8]=r[24];mdst[8]=136;
mv[9]=1;ma[9]=r[9];mb[9]=r[25];mdst[9]=137;
mv[10]=1;ma[10]=r[10];mb[10]=r[26];mdst[10]=138;
mv[11]=1;ma[11]=r[11];mb[11]=32'h3f800000;mdst[11]=139;
end
12'd1:begin // A
kind=1;
av[0]=1;aa[0]=r[128];ab[0]=r[129];adst[0]=140;
av[1]=1;aa[1]=r[130];ab[1]=r[131];adst[1]=141;
av[2]=1;aa[2]=r[132];ab[2]=r[133];adst[2]=142;
av[3]=1;aa[3]=r[134];ab[3]=r[135];adst[3]=143;
av[4]=1;aa[4]=r[136];ab[4]=r[137];adst[4]=144;
av[5]=1;aa[5]=r[138];ab[5]=r[139];adst[5]=145;
end
12'd2:begin // A
kind=1;
av[0]=1;aa[0]=r[140];ab[0]=r[141];adst[0]=146;
av[1]=1;aa[1]=r[142];ab[1]=r[143];adst[1]=147;
av[2]=1;aa[2]=r[144];ab[2]=r[145];adst[2]=148;
end
12'd3:begin // M
kind=1;
mv[0]=1;ma[0]=r[12];mb[0]=r[24];mdst[0]=149;
mv[1]=1;ma[1]=r[13];mb[1]=r[25];mdst[1]=150;
mv[2]=1;ma[2]=r[14];mb[2]=r[26];mdst[2]=151;
mv[3]=1;ma[3]=r[15];mb[3]=32'h3f800000;mdst[3]=152;
mv[4]=1;ma[4]=r[16];mb[4]=r[24];mdst[4]=153;
mv[5]=1;ma[5]=r[17];mb[5]=r[25];mdst[5]=154;
mv[6]=1;ma[6]=r[18];mb[6]=r[26];mdst[6]=155;
mv[7]=1;ma[7]=r[19];mb[7]=32'h3f800000;mdst[7]=156;
mv[8]=1;ma[8]=r[20];mb[8]=r[24];mdst[8]=157;
mv[9]=1;ma[9]=r[21];mb[9]=r[25];mdst[9]=158;
mv[10]=1;ma[10]=r[22];mb[10]=r[26];mdst[10]=159;
mv[11]=1;ma[11]=r[23];mb[11]=32'h3f800000;mdst[11]=160;
end
12'd4:begin // A
kind=1;
av[0]=1;aa[0]=r[149];ab[0]=r[150];adst[0]=161;
av[1]=1;aa[1]=r[151];ab[1]=r[152];adst[1]=162;
av[2]=1;aa[2]=r[153];ab[2]=r[154];adst[2]=163;
av[3]=1;aa[3]=r[155];ab[3]=r[156];adst[3]=164;
av[4]=1;aa[4]=r[157];ab[4]=r[158];adst[4]=165;
av[5]=1;aa[5]=r[159];ab[5]=r[160];adst[5]=166;
end
12'd5:begin // A
kind=1;
av[0]=1;aa[0]=r[161];ab[0]=r[162];adst[0]=167;
av[1]=1;aa[1]=r[163];ab[1]=r[164];adst[1]=168;
av[2]=1;aa[2]=r[165];ab[2]=r[166];adst[2]=169;
end
12'd6:begin // A
kind=1;
av[0]=1;aa[0]=32'h3f800000;ab[0]=(r[27]^32'h80000000);adst[0]=170;
end
12'd7:begin // M
kind=1;
mv[0]=1;ma[0]=r[146];mb[0]=r[27];mdst[0]=171;
mv[1]=1;ma[1]=r[147];mb[1]=r[27];mdst[1]=172;
mv[2]=1;ma[2]=r[148];mb[2]=r[27];mdst[2]=173;
end
12'd8:begin // M
kind=1;
mv[0]=1;ma[0]=r[167];mb[0]=r[170];mdst[0]=174;
mv[1]=1;ma[1]=r[168];mb[1]=r[170];mdst[1]=175;
mv[2]=1;ma[2]=r[169];mb[2]=r[170];mdst[2]=176;
end
12'd9:begin // A
kind=1;
av[0]=1;aa[0]=r[171];ab[0]=r[174];adst[0]=177;
av[1]=1;aa[1]=r[172];ab[1]=r[175];adst[1]=178;
av[2]=1;aa[2]=r[173];ab[2]=r[176];adst[2]=179;
end
12'd10:begin // M
kind=1;
mv[0]=1;ma[0]=r[28];mb[0]=r[40];mdst[0]=180;
mv[1]=1;ma[1]=r[29];mb[1]=r[43];mdst[1]=181;
mv[2]=1;ma[2]=r[30];mb[2]=r[46];mdst[2]=182;
mv[3]=1;ma[3]=r[31];mb[3]=r[49];mdst[3]=183;
mv[4]=1;ma[4]=r[28];mb[4]=r[41];mdst[4]=184;
mv[5]=1;ma[5]=r[29];mb[5]=r[44];mdst[5]=185;
mv[6]=1;ma[6]=r[30];mb[6]=r[47];mdst[6]=186;
mv[7]=1;ma[7]=r[31];mb[7]=r[50];mdst[7]=187;
mv[8]=1;ma[8]=r[28];mb[8]=r[42];mdst[8]=188;
mv[9]=1;ma[9]=r[29];mb[9]=r[45];mdst[9]=189;
mv[10]=1;ma[10]=r[30];mb[10]=r[48];mdst[10]=190;
mv[11]=1;ma[11]=r[31];mb[11]=r[51];mdst[11]=191;
end
12'd11:begin // A
kind=1;
av[0]=1;aa[0]=r[180];ab[0]=r[181];adst[0]=192;
av[1]=1;aa[1]=r[182];ab[1]=r[183];adst[1]=193;
av[2]=1;aa[2]=r[184];ab[2]=r[185];adst[2]=194;
av[3]=1;aa[3]=r[186];ab[3]=r[187];adst[3]=195;
av[4]=1;aa[4]=r[188];ab[4]=r[189];adst[4]=196;
av[5]=1;aa[5]=r[190];ab[5]=r[191];adst[5]=197;
end
12'd12:begin // A
kind=1;
av[0]=1;aa[0]=r[192];ab[0]=r[193];adst[0]=198;
av[1]=1;aa[1]=r[194];ab[1]=r[195];adst[1]=199;
av[2]=1;aa[2]=r[196];ab[2]=r[197];adst[2]=200;
end
12'd13:begin // M
kind=1;
mv[0]=1;ma[0]=r[32];mb[0]=r[52];mdst[0]=201;
mv[1]=1;ma[1]=r[33];mb[1]=r[55];mdst[1]=202;
mv[2]=1;ma[2]=r[34];mb[2]=r[58];mdst[2]=203;
mv[3]=1;ma[3]=r[35];mb[3]=r[61];mdst[3]=204;
mv[4]=1;ma[4]=r[32];mb[4]=r[53];mdst[4]=205;
mv[5]=1;ma[5]=r[33];mb[5]=r[56];mdst[5]=206;
mv[6]=1;ma[6]=r[34];mb[6]=r[59];mdst[6]=207;
mv[7]=1;ma[7]=r[35];mb[7]=r[62];mdst[7]=208;
mv[8]=1;ma[8]=r[32];mb[8]=r[54];mdst[8]=209;
mv[9]=1;ma[9]=r[33];mb[9]=r[57];mdst[9]=210;
mv[10]=1;ma[10]=r[34];mb[10]=r[60];mdst[10]=211;
mv[11]=1;ma[11]=r[35];mb[11]=r[63];mdst[11]=212;
end
12'd14:begin // A
kind=1;
av[0]=1;aa[0]=r[201];ab[0]=r[202];adst[0]=213;
av[1]=1;aa[1]=r[203];ab[1]=r[204];adst[1]=214;
av[2]=1;aa[2]=r[205];ab[2]=r[206];adst[2]=215;
av[3]=1;aa[3]=r[207];ab[3]=r[208];adst[3]=216;
av[4]=1;aa[4]=r[209];ab[4]=r[210];adst[4]=217;
av[5]=1;aa[5]=r[211];ab[5]=r[212];adst[5]=218;
end
12'd15:begin // A
kind=1;
av[0]=1;aa[0]=r[213];ab[0]=r[214];adst[0]=219;
av[1]=1;aa[1]=r[215];ab[1]=r[216];adst[1]=220;
av[2]=1;aa[2]=r[217];ab[2]=r[218];adst[2]=221;
end
12'd16:begin // A
kind=1;
av[0]=1;aa[0]=r[198];ab[0]=r[219];adst[0]=222;
av[1]=1;aa[1]=r[199];ab[1]=r[220];adst[1]=223;
av[2]=1;aa[2]=r[200];ab[2]=r[221];adst[2]=224;
end
12'd17:begin // M
kind=1;
mv[0]=1;ma[0]=r[36];mb[0]=r[64];mdst[0]=225;
mv[1]=1;ma[1]=r[37];mb[1]=r[67];mdst[1]=226;
mv[2]=1;ma[2]=r[38];mb[2]=r[70];mdst[2]=227;
mv[3]=1;ma[3]=r[39];mb[3]=r[73];mdst[3]=228;
mv[4]=1;ma[4]=r[36];mb[4]=r[65];mdst[4]=229;
mv[5]=1;ma[5]=r[37];mb[5]=r[68];mdst[5]=230;
mv[6]=1;ma[6]=r[38];mb[6]=r[71];mdst[6]=231;
mv[7]=1;ma[7]=r[39];mb[7]=r[74];mdst[7]=232;
mv[8]=1;ma[8]=r[36];mb[8]=r[66];mdst[8]=233;
mv[9]=1;ma[9]=r[37];mb[9]=r[69];mdst[9]=234;
mv[10]=1;ma[10]=r[38];mb[10]=r[72];mdst[10]=235;
mv[11]=1;ma[11]=r[39];mb[11]=r[75];mdst[11]=236;
end
12'd18:begin // A
kind=1;
av[0]=1;aa[0]=r[225];ab[0]=r[226];adst[0]=237;
av[1]=1;aa[1]=r[227];ab[1]=r[228];adst[1]=238;
av[2]=1;aa[2]=r[229];ab[2]=r[230];adst[2]=239;
av[3]=1;aa[3]=r[231];ab[3]=r[232];adst[3]=240;
av[4]=1;aa[4]=r[233];ab[4]=r[234];adst[4]=241;
av[5]=1;aa[5]=r[235];ab[5]=r[236];adst[5]=242;
end
12'd19:begin // A
kind=1;
av[0]=1;aa[0]=r[237];ab[0]=r[238];adst[0]=243;
av[1]=1;aa[1]=r[239];ab[1]=r[240];adst[1]=244;
av[2]=1;aa[2]=r[241];ab[2]=r[242];adst[2]=245;
end
12'd20:begin // A
kind=1;
av[0]=1;aa[0]=r[222];ab[0]=r[243];adst[0]=246;
av[1]=1;aa[1]=r[223];ab[1]=r[244];adst[1]=247;
av[2]=1;aa[2]=r[224];ab[2]=r[245];adst[2]=248;
end
12'd21:begin // A
kind=1;
av[0]=1;aa[0]=r[177];ab[0]=r[246];adst[0]=249;
av[1]=1;aa[1]=r[178];ab[1]=r[247];adst[1]=250;
av[2]=1;aa[2]=r[179];ab[2]=r[248];adst[2]=251;
end
12'd22:begin // COPY
kind=2;copy_dst=900;copy_value=r[249];
end
12'd23:begin // COPY
kind=2;copy_dst=901;copy_value=r[250];
end
12'd24:begin // COPY
kind=2;copy_dst=902;copy_value=r[251];
end
default:kind=4;
endcase
4'd6:case(pc)
12'd0:begin // M
kind=1;
mv[0]=1;ma[0]=r[0];mb[0]=r[16];mdst[0]=128;
mv[1]=1;ma[1]=r[1];mb[1]=r[20];mdst[1]=129;
mv[2]=1;ma[2]=r[2];mb[2]=r[24];mdst[2]=130;
mv[3]=1;ma[3]=r[3];mb[3]=r[28];mdst[3]=131;
mv[4]=1;ma[4]=r[0];mb[4]=r[17];mdst[4]=132;
mv[5]=1;ma[5]=r[1];mb[5]=r[21];mdst[5]=133;
mv[6]=1;ma[6]=r[2];mb[6]=r[25];mdst[6]=134;
mv[7]=1;ma[7]=r[3];mb[7]=r[29];mdst[7]=135;
mv[8]=1;ma[8]=r[0];mb[8]=r[18];mdst[8]=136;
mv[9]=1;ma[9]=r[1];mb[9]=r[22];mdst[9]=137;
mv[10]=1;ma[10]=r[2];mb[10]=r[26];mdst[10]=138;
mv[11]=1;ma[11]=r[3];mb[11]=r[30];mdst[11]=139;
end
12'd1:begin // M
kind=1;
mv[0]=1;ma[0]=r[0];mb[0]=r[19];mdst[0]=140;
mv[1]=1;ma[1]=r[1];mb[1]=r[23];mdst[1]=141;
mv[2]=1;ma[2]=r[2];mb[2]=r[27];mdst[2]=142;
mv[3]=1;ma[3]=r[3];mb[3]=r[31];mdst[3]=143;
mv[4]=1;ma[4]=r[4];mb[4]=r[16];mdst[4]=144;
mv[5]=1;ma[5]=r[5];mb[5]=r[20];mdst[5]=145;
mv[6]=1;ma[6]=r[6];mb[6]=r[24];mdst[6]=146;
mv[7]=1;ma[7]=r[7];mb[7]=r[28];mdst[7]=147;
mv[8]=1;ma[8]=r[4];mb[8]=r[17];mdst[8]=148;
mv[9]=1;ma[9]=r[5];mb[9]=r[21];mdst[9]=149;
mv[10]=1;ma[10]=r[6];mb[10]=r[25];mdst[10]=150;
mv[11]=1;ma[11]=r[7];mb[11]=r[29];mdst[11]=151;
end
12'd2:begin // M
kind=1;
mv[0]=1;ma[0]=r[4];mb[0]=r[18];mdst[0]=152;
mv[1]=1;ma[1]=r[5];mb[1]=r[22];mdst[1]=153;
mv[2]=1;ma[2]=r[6];mb[2]=r[26];mdst[2]=154;
mv[3]=1;ma[3]=r[7];mb[3]=r[30];mdst[3]=155;
mv[4]=1;ma[4]=r[4];mb[4]=r[19];mdst[4]=156;
mv[5]=1;ma[5]=r[5];mb[5]=r[23];mdst[5]=157;
mv[6]=1;ma[6]=r[6];mb[6]=r[27];mdst[6]=158;
mv[7]=1;ma[7]=r[7];mb[7]=r[31];mdst[7]=159;
mv[8]=1;ma[8]=r[8];mb[8]=r[16];mdst[8]=160;
mv[9]=1;ma[9]=r[9];mb[9]=r[20];mdst[9]=161;
mv[10]=1;ma[10]=r[10];mb[10]=r[24];mdst[10]=162;
mv[11]=1;ma[11]=r[11];mb[11]=r[28];mdst[11]=163;
end
12'd3:begin // M
kind=1;
mv[0]=1;ma[0]=r[8];mb[0]=r[17];mdst[0]=164;
mv[1]=1;ma[1]=r[9];mb[1]=r[21];mdst[1]=165;
mv[2]=1;ma[2]=r[10];mb[2]=r[25];mdst[2]=166;
mv[3]=1;ma[3]=r[11];mb[3]=r[29];mdst[3]=167;
mv[4]=1;ma[4]=r[8];mb[4]=r[18];mdst[4]=168;
mv[5]=1;ma[5]=r[9];mb[5]=r[22];mdst[5]=169;
mv[6]=1;ma[6]=r[10];mb[6]=r[26];mdst[6]=170;
mv[7]=1;ma[7]=r[11];mb[7]=r[30];mdst[7]=171;
mv[8]=1;ma[8]=r[8];mb[8]=r[19];mdst[8]=172;
mv[9]=1;ma[9]=r[9];mb[9]=r[23];mdst[9]=173;
mv[10]=1;ma[10]=r[10];mb[10]=r[27];mdst[10]=174;
mv[11]=1;ma[11]=r[11];mb[11]=r[31];mdst[11]=175;
end
12'd4:begin // M
kind=1;
mv[0]=1;ma[0]=r[12];mb[0]=r[16];mdst[0]=176;
mv[1]=1;ma[1]=r[13];mb[1]=r[20];mdst[1]=177;
mv[2]=1;ma[2]=r[14];mb[2]=r[24];mdst[2]=178;
mv[3]=1;ma[3]=r[15];mb[3]=r[28];mdst[3]=179;
mv[4]=1;ma[4]=r[12];mb[4]=r[17];mdst[4]=180;
mv[5]=1;ma[5]=r[13];mb[5]=r[21];mdst[5]=181;
mv[6]=1;ma[6]=r[14];mb[6]=r[25];mdst[6]=182;
mv[7]=1;ma[7]=r[15];mb[7]=r[29];mdst[7]=183;
mv[8]=1;ma[8]=r[12];mb[8]=r[18];mdst[8]=184;
mv[9]=1;ma[9]=r[13];mb[9]=r[22];mdst[9]=185;
mv[10]=1;ma[10]=r[14];mb[10]=r[26];mdst[10]=186;
mv[11]=1;ma[11]=r[15];mb[11]=r[30];mdst[11]=187;
end
12'd5:begin // M
kind=1;
mv[0]=1;ma[0]=r[12];mb[0]=r[19];mdst[0]=188;
mv[1]=1;ma[1]=r[13];mb[1]=r[23];mdst[1]=189;
mv[2]=1;ma[2]=r[14];mb[2]=r[27];mdst[2]=190;
mv[3]=1;ma[3]=r[15];mb[3]=r[31];mdst[3]=191;
end
12'd6:begin // A
kind=1;
av[0]=1;aa[0]=r[128];ab[0]=r[129];adst[0]=192;
av[1]=1;aa[1]=r[130];ab[1]=r[131];adst[1]=193;
av[2]=1;aa[2]=r[132];ab[2]=r[133];adst[2]=194;
av[3]=1;aa[3]=r[134];ab[3]=r[135];adst[3]=195;
av[4]=1;aa[4]=r[136];ab[4]=r[137];adst[4]=196;
av[5]=1;aa[5]=r[138];ab[5]=r[139];adst[5]=197;
av[6]=1;aa[6]=r[140];ab[6]=r[141];adst[6]=198;
av[7]=1;aa[7]=r[142];ab[7]=r[143];adst[7]=199;
av[8]=1;aa[8]=r[144];ab[8]=r[145];adst[8]=200;
av[9]=1;aa[9]=r[146];ab[9]=r[147];adst[9]=201;
av[10]=1;aa[10]=r[148];ab[10]=r[149];adst[10]=202;
av[11]=1;aa[11]=r[150];ab[11]=r[151];adst[11]=203;
end
12'd7:begin // A
kind=1;
av[0]=1;aa[0]=r[152];ab[0]=r[153];adst[0]=204;
av[1]=1;aa[1]=r[154];ab[1]=r[155];adst[1]=205;
av[2]=1;aa[2]=r[156];ab[2]=r[157];adst[2]=206;
av[3]=1;aa[3]=r[158];ab[3]=r[159];adst[3]=207;
av[4]=1;aa[4]=r[160];ab[4]=r[161];adst[4]=208;
av[5]=1;aa[5]=r[162];ab[5]=r[163];adst[5]=209;
av[6]=1;aa[6]=r[164];ab[6]=r[165];adst[6]=210;
av[7]=1;aa[7]=r[166];ab[7]=r[167];adst[7]=211;
av[8]=1;aa[8]=r[168];ab[8]=r[169];adst[8]=212;
av[9]=1;aa[9]=r[170];ab[9]=r[171];adst[9]=213;
av[10]=1;aa[10]=r[172];ab[10]=r[173];adst[10]=214;
av[11]=1;aa[11]=r[174];ab[11]=r[175];adst[11]=215;
end
12'd8:begin // A
kind=1;
av[0]=1;aa[0]=r[176];ab[0]=r[177];adst[0]=216;
av[1]=1;aa[1]=r[178];ab[1]=r[179];adst[1]=217;
av[2]=1;aa[2]=r[180];ab[2]=r[181];adst[2]=218;
av[3]=1;aa[3]=r[182];ab[3]=r[183];adst[3]=219;
av[4]=1;aa[4]=r[184];ab[4]=r[185];adst[4]=220;
av[5]=1;aa[5]=r[186];ab[5]=r[187];adst[5]=221;
av[6]=1;aa[6]=r[188];ab[6]=r[189];adst[6]=222;
av[7]=1;aa[7]=r[190];ab[7]=r[191];adst[7]=223;
end
12'd9:begin // A
kind=1;
av[0]=1;aa[0]=r[192];ab[0]=r[193];adst[0]=224;
av[1]=1;aa[1]=r[194];ab[1]=r[195];adst[1]=225;
av[2]=1;aa[2]=r[196];ab[2]=r[197];adst[2]=226;
av[3]=1;aa[3]=r[198];ab[3]=r[199];adst[3]=227;
av[4]=1;aa[4]=r[200];ab[4]=r[201];adst[4]=228;
av[5]=1;aa[5]=r[202];ab[5]=r[203];adst[5]=229;
av[6]=1;aa[6]=r[204];ab[6]=r[205];adst[6]=230;
av[7]=1;aa[7]=r[206];ab[7]=r[207];adst[7]=231;
av[8]=1;aa[8]=r[208];ab[8]=r[209];adst[8]=232;
av[9]=1;aa[9]=r[210];ab[9]=r[211];adst[9]=233;
av[10]=1;aa[10]=r[212];ab[10]=r[213];adst[10]=234;
av[11]=1;aa[11]=r[214];ab[11]=r[215];adst[11]=235;
end
12'd10:begin // A
kind=1;
av[0]=1;aa[0]=r[216];ab[0]=r[217];adst[0]=236;
av[1]=1;aa[1]=r[218];ab[1]=r[219];adst[1]=237;
av[2]=1;aa[2]=r[220];ab[2]=r[221];adst[2]=238;
av[3]=1;aa[3]=r[222];ab[3]=r[223];adst[3]=239;
end
12'd11:begin // COPY
kind=2;copy_dst=900;copy_value=r[224];
end
12'd12:begin // COPY
kind=2;copy_dst=901;copy_value=r[225];
end
12'd13:begin // COPY
kind=2;copy_dst=902;copy_value=r[226];
end
12'd14:begin // COPY
kind=2;copy_dst=903;copy_value=r[227];
end
12'd15:begin // COPY
kind=2;copy_dst=904;copy_value=r[228];
end
12'd16:begin // COPY
kind=2;copy_dst=905;copy_value=r[229];
end
12'd17:begin // COPY
kind=2;copy_dst=906;copy_value=r[230];
end
12'd18:begin // COPY
kind=2;copy_dst=907;copy_value=r[231];
end
12'd19:begin // COPY
kind=2;copy_dst=908;copy_value=r[232];
end
12'd20:begin // COPY
kind=2;copy_dst=909;copy_value=r[233];
end
12'd21:begin // COPY
kind=2;copy_dst=910;copy_value=r[234];
end
12'd22:begin // COPY
kind=2;copy_dst=911;copy_value=r[235];
end
12'd23:begin // COPY
kind=2;copy_dst=912;copy_value=r[236];
end
12'd24:begin // COPY
kind=2;copy_dst=913;copy_value=r[237];
end
12'd25:begin // COPY
kind=2;copy_dst=914;copy_value=r[238];
end
12'd26:begin // COPY
kind=2;copy_dst=915;copy_value=r[239];
end
default:kind=4;
endcase
4'd7:case(pc)
12'd0:begin // M
kind=1;
mv[0]=1;ma[0]=r[0];mb[0]=r[12];mdst[0]=128;
end
12'd1:begin // M
kind=1;
mv[0]=1;ma[0]=r[3];mb[0]=r[13];mdst[0]=129;
end
12'd2:begin // A
kind=1;
av[0]=1;aa[0]=r[128];ab[0]=r[129];adst[0]=130;
end
12'd3:begin // A
kind=1;
av[0]=1;aa[0]=r[130];ab[0]=(r[6]^32'h80000000);adst[0]=131;
end
12'd4:begin // RECIP
kind=3;special_op=3'd0;special_a=r[9];special_dst=132;
end
12'd5:begin // M
kind=1;
mv[0]=1;ma[0]=r[131];mb[0]=r[132];mdst[0]=133;
end
12'd6:begin // QXYZ
kind=2;copy_dst=134;copy_value=m06_fixed_float({32'b0,m06_quant(r[133],0,65535)},0);
end
12'd7:begin // M
kind=1;
mv[0]=1;ma[0]=r[134];mb[0]=r[9];mdst[0]=135;
end
12'd8:begin // A
kind=1;
av[0]=1;aa[0]=r[135];ab[0]=r[6];adst[0]=136;
end
12'd9:begin // COPY
kind=2;copy_dst=930;copy_value=r[134];
end
12'd10:begin // M
kind=1;
mv[0]=1;ma[0]=r[1];mb[0]=r[12];mdst[0]=137;
end
12'd11:begin // M
kind=1;
mv[0]=1;ma[0]=r[4];mb[0]=r[13];mdst[0]=138;
end
12'd12:begin // A
kind=1;
av[0]=1;aa[0]=r[137];ab[0]=r[138];adst[0]=139;
end
12'd13:begin // A
kind=1;
av[0]=1;aa[0]=r[139];ab[0]=(r[7]^32'h80000000);adst[0]=140;
end
12'd14:begin // RECIP
kind=3;special_op=3'd0;special_a=r[10];special_dst=141;
end
12'd15:begin // M
kind=1;
mv[0]=1;ma[0]=r[140];mb[0]=r[141];mdst[0]=142;
end
12'd16:begin // QXYZ
kind=2;copy_dst=143;copy_value=m06_fixed_float({32'b0,m06_quant(r[142],0,65535)},0);
end
12'd17:begin // M
kind=1;
mv[0]=1;ma[0]=r[143];mb[0]=r[10];mdst[0]=144;
end
12'd18:begin // A
kind=1;
av[0]=1;aa[0]=r[144];ab[0]=r[7];adst[0]=145;
end
12'd19:begin // COPY
kind=2;copy_dst=931;copy_value=r[143];
end
12'd20:begin // M
kind=1;
mv[0]=1;ma[0]=r[2];mb[0]=r[12];mdst[0]=146;
end
12'd21:begin // M
kind=1;
mv[0]=1;ma[0]=r[5];mb[0]=r[13];mdst[0]=147;
end
12'd22:begin // A
kind=1;
av[0]=1;aa[0]=r[146];ab[0]=r[147];adst[0]=148;
end
12'd23:begin // A
kind=1;
av[0]=1;aa[0]=r[148];ab[0]=(r[8]^32'h80000000);adst[0]=149;
end
12'd24:begin // RECIP
kind=3;special_op=3'd0;special_a=r[11];special_dst=150;
end
12'd25:begin // M
kind=1;
mv[0]=1;ma[0]=r[149];mb[0]=r[150];mdst[0]=151;
end
12'd26:begin // QXYZ
kind=2;copy_dst=152;copy_value=m06_fixed_float({32'b0,m06_quant(r[151],0,65535)},0);
end
12'd27:begin // M
kind=1;
mv[0]=1;ma[0]=r[152];mb[0]=r[11];mdst[0]=153;
end
12'd28:begin // A
kind=1;
av[0]=1;aa[0]=r[153];ab[0]=r[8];adst[0]=154;
end
12'd29:begin // COPY
kind=2;copy_dst=932;copy_value=r[152];
end
12'd30:begin // COPY
kind=2;copy_dst=900;copy_value=r[136];
end
12'd31:begin // COPY
kind=2;copy_dst=901;copy_value=r[145];
end
12'd32:begin // COPY
kind=2;copy_dst=902;copy_value=r[154];
end
default:kind=4;
endcase
4'd8:case(pc)
12'd0:begin // A
kind=1;
av[0]=1;aa[0]=r[0];ab[0]=(r[64]^32'h80000000);adst[0]=128;
av[1]=1;aa[1]=r[1];ab[1]=(r[65]^32'h80000000);adst[1]=129;
av[2]=1;aa[2]=r[2];ab[2]=(r[66]^32'h80000000);adst[2]=130;
av[3]=1;aa[3]=r[3];ab[3]=(r[67]^32'h80000000);adst[3]=131;
av[4]=1;aa[4]=r[4];ab[4]=(r[68]^32'h80000000);adst[4]=132;
av[5]=1;aa[5]=r[5];ab[5]=(r[69]^32'h80000000);adst[5]=133;
av[6]=1;aa[6]=r[6];ab[6]=(r[70]^32'h80000000);adst[6]=134;
av[7]=1;aa[7]=r[7];ab[7]=(r[71]^32'h80000000);adst[7]=135;
av[8]=1;aa[8]=r[8];ab[8]=(r[72]^32'h80000000);adst[8]=136;
av[9]=1;aa[9]=r[9];ab[9]=(r[73]^32'h80000000);adst[9]=137;
av[10]=1;aa[10]=r[10];ab[10]=(r[74]^32'h80000000);adst[10]=138;
av[11]=1;aa[11]=r[11];ab[11]=(r[75]^32'h80000000);adst[11]=139;
end
12'd1:begin // A
kind=1;
av[0]=1;aa[0]=r[12];ab[0]=(r[76]^32'h80000000);adst[0]=140;
av[1]=1;aa[1]=r[13];ab[1]=(r[77]^32'h80000000);adst[1]=141;
av[2]=1;aa[2]=r[14];ab[2]=(r[78]^32'h80000000);adst[2]=142;
av[3]=1;aa[3]=r[15];ab[3]=(r[79]^32'h80000000);adst[3]=143;
av[4]=1;aa[4]=r[16];ab[4]=(r[80]^32'h80000000);adst[4]=144;
av[5]=1;aa[5]=r[17];ab[5]=(r[81]^32'h80000000);adst[5]=145;
av[6]=1;aa[6]=r[18];ab[6]=(r[82]^32'h80000000);adst[6]=146;
av[7]=1;aa[7]=r[19];ab[7]=(r[83]^32'h80000000);adst[7]=147;
av[8]=1;aa[8]=r[20];ab[8]=(r[84]^32'h80000000);adst[8]=148;
av[9]=1;aa[9]=r[21];ab[9]=(r[85]^32'h80000000);adst[9]=149;
av[10]=1;aa[10]=r[22];ab[10]=(r[86]^32'h80000000);adst[10]=150;
av[11]=1;aa[11]=r[23];ab[11]=(r[87]^32'h80000000);adst[11]=151;
end
12'd2:begin // A
kind=1;
av[0]=1;aa[0]=r[24];ab[0]=(r[88]^32'h80000000);adst[0]=152;
av[1]=1;aa[1]=r[25];ab[1]=(r[89]^32'h80000000);adst[1]=153;
av[2]=1;aa[2]=r[26];ab[2]=(r[90]^32'h80000000);adst[2]=154;
av[3]=1;aa[3]=r[27];ab[3]=(r[91]^32'h80000000);adst[3]=155;
av[4]=1;aa[4]=r[28];ab[4]=(r[92]^32'h80000000);adst[4]=156;
av[5]=1;aa[5]=r[29];ab[5]=(r[93]^32'h80000000);adst[5]=157;
av[6]=1;aa[6]=r[30];ab[6]=(r[94]^32'h80000000);adst[6]=158;
av[7]=1;aa[7]=r[31];ab[7]=(r[95]^32'h80000000);adst[7]=159;
av[8]=1;aa[8]=r[32];ab[8]=(r[96]^32'h80000000);adst[8]=160;
av[9]=1;aa[9]=r[33];ab[9]=(r[97]^32'h80000000);adst[9]=161;
av[10]=1;aa[10]=r[34];ab[10]=(r[98]^32'h80000000);adst[10]=162;
av[11]=1;aa[11]=r[35];ab[11]=(r[99]^32'h80000000);adst[11]=163;
end
12'd3:begin // A
kind=1;
av[0]=1;aa[0]=r[36];ab[0]=(r[100]^32'h80000000);adst[0]=164;
av[1]=1;aa[1]=r[37];ab[1]=(r[101]^32'h80000000);adst[1]=165;
av[2]=1;aa[2]=r[38];ab[2]=(r[102]^32'h80000000);adst[2]=166;
av[3]=1;aa[3]=r[39];ab[3]=(r[103]^32'h80000000);adst[3]=167;
av[4]=1;aa[4]=r[40];ab[4]=(r[104]^32'h80000000);adst[4]=168;
av[5]=1;aa[5]=r[41];ab[5]=(r[105]^32'h80000000);adst[5]=169;
av[6]=1;aa[6]=r[42];ab[6]=(r[106]^32'h80000000);adst[6]=170;
av[7]=1;aa[7]=r[43];ab[7]=(r[107]^32'h80000000);adst[7]=171;
av[8]=1;aa[8]=r[44];ab[8]=(r[108]^32'h80000000);adst[8]=172;
av[9]=1;aa[9]=r[45];ab[9]=(r[109]^32'h80000000);adst[9]=173;
av[10]=1;aa[10]=r[46];ab[10]=(r[110]^32'h80000000);adst[10]=174;
av[11]=1;aa[11]=r[47];ab[11]=(r[111]^32'h80000000);adst[11]=175;
end
12'd4:begin // A
kind=1;
av[0]=1;aa[0]=r[48];ab[0]=(r[112]^32'h80000000);adst[0]=176;
av[1]=1;aa[1]=r[49];ab[1]=(r[113]^32'h80000000);adst[1]=177;
av[2]=1;aa[2]=r[50];ab[2]=(r[114]^32'h80000000);adst[2]=178;
av[3]=1;aa[3]=r[51];ab[3]=(r[115]^32'h80000000);adst[3]=179;
av[4]=1;aa[4]=r[52];ab[4]=(r[116]^32'h80000000);adst[4]=180;
av[5]=1;aa[5]=r[53];ab[5]=(r[117]^32'h80000000);adst[5]=181;
av[6]=1;aa[6]=r[54];ab[6]=(r[118]^32'h80000000);adst[6]=182;
av[7]=1;aa[7]=r[55];ab[7]=(r[119]^32'h80000000);adst[7]=183;
av[8]=1;aa[8]=r[56];ab[8]=(r[120]^32'h80000000);adst[8]=184;
av[9]=1;aa[9]=r[57];ab[9]=(r[121]^32'h80000000);adst[9]=185;
av[10]=1;aa[10]=r[58];ab[10]=(r[122]^32'h80000000);adst[10]=186;
av[11]=1;aa[11]=r[59];ab[11]=(r[123]^32'h80000000);adst[11]=187;
end
12'd5:begin // A
kind=1;
av[0]=1;aa[0]=r[60];ab[0]=(r[124]^32'h80000000);adst[0]=188;
av[1]=1;aa[1]=r[61];ab[1]=(r[125]^32'h80000000);adst[1]=189;
av[2]=1;aa[2]=r[62];ab[2]=(r[126]^32'h80000000);adst[2]=190;
end
12'd6:begin // M
kind=1;
mv[0]=1;ma[0]=r[128];mb[0]=r[128];mdst[0]=191;
mv[1]=1;ma[1]=r[129];mb[1]=r[129];mdst[1]=192;
mv[2]=1;ma[2]=r[130];mb[2]=r[130];mdst[2]=193;
mv[3]=1;ma[3]=r[131];mb[3]=r[131];mdst[3]=194;
end
12'd7:begin // A
kind=1;
av[0]=1;aa[0]=r[191];ab[0]=r[192];adst[0]=195;
av[1]=1;aa[1]=r[193];ab[1]=r[194];adst[1]=196;
end
12'd8:begin // A
kind=1;
av[0]=1;aa[0]=r[195];ab[0]=r[196];adst[0]=197;
end
12'd9:begin // M
kind=1;
mv[0]=1;ma[0]=r[132];mb[0]=r[132];mdst[0]=198;
mv[1]=1;ma[1]=r[133];mb[1]=r[133];mdst[1]=199;
mv[2]=1;ma[2]=r[134];mb[2]=r[134];mdst[2]=200;
mv[3]=1;ma[3]=r[135];mb[3]=r[135];mdst[3]=201;
end
12'd10:begin // A
kind=1;
av[0]=1;aa[0]=r[198];ab[0]=r[199];adst[0]=202;
av[1]=1;aa[1]=r[200];ab[1]=r[201];adst[1]=203;
end
12'd11:begin // A
kind=1;
av[0]=1;aa[0]=r[202];ab[0]=r[203];adst[0]=204;
end
12'd12:begin // A
kind=1;
av[0]=1;aa[0]=r[197];ab[0]=r[204];adst[0]=205;
end
12'd13:begin // M
kind=1;
mv[0]=1;ma[0]=r[136];mb[0]=r[136];mdst[0]=206;
mv[1]=1;ma[1]=r[137];mb[1]=r[137];mdst[1]=207;
mv[2]=1;ma[2]=r[138];mb[2]=r[138];mdst[2]=208;
mv[3]=1;ma[3]=r[139];mb[3]=r[139];mdst[3]=209;
end
12'd14:begin // A
kind=1;
av[0]=1;aa[0]=r[206];ab[0]=r[207];adst[0]=210;
av[1]=1;aa[1]=r[208];ab[1]=r[209];adst[1]=211;
end
12'd15:begin // A
kind=1;
av[0]=1;aa[0]=r[210];ab[0]=r[211];adst[0]=212;
end
12'd16:begin // A
kind=1;
av[0]=1;aa[0]=r[205];ab[0]=r[212];adst[0]=213;
end
12'd17:begin // M
kind=1;
mv[0]=1;ma[0]=r[140];mb[0]=r[140];mdst[0]=214;
mv[1]=1;ma[1]=r[141];mb[1]=r[141];mdst[1]=215;
mv[2]=1;ma[2]=r[142];mb[2]=r[142];mdst[2]=216;
mv[3]=1;ma[3]=r[143];mb[3]=r[143];mdst[3]=217;
end
12'd18:begin // A
kind=1;
av[0]=1;aa[0]=r[214];ab[0]=r[215];adst[0]=218;
av[1]=1;aa[1]=r[216];ab[1]=r[217];adst[1]=219;
end
12'd19:begin // A
kind=1;
av[0]=1;aa[0]=r[218];ab[0]=r[219];adst[0]=220;
end
12'd20:begin // A
kind=1;
av[0]=1;aa[0]=r[213];ab[0]=r[220];adst[0]=221;
end
12'd21:begin // M
kind=1;
mv[0]=1;ma[0]=r[144];mb[0]=r[144];mdst[0]=222;
mv[1]=1;ma[1]=r[145];mb[1]=r[145];mdst[1]=223;
mv[2]=1;ma[2]=r[146];mb[2]=r[146];mdst[2]=224;
mv[3]=1;ma[3]=r[147];mb[3]=r[147];mdst[3]=225;
end
12'd22:begin // A
kind=1;
av[0]=1;aa[0]=r[222];ab[0]=r[223];adst[0]=226;
av[1]=1;aa[1]=r[224];ab[1]=r[225];adst[1]=227;
end
12'd23:begin // A
kind=1;
av[0]=1;aa[0]=r[226];ab[0]=r[227];adst[0]=228;
end
12'd24:begin // A
kind=1;
av[0]=1;aa[0]=r[221];ab[0]=r[228];adst[0]=229;
end
12'd25:begin // M
kind=1;
mv[0]=1;ma[0]=r[148];mb[0]=r[148];mdst[0]=230;
mv[1]=1;ma[1]=r[149];mb[1]=r[149];mdst[1]=231;
mv[2]=1;ma[2]=r[150];mb[2]=r[150];mdst[2]=232;
mv[3]=1;ma[3]=r[151];mb[3]=r[151];mdst[3]=233;
end
12'd26:begin // A
kind=1;
av[0]=1;aa[0]=r[230];ab[0]=r[231];adst[0]=234;
av[1]=1;aa[1]=r[232];ab[1]=r[233];adst[1]=235;
end
12'd27:begin // A
kind=1;
av[0]=1;aa[0]=r[234];ab[0]=r[235];adst[0]=236;
end
12'd28:begin // A
kind=1;
av[0]=1;aa[0]=r[229];ab[0]=r[236];adst[0]=237;
end
12'd29:begin // M
kind=1;
mv[0]=1;ma[0]=r[152];mb[0]=r[152];mdst[0]=238;
mv[1]=1;ma[1]=r[153];mb[1]=r[153];mdst[1]=239;
mv[2]=1;ma[2]=r[154];mb[2]=r[154];mdst[2]=240;
mv[3]=1;ma[3]=r[155];mb[3]=r[155];mdst[3]=241;
end
12'd30:begin // A
kind=1;
av[0]=1;aa[0]=r[238];ab[0]=r[239];adst[0]=242;
av[1]=1;aa[1]=r[240];ab[1]=r[241];adst[1]=243;
end
12'd31:begin // A
kind=1;
av[0]=1;aa[0]=r[242];ab[0]=r[243];adst[0]=244;
end
12'd32:begin // A
kind=1;
av[0]=1;aa[0]=r[237];ab[0]=r[244];adst[0]=245;
end
12'd33:begin // M
kind=1;
mv[0]=1;ma[0]=r[156];mb[0]=r[156];mdst[0]=246;
mv[1]=1;ma[1]=r[157];mb[1]=r[157];mdst[1]=247;
mv[2]=1;ma[2]=r[158];mb[2]=r[158];mdst[2]=248;
mv[3]=1;ma[3]=r[159];mb[3]=r[159];mdst[3]=249;
end
12'd34:begin // A
kind=1;
av[0]=1;aa[0]=r[246];ab[0]=r[247];adst[0]=250;
av[1]=1;aa[1]=r[248];ab[1]=r[249];adst[1]=251;
end
12'd35:begin // A
kind=1;
av[0]=1;aa[0]=r[250];ab[0]=r[251];adst[0]=252;
end
12'd36:begin // A
kind=1;
av[0]=1;aa[0]=r[245];ab[0]=r[252];adst[0]=253;
end
12'd37:begin // M
kind=1;
mv[0]=1;ma[0]=r[160];mb[0]=r[160];mdst[0]=254;
mv[1]=1;ma[1]=r[161];mb[1]=r[161];mdst[1]=255;
mv[2]=1;ma[2]=r[162];mb[2]=r[162];mdst[2]=256;
mv[3]=1;ma[3]=r[163];mb[3]=r[163];mdst[3]=257;
end
12'd38:begin // A
kind=1;
av[0]=1;aa[0]=r[254];ab[0]=r[255];adst[0]=258;
av[1]=1;aa[1]=r[256];ab[1]=r[257];adst[1]=259;
end
12'd39:begin // A
kind=1;
av[0]=1;aa[0]=r[258];ab[0]=r[259];adst[0]=260;
end
12'd40:begin // A
kind=1;
av[0]=1;aa[0]=r[253];ab[0]=r[260];adst[0]=261;
end
12'd41:begin // M
kind=1;
mv[0]=1;ma[0]=r[164];mb[0]=r[164];mdst[0]=262;
mv[1]=1;ma[1]=r[165];mb[1]=r[165];mdst[1]=263;
mv[2]=1;ma[2]=r[166];mb[2]=r[166];mdst[2]=264;
mv[3]=1;ma[3]=r[167];mb[3]=r[167];mdst[3]=265;
end
12'd42:begin // A
kind=1;
av[0]=1;aa[0]=r[262];ab[0]=r[263];adst[0]=266;
av[1]=1;aa[1]=r[264];ab[1]=r[265];adst[1]=267;
end
12'd43:begin // A
kind=1;
av[0]=1;aa[0]=r[266];ab[0]=r[267];adst[0]=268;
end
12'd44:begin // A
kind=1;
av[0]=1;aa[0]=r[261];ab[0]=r[268];adst[0]=269;
end
12'd45:begin // M
kind=1;
mv[0]=1;ma[0]=r[168];mb[0]=r[168];mdst[0]=270;
mv[1]=1;ma[1]=r[169];mb[1]=r[169];mdst[1]=271;
mv[2]=1;ma[2]=r[170];mb[2]=r[170];mdst[2]=272;
mv[3]=1;ma[3]=r[171];mb[3]=r[171];mdst[3]=273;
end
12'd46:begin // A
kind=1;
av[0]=1;aa[0]=r[270];ab[0]=r[271];adst[0]=274;
av[1]=1;aa[1]=r[272];ab[1]=r[273];adst[1]=275;
end
12'd47:begin // A
kind=1;
av[0]=1;aa[0]=r[274];ab[0]=r[275];adst[0]=276;
end
12'd48:begin // A
kind=1;
av[0]=1;aa[0]=r[269];ab[0]=r[276];adst[0]=277;
end
12'd49:begin // M
kind=1;
mv[0]=1;ma[0]=r[172];mb[0]=r[172];mdst[0]=278;
mv[1]=1;ma[1]=r[173];mb[1]=r[173];mdst[1]=279;
mv[2]=1;ma[2]=r[174];mb[2]=r[174];mdst[2]=280;
mv[3]=1;ma[3]=r[175];mb[3]=r[175];mdst[3]=281;
end
12'd50:begin // A
kind=1;
av[0]=1;aa[0]=r[278];ab[0]=r[279];adst[0]=282;
av[1]=1;aa[1]=r[280];ab[1]=r[281];adst[1]=283;
end
12'd51:begin // A
kind=1;
av[0]=1;aa[0]=r[282];ab[0]=r[283];adst[0]=284;
end
12'd52:begin // A
kind=1;
av[0]=1;aa[0]=r[277];ab[0]=r[284];adst[0]=285;
end
12'd53:begin // M
kind=1;
mv[0]=1;ma[0]=r[176];mb[0]=r[176];mdst[0]=286;
mv[1]=1;ma[1]=r[177];mb[1]=r[177];mdst[1]=287;
mv[2]=1;ma[2]=r[178];mb[2]=r[178];mdst[2]=288;
mv[3]=1;ma[3]=r[179];mb[3]=r[179];mdst[3]=289;
end
12'd54:begin // A
kind=1;
av[0]=1;aa[0]=r[286];ab[0]=r[287];adst[0]=290;
av[1]=1;aa[1]=r[288];ab[1]=r[289];adst[1]=291;
end
12'd55:begin // A
kind=1;
av[0]=1;aa[0]=r[290];ab[0]=r[291];adst[0]=292;
end
12'd56:begin // A
kind=1;
av[0]=1;aa[0]=r[285];ab[0]=r[292];adst[0]=293;
end
12'd57:begin // M
kind=1;
mv[0]=1;ma[0]=r[180];mb[0]=r[180];mdst[0]=294;
mv[1]=1;ma[1]=r[181];mb[1]=r[181];mdst[1]=295;
mv[2]=1;ma[2]=r[182];mb[2]=r[182];mdst[2]=296;
mv[3]=1;ma[3]=r[183];mb[3]=r[183];mdst[3]=297;
end
12'd58:begin // A
kind=1;
av[0]=1;aa[0]=r[294];ab[0]=r[295];adst[0]=298;
av[1]=1;aa[1]=r[296];ab[1]=r[297];adst[1]=299;
end
12'd59:begin // A
kind=1;
av[0]=1;aa[0]=r[298];ab[0]=r[299];adst[0]=300;
end
12'd60:begin // A
kind=1;
av[0]=1;aa[0]=r[293];ab[0]=r[300];adst[0]=301;
end
12'd61:begin // M
kind=1;
mv[0]=1;ma[0]=r[184];mb[0]=r[184];mdst[0]=302;
mv[1]=1;ma[1]=r[185];mb[1]=r[185];mdst[1]=303;
mv[2]=1;ma[2]=r[186];mb[2]=r[186];mdst[2]=304;
mv[3]=1;ma[3]=r[187];mb[3]=r[187];mdst[3]=305;
end
12'd62:begin // A
kind=1;
av[0]=1;aa[0]=r[302];ab[0]=r[303];adst[0]=306;
av[1]=1;aa[1]=r[304];ab[1]=r[305];adst[1]=307;
end
12'd63:begin // A
kind=1;
av[0]=1;aa[0]=r[306];ab[0]=r[307];adst[0]=308;
end
12'd64:begin // A
kind=1;
av[0]=1;aa[0]=r[301];ab[0]=r[308];adst[0]=309;
end
12'd65:begin // M
kind=1;
mv[0]=1;ma[0]=r[188];mb[0]=r[188];mdst[0]=310;
mv[1]=1;ma[1]=r[189];mb[1]=r[189];mdst[1]=311;
mv[2]=1;ma[2]=r[190];mb[2]=r[190];mdst[2]=312;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=313;
end
12'd66:begin // A
kind=1;
av[0]=1;aa[0]=r[310];ab[0]=r[311];adst[0]=314;
av[1]=1;aa[1]=r[312];ab[1]=r[313];adst[1]=315;
end
12'd67:begin // A
kind=1;
av[0]=1;aa[0]=r[314];ab[0]=r[315];adst[0]=316;
end
12'd68:begin // A
kind=1;
av[0]=1;aa[0]=r[309];ab[0]=r[316];adst[0]=317;
end
12'd69:begin // SQRT
kind=3;special_op=3'd1;special_a=r[317];special_dst=318;
end
12'd70:begin // COPY
kind=2;copy_dst=900;copy_value=r[318];
end
default:kind=4;
endcase
4'd9:case(pc)
12'd0:begin // RECIP
kind=3;special_op=3'd0;special_a=m06_max(r[0],32'h33d6bf95);special_dst=128;
end
12'd1:begin // RECIP
kind=3;special_op=3'd0;special_a=m06_max(r[1],32'h33d6bf95);special_dst=129;
end
12'd2:begin // A
kind=1;
av[0]=1;aa[0]=r[128];ab[0]=r[129];adst[0]=130;
end
12'd3:begin // RECIP
kind=3;special_op=3'd0;special_a=r[130];special_dst=131;
end
12'd4:begin // M
kind=1;
mv[0]=1;ma[0]=r[128];mb[0]=r[131];mdst[0]=132;
mv[1]=1;ma[1]=r[129];mb[1]=r[131];mdst[1]=133;
end
12'd5:begin // COPY
kind=2;copy_dst=900;copy_value=r[132];
end
12'd6:begin // COPY
kind=2;copy_dst=901;copy_value=r[133];
end
default:kind=4;
endcase
4'd10:case(pc)
12'd0:begin // RECIP
kind=3;special_op=3'd0;special_a=r[3];special_dst=128;
end
12'd1:begin // M
kind=1;
mv[0]=1;ma[0]=r[0];mb[0]=r[128];mdst[0]=129;
end
12'd2:begin // QDELTA
kind=2;copy_dst=130;copy_value=m06_fixed_float($signed(m06_quant(r[129],-512,511)),0);
end
12'd3:begin // M
kind=1;
mv[0]=1;ma[0]=r[130];mb[0]=r[3];mdst[0]=131;
end
12'd4:begin // M
kind=1;
mv[0]=1;ma[0]=r[131];mb[0]=r[6];mdst[0]=132;
end
12'd5:begin // COPY
kind=2;copy_dst=900;copy_value=r[132];
end
12'd6:begin // COPY
kind=2;copy_dst=930;copy_value=r[130];
end
12'd7:begin // RECIP
kind=3;special_op=3'd0;special_a=r[4];special_dst=133;
end
12'd8:begin // M
kind=1;
mv[0]=1;ma[0]=r[1];mb[0]=r[133];mdst[0]=134;
end
12'd9:begin // QDELTA
kind=2;copy_dst=135;copy_value=m06_fixed_float($signed(m06_quant(r[134],-512,511)),0);
end
12'd10:begin // M
kind=1;
mv[0]=1;ma[0]=r[135];mb[0]=r[4];mdst[0]=136;
end
12'd11:begin // M
kind=1;
mv[0]=1;ma[0]=r[136];mb[0]=r[6];mdst[0]=137;
end
12'd12:begin // COPY
kind=2;copy_dst=901;copy_value=r[137];
end
12'd13:begin // COPY
kind=2;copy_dst=931;copy_value=r[135];
end
12'd14:begin // RECIP
kind=3;special_op=3'd0;special_a=r[5];special_dst=138;
end
12'd15:begin // M
kind=1;
mv[0]=1;ma[0]=r[2];mb[0]=r[138];mdst[0]=139;
end
12'd16:begin // QDELTA
kind=2;copy_dst=140;copy_value=m06_fixed_float($signed(m06_quant(r[139],-512,511)),0);
end
12'd17:begin // M
kind=1;
mv[0]=1;ma[0]=r[140];mb[0]=r[5];mdst[0]=141;
end
12'd18:begin // M
kind=1;
mv[0]=1;ma[0]=r[141];mb[0]=r[6];mdst[0]=142;
end
12'd19:begin // COPY
kind=2;copy_dst=902;copy_value=r[142];
end
12'd20:begin // COPY
kind=2;copy_dst=932;copy_value=r[140];
end
default:kind=4;
endcase
4'd11:case(pc)
12'd0:begin // TANH
kind=3;special_op=3'd3;special_a=r[17];special_dst=128;
end
12'd1:begin // TANH
kind=3;special_op=3'd3;special_a=r[18];special_dst=129;
end
12'd2:begin // TANH
kind=3;special_op=3'd3;special_a=r[19];special_dst=130;
end
12'd3:begin // EXP
kind=3;special_op=3'd2;special_a=r[3];special_dst=131;
end
12'd4:begin // EXP
kind=3;special_op=3'd2;special_a=r[4];special_dst=132;
end
12'd5:begin // EXP
kind=3;special_op=3'd2;special_a=r[5];special_dst=133;
end
12'd6:begin // M
kind=1;
mv[0]=1;ma[0]=r[6];mb[0]=r[6];mdst[0]=134;
mv[1]=1;ma[1]=r[7];mb[1]=r[7];mdst[1]=135;
mv[2]=1;ma[2]=r[8];mb[2]=r[8];mdst[2]=136;
mv[3]=1;ma[3]=r[9];mb[3]=r[9];mdst[3]=137;
end
12'd7:begin // M
kind=1;
mv[0]=1;ma[0]=r[134];mb[0]=32'h3f800000;mdst[0]=138;
mv[1]=1;ma[1]=r[135];mb[1]=32'h3f800000;mdst[1]=139;
mv[2]=1;ma[2]=r[136];mb[2]=32'h3f800000;mdst[2]=140;
mv[3]=1;ma[3]=r[137];mb[3]=32'h3f800000;mdst[3]=141;
end
12'd8:begin // A
kind=1;
av[0]=1;aa[0]=r[138];ab[0]=r[139];adst[0]=142;
av[1]=1;aa[1]=r[140];ab[1]=r[141];adst[1]=143;
end
12'd9:begin // A
kind=1;
av[0]=1;aa[0]=r[142];ab[0]=r[143];adst[0]=144;
end
12'd10:begin // A
kind=1;
av[0]=1;aa[0]=32'h3f800000;ab[0]=(r[144]^32'h80000000);adst[0]=145;
end
12'd11:begin // SQRT
kind=3;special_op=3'd1;special_a=r[145];special_dst=146;
end
12'd12:begin // M
kind=1;
mv[0]=1;ma[0]=(r[32]==0?r[146]:r[6]);mb[0]=(r[32]==0?r[146]:r[6]);mdst[0]=147;
mv[1]=1;ma[1]=(r[32]==1?r[146]:r[7]);mb[1]=(r[32]==1?r[146]:r[7]);mdst[1]=148;
mv[2]=1;ma[2]=(r[32]==2?r[146]:r[8]);mb[2]=(r[32]==2?r[146]:r[8]);mdst[2]=149;
mv[3]=1;ma[3]=(r[32]==3?r[146]:r[9]);mb[3]=(r[32]==3?r[146]:r[9]);mdst[3]=150;
end
12'd13:begin // A
kind=1;
av[0]=1;aa[0]=r[147];ab[0]=r[148];adst[0]=151;
av[1]=1;aa[1]=r[149];ab[1]=r[150];adst[1]=152;
end
12'd14:begin // A
kind=1;
av[0]=1;aa[0]=r[151];ab[0]=r[152];adst[0]=153;
end
12'd15:begin // SQRT
kind=3;special_op=3'd1;special_a=r[153];special_dst=154;
end
12'd16:begin // RECIP
kind=3;special_op=3'd0;special_a=r[154];special_dst=155;
end
12'd17:begin // M
kind=1;
mv[0]=1;ma[0]=(r[32]==0?r[146]:r[6]);mb[0]=r[155];mdst[0]=156;
mv[1]=1;ma[1]=(r[32]==1?r[146]:r[7]);mb[1]=r[155];mdst[1]=157;
mv[2]=1;ma[2]=(r[32]==2?r[146]:r[8]);mb[2]=r[155];mdst[2]=158;
mv[3]=1;ma[3]=(r[32]==3?r[146]:r[9]);mb[3]=r[155];mdst[3]=159;
end
12'd18:begin // M
kind=1;
mv[0]=1;ma[0]=r[157];mb[0]=r[157];mdst[0]=160;
mv[1]=1;ma[1]=r[158];mb[1]=r[158];mdst[1]=161;
mv[2]=1;ma[2]=r[159];mb[2]=r[159];mdst[2]=162;
mv[3]=1;ma[3]=r[157];mb[3]=r[158];mdst[3]=163;
mv[4]=1;ma[4]=r[157];mb[4]=r[159];mdst[4]=164;
mv[5]=1;ma[5]=r[158];mb[5]=r[159];mdst[5]=165;
mv[6]=1;ma[6]=r[156];mb[6]=r[157];mdst[6]=166;
mv[7]=1;ma[7]=r[156];mb[7]=r[158];mdst[7]=167;
mv[8]=1;ma[8]=r[156];mb[8]=r[159];mdst[8]=168;
end
12'd19:begin // A
kind=1;
av[0]=1;aa[0]=r[161];ab[0]=r[162];adst[0]=169;
av[1]=1;aa[1]=r[160];ab[1]=r[162];adst[1]=170;
av[2]=1;aa[2]=r[160];ab[2]=r[161];adst[2]=171;
av[3]=1;aa[3]=r[163];ab[3]=(r[168]^32'h80000000);adst[3]=172;
av[4]=1;aa[4]=r[164];ab[4]=r[167];adst[4]=173;
av[5]=1;aa[5]=r[163];ab[5]=r[168];adst[5]=174;
av[6]=1;aa[6]=r[165];ab[6]=(r[166]^32'h80000000);adst[6]=175;
av[7]=1;aa[7]=r[164];ab[7]=(r[167]^32'h80000000);adst[7]=176;
av[8]=1;aa[8]=r[165];ab[8]=r[166];adst[8]=177;
end
12'd20:begin // M
kind=1;
mv[0]=1;ma[0]=r[169];mb[0]=32'h40000000;mdst[0]=178;
mv[1]=1;ma[1]=r[170];mb[1]=32'h40000000;mdst[1]=179;
mv[2]=1;ma[2]=r[171];mb[2]=32'h40000000;mdst[2]=180;
mv[3]=1;ma[3]=r[172];mb[3]=32'h40000000;mdst[3]=181;
mv[4]=1;ma[4]=r[173];mb[4]=32'h40000000;mdst[4]=182;
mv[5]=1;ma[5]=r[174];mb[5]=32'h40000000;mdst[5]=183;
mv[6]=1;ma[6]=r[175];mb[6]=32'h40000000;mdst[6]=184;
mv[7]=1;ma[7]=r[176];mb[7]=32'h40000000;mdst[7]=185;
mv[8]=1;ma[8]=r[177];mb[8]=32'h40000000;mdst[8]=186;
end
12'd21:begin // A
kind=1;
av[0]=1;aa[0]=32'h3f800000;ab[0]=(r[178]^32'h80000000);adst[0]=187;
av[1]=1;aa[1]=32'h3f800000;ab[1]=(r[179]^32'h80000000);adst[1]=188;
av[2]=1;aa[2]=32'h3f800000;ab[2]=(r[180]^32'h80000000);adst[2]=189;
end
12'd22:begin // M
kind=1;
mv[0]=1;ma[0]=r[131];mb[0]=r[131];mdst[0]=190;
mv[1]=1;ma[1]=r[132];mb[1]=r[132];mdst[1]=191;
mv[2]=1;ma[2]=r[133];mb[2]=r[133];mdst[2]=192;
end
12'd23:begin // M
kind=1;
mv[0]=1;ma[0]=r[187];mb[0]=r[190];mdst[0]=193;
mv[1]=1;ma[1]=r[181];mb[1]=r[191];mdst[1]=194;
mv[2]=1;ma[2]=r[182];mb[2]=r[192];mdst[2]=195;
mv[3]=1;ma[3]=r[183];mb[3]=r[190];mdst[3]=196;
mv[4]=1;ma[4]=r[188];mb[4]=r[191];mdst[4]=197;
mv[5]=1;ma[5]=r[184];mb[5]=r[192];mdst[5]=198;
mv[6]=1;ma[6]=r[185];mb[6]=r[190];mdst[6]=199;
mv[7]=1;ma[7]=r[186];mb[7]=r[191];mdst[7]=200;
mv[8]=1;ma[8]=r[189];mb[8]=r[192];mdst[8]=201;
end
12'd24:begin // M
kind=1;
mv[0]=1;ma[0]=r[193];mb[0]=r[187];mdst[0]=202;
mv[1]=1;ma[1]=r[194];mb[1]=r[181];mdst[1]=203;
mv[2]=1;ma[2]=r[195];mb[2]=r[182];mdst[2]=204;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=205;
mv[4]=1;ma[4]=r[193];mb[4]=r[183];mdst[4]=206;
mv[5]=1;ma[5]=r[194];mb[5]=r[188];mdst[5]=207;
mv[6]=1;ma[6]=r[195];mb[6]=r[184];mdst[6]=208;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=209;
mv[8]=1;ma[8]=r[193];mb[8]=r[185];mdst[8]=210;
mv[9]=1;ma[9]=r[194];mb[9]=r[186];mdst[9]=211;
mv[10]=1;ma[10]=r[195];mb[10]=r[189];mdst[10]=212;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=213;
end
12'd25:begin // M
kind=1;
mv[0]=1;ma[0]=r[196];mb[0]=r[187];mdst[0]=214;
mv[1]=1;ma[1]=r[197];mb[1]=r[181];mdst[1]=215;
mv[2]=1;ma[2]=r[198];mb[2]=r[182];mdst[2]=216;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=217;
mv[4]=1;ma[4]=r[196];mb[4]=r[183];mdst[4]=218;
mv[5]=1;ma[5]=r[197];mb[5]=r[188];mdst[5]=219;
mv[6]=1;ma[6]=r[198];mb[6]=r[184];mdst[6]=220;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=221;
mv[8]=1;ma[8]=r[196];mb[8]=r[185];mdst[8]=222;
mv[9]=1;ma[9]=r[197];mb[9]=r[186];mdst[9]=223;
mv[10]=1;ma[10]=r[198];mb[10]=r[189];mdst[10]=224;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=225;
end
12'd26:begin // M
kind=1;
mv[0]=1;ma[0]=r[199];mb[0]=r[187];mdst[0]=226;
mv[1]=1;ma[1]=r[200];mb[1]=r[181];mdst[1]=227;
mv[2]=1;ma[2]=r[201];mb[2]=r[182];mdst[2]=228;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=229;
mv[4]=1;ma[4]=r[199];mb[4]=r[183];mdst[4]=230;
mv[5]=1;ma[5]=r[200];mb[5]=r[188];mdst[5]=231;
mv[6]=1;ma[6]=r[201];mb[6]=r[184];mdst[6]=232;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=233;
mv[8]=1;ma[8]=r[199];mb[8]=r[185];mdst[8]=234;
mv[9]=1;ma[9]=r[200];mb[9]=r[186];mdst[9]=235;
mv[10]=1;ma[10]=r[201];mb[10]=r[189];mdst[10]=236;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=237;
end
12'd27:begin // A
kind=1;
av[0]=1;aa[0]=r[202];ab[0]=r[203];adst[0]=238;
av[1]=1;aa[1]=r[204];ab[1]=r[205];adst[1]=239;
av[2]=1;aa[2]=r[206];ab[2]=r[207];adst[2]=240;
av[3]=1;aa[3]=r[208];ab[3]=r[209];adst[3]=241;
av[4]=1;aa[4]=r[210];ab[4]=r[211];adst[4]=242;
av[5]=1;aa[5]=r[212];ab[5]=r[213];adst[5]=243;
av[6]=1;aa[6]=r[214];ab[6]=r[215];adst[6]=244;
av[7]=1;aa[7]=r[216];ab[7]=r[217];adst[7]=245;
av[8]=1;aa[8]=r[218];ab[8]=r[219];adst[8]=246;
av[9]=1;aa[9]=r[220];ab[9]=r[221];adst[9]=247;
av[10]=1;aa[10]=r[222];ab[10]=r[223];adst[10]=248;
av[11]=1;aa[11]=r[224];ab[11]=r[225];adst[11]=249;
end
12'd28:begin // A
kind=1;
av[0]=1;aa[0]=r[226];ab[0]=r[227];adst[0]=250;
av[1]=1;aa[1]=r[228];ab[1]=r[229];adst[1]=251;
av[2]=1;aa[2]=r[230];ab[2]=r[231];adst[2]=252;
av[3]=1;aa[3]=r[232];ab[3]=r[233];adst[3]=253;
av[4]=1;aa[4]=r[234];ab[4]=r[235];adst[4]=254;
av[5]=1;aa[5]=r[236];ab[5]=r[237];adst[5]=255;
end
12'd29:begin // A
kind=1;
av[0]=1;aa[0]=r[238];ab[0]=r[239];adst[0]=256;
av[1]=1;aa[1]=r[240];ab[1]=r[241];adst[1]=257;
av[2]=1;aa[2]=r[242];ab[2]=r[243];adst[2]=258;
av[3]=1;aa[3]=r[244];ab[3]=r[245];adst[3]=259;
av[4]=1;aa[4]=r[246];ab[4]=r[247];adst[4]=260;
av[5]=1;aa[5]=r[248];ab[5]=r[249];adst[5]=261;
av[6]=1;aa[6]=r[250];ab[6]=r[251];adst[6]=262;
av[7]=1;aa[7]=r[252];ab[7]=r[253];adst[7]=263;
av[8]=1;aa[8]=r[254];ab[8]=r[255];adst[8]=264;
end
12'd30:begin // M
kind=1;
mv[0]=1;ma[0]=r[20];mb[0]=r[256];mdst[0]=265;
mv[1]=1;ma[1]=r[21];mb[1]=r[259];mdst[1]=266;
mv[2]=1;ma[2]=r[22];mb[2]=r[262];mdst[2]=267;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=268;
mv[4]=1;ma[4]=r[20];mb[4]=r[257];mdst[4]=269;
mv[5]=1;ma[5]=r[21];mb[5]=r[260];mdst[5]=270;
mv[6]=1;ma[6]=r[22];mb[6]=r[263];mdst[6]=271;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=272;
mv[8]=1;ma[8]=r[20];mb[8]=r[258];mdst[8]=273;
mv[9]=1;ma[9]=r[21];mb[9]=r[261];mdst[9]=274;
mv[10]=1;ma[10]=r[22];mb[10]=r[264];mdst[10]=275;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=276;
end
12'd31:begin // M
kind=1;
mv[0]=1;ma[0]=r[24];mb[0]=r[256];mdst[0]=277;
mv[1]=1;ma[1]=r[25];mb[1]=r[259];mdst[1]=278;
mv[2]=1;ma[2]=r[26];mb[2]=r[262];mdst[2]=279;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=280;
mv[4]=1;ma[4]=r[24];mb[4]=r[257];mdst[4]=281;
mv[5]=1;ma[5]=r[25];mb[5]=r[260];mdst[5]=282;
mv[6]=1;ma[6]=r[26];mb[6]=r[263];mdst[6]=283;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=284;
mv[8]=1;ma[8]=r[24];mb[8]=r[258];mdst[8]=285;
mv[9]=1;ma[9]=r[25];mb[9]=r[261];mdst[9]=286;
mv[10]=1;ma[10]=r[26];mb[10]=r[264];mdst[10]=287;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=288;
end
12'd32:begin // M
kind=1;
mv[0]=1;ma[0]=r[28];mb[0]=r[256];mdst[0]=289;
mv[1]=1;ma[1]=r[29];mb[1]=r[259];mdst[1]=290;
mv[2]=1;ma[2]=r[30];mb[2]=r[262];mdst[2]=291;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=292;
mv[4]=1;ma[4]=r[28];mb[4]=r[257];mdst[4]=293;
mv[5]=1;ma[5]=r[29];mb[5]=r[260];mdst[5]=294;
mv[6]=1;ma[6]=r[30];mb[6]=r[263];mdst[6]=295;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=296;
mv[8]=1;ma[8]=r[28];mb[8]=r[258];mdst[8]=297;
mv[9]=1;ma[9]=r[29];mb[9]=r[261];mdst[9]=298;
mv[10]=1;ma[10]=r[30];mb[10]=r[264];mdst[10]=299;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=300;
end
12'd33:begin // A
kind=1;
av[0]=1;aa[0]=r[265];ab[0]=r[266];adst[0]=301;
av[1]=1;aa[1]=r[267];ab[1]=r[268];adst[1]=302;
av[2]=1;aa[2]=r[269];ab[2]=r[270];adst[2]=303;
av[3]=1;aa[3]=r[271];ab[3]=r[272];adst[3]=304;
av[4]=1;aa[4]=r[273];ab[4]=r[274];adst[4]=305;
av[5]=1;aa[5]=r[275];ab[5]=r[276];adst[5]=306;
av[6]=1;aa[6]=r[277];ab[6]=r[278];adst[6]=307;
av[7]=1;aa[7]=r[279];ab[7]=r[280];adst[7]=308;
av[8]=1;aa[8]=r[281];ab[8]=r[282];adst[8]=309;
av[9]=1;aa[9]=r[283];ab[9]=r[284];adst[9]=310;
av[10]=1;aa[10]=r[285];ab[10]=r[286];adst[10]=311;
av[11]=1;aa[11]=r[287];ab[11]=r[288];adst[11]=312;
end
12'd34:begin // A
kind=1;
av[0]=1;aa[0]=r[289];ab[0]=r[290];adst[0]=313;
av[1]=1;aa[1]=r[291];ab[1]=r[292];adst[1]=314;
av[2]=1;aa[2]=r[293];ab[2]=r[294];adst[2]=315;
av[3]=1;aa[3]=r[295];ab[3]=r[296];adst[3]=316;
av[4]=1;aa[4]=r[297];ab[4]=r[298];adst[4]=317;
av[5]=1;aa[5]=r[299];ab[5]=r[300];adst[5]=318;
end
12'd35:begin // A
kind=1;
av[0]=1;aa[0]=r[301];ab[0]=r[302];adst[0]=319;
av[1]=1;aa[1]=r[303];ab[1]=r[304];adst[1]=320;
av[2]=1;aa[2]=r[305];ab[2]=r[306];adst[2]=321;
av[3]=1;aa[3]=r[307];ab[3]=r[308];adst[3]=322;
av[4]=1;aa[4]=r[309];ab[4]=r[310];adst[4]=323;
av[5]=1;aa[5]=r[311];ab[5]=r[312];adst[5]=324;
av[6]=1;aa[6]=r[313];ab[6]=r[314];adst[6]=325;
av[7]=1;aa[7]=r[315];ab[7]=r[316];adst[7]=326;
av[8]=1;aa[8]=r[317];ab[8]=r[318];adst[8]=327;
end
12'd36:begin // M
kind=1;
mv[0]=1;ma[0]=r[319];mb[0]=r[20];mdst[0]=328;
mv[1]=1;ma[1]=r[320];mb[1]=r[21];mdst[1]=329;
mv[2]=1;ma[2]=r[321];mb[2]=r[22];mdst[2]=330;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=331;
mv[4]=1;ma[4]=r[319];mb[4]=r[24];mdst[4]=332;
mv[5]=1;ma[5]=r[320];mb[5]=r[25];mdst[5]=333;
mv[6]=1;ma[6]=r[321];mb[6]=r[26];mdst[6]=334;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=335;
mv[8]=1;ma[8]=r[319];mb[8]=r[28];mdst[8]=336;
mv[9]=1;ma[9]=r[320];mb[9]=r[29];mdst[9]=337;
mv[10]=1;ma[10]=r[321];mb[10]=r[30];mdst[10]=338;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=339;
end
12'd37:begin // M
kind=1;
mv[0]=1;ma[0]=r[322];mb[0]=r[20];mdst[0]=340;
mv[1]=1;ma[1]=r[323];mb[1]=r[21];mdst[1]=341;
mv[2]=1;ma[2]=r[324];mb[2]=r[22];mdst[2]=342;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=343;
mv[4]=1;ma[4]=r[322];mb[4]=r[24];mdst[4]=344;
mv[5]=1;ma[5]=r[323];mb[5]=r[25];mdst[5]=345;
mv[6]=1;ma[6]=r[324];mb[6]=r[26];mdst[6]=346;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=347;
mv[8]=1;ma[8]=r[322];mb[8]=r[28];mdst[8]=348;
mv[9]=1;ma[9]=r[323];mb[9]=r[29];mdst[9]=349;
mv[10]=1;ma[10]=r[324];mb[10]=r[30];mdst[10]=350;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=351;
end
12'd38:begin // M
kind=1;
mv[0]=1;ma[0]=r[325];mb[0]=r[20];mdst[0]=352;
mv[1]=1;ma[1]=r[326];mb[1]=r[21];mdst[1]=353;
mv[2]=1;ma[2]=r[327];mb[2]=r[22];mdst[2]=354;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=355;
mv[4]=1;ma[4]=r[325];mb[4]=r[24];mdst[4]=356;
mv[5]=1;ma[5]=r[326];mb[5]=r[25];mdst[5]=357;
mv[6]=1;ma[6]=r[327];mb[6]=r[26];mdst[6]=358;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=359;
mv[8]=1;ma[8]=r[325];mb[8]=r[28];mdst[8]=360;
mv[9]=1;ma[9]=r[326];mb[9]=r[29];mdst[9]=361;
mv[10]=1;ma[10]=r[327];mb[10]=r[30];mdst[10]=362;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=363;
end
12'd39:begin // A
kind=1;
av[0]=1;aa[0]=r[328];ab[0]=r[329];adst[0]=364;
av[1]=1;aa[1]=r[330];ab[1]=r[331];adst[1]=365;
av[2]=1;aa[2]=r[332];ab[2]=r[333];adst[2]=366;
av[3]=1;aa[3]=r[334];ab[3]=r[335];adst[3]=367;
av[4]=1;aa[4]=r[336];ab[4]=r[337];adst[4]=368;
av[5]=1;aa[5]=r[338];ab[5]=r[339];adst[5]=369;
av[6]=1;aa[6]=r[340];ab[6]=r[341];adst[6]=370;
av[7]=1;aa[7]=r[342];ab[7]=r[343];adst[7]=371;
av[8]=1;aa[8]=r[344];ab[8]=r[345];adst[8]=372;
av[9]=1;aa[9]=r[346];ab[9]=r[347];adst[9]=373;
av[10]=1;aa[10]=r[348];ab[10]=r[349];adst[10]=374;
av[11]=1;aa[11]=r[350];ab[11]=r[351];adst[11]=375;
end
12'd40:begin // A
kind=1;
av[0]=1;aa[0]=r[352];ab[0]=r[353];adst[0]=376;
av[1]=1;aa[1]=r[354];ab[1]=r[355];adst[1]=377;
av[2]=1;aa[2]=r[356];ab[2]=r[357];adst[2]=378;
av[3]=1;aa[3]=r[358];ab[3]=r[359];adst[3]=379;
av[4]=1;aa[4]=r[360];ab[4]=r[361];adst[4]=380;
av[5]=1;aa[5]=r[362];ab[5]=r[363];adst[5]=381;
end
12'd41:begin // A
kind=1;
av[0]=1;aa[0]=r[364];ab[0]=r[365];adst[0]=382;
av[1]=1;aa[1]=r[366];ab[1]=r[367];adst[1]=383;
av[2]=1;aa[2]=r[368];ab[2]=r[369];adst[2]=384;
av[3]=1;aa[3]=r[370];ab[3]=r[371];adst[3]=385;
av[4]=1;aa[4]=r[372];ab[4]=r[373];adst[4]=386;
av[5]=1;aa[5]=r[374];ab[5]=r[375];adst[5]=387;
av[6]=1;aa[6]=r[376];ab[6]=r[377];adst[6]=388;
av[7]=1;aa[7]=r[378];ab[7]=r[379];adst[7]=389;
av[8]=1;aa[8]=r[380];ab[8]=r[381];adst[8]=390;
end
12'd42:begin // M
kind=1;
mv[0]=1;ma[0]=r[128];mb[0]=32'h3c03126f;mdst[0]=391;
mv[1]=1;ma[1]=r[129];mb[1]=32'h3c03126f;mdst[1]=392;
mv[2]=1;ma[2]=r[130];mb[2]=32'h3c03126f;mdst[2]=393;
end
12'd43:begin // A
kind=1;
av[0]=1;aa[0]=r[14];ab[0]=r[0];adst[0]=394;
av[1]=1;aa[1]=r[15];ab[1]=r[1];adst[1]=395;
av[2]=1;aa[2]=r[16];ab[2]=r[2];adst[2]=396;
end
12'd44:begin // A
kind=1;
av[0]=1;aa[0]=r[394];ab[0]=r[391];adst[0]=397;
av[1]=1;aa[1]=r[395];ab[1]=r[392];adst[1]=398;
av[2]=1;aa[2]=r[396];ab[2]=r[393];adst[2]=399;
end
12'd45:begin // M
kind=1;
mv[0]=1;ma[0]=r[20];mb[0]=r[397];mdst[0]=400;
mv[1]=1;ma[1]=r[21];mb[1]=r[398];mdst[1]=401;
mv[2]=1;ma[2]=r[22];mb[2]=r[399];mdst[2]=402;
mv[3]=1;ma[3]=32'h00000000;mb[3]=32'h00000000;mdst[3]=403;
mv[4]=1;ma[4]=r[24];mb[4]=r[397];mdst[4]=404;
mv[5]=1;ma[5]=r[25];mb[5]=r[398];mdst[5]=405;
mv[6]=1;ma[6]=r[26];mb[6]=r[399];mdst[6]=406;
mv[7]=1;ma[7]=32'h00000000;mb[7]=32'h00000000;mdst[7]=407;
mv[8]=1;ma[8]=r[28];mb[8]=r[397];mdst[8]=408;
mv[9]=1;ma[9]=r[29];mb[9]=r[398];mdst[9]=409;
mv[10]=1;ma[10]=r[30];mb[10]=r[399];mdst[10]=410;
mv[11]=1;ma[11]=32'h00000000;mb[11]=32'h00000000;mdst[11]=411;
end
12'd46:begin // A
kind=1;
av[0]=1;aa[0]=r[400];ab[0]=r[401];adst[0]=412;
av[1]=1;aa[1]=r[402];ab[1]=r[403];adst[1]=413;
av[2]=1;aa[2]=r[404];ab[2]=r[405];adst[2]=414;
av[3]=1;aa[3]=r[406];ab[3]=r[407];adst[3]=415;
av[4]=1;aa[4]=r[408];ab[4]=r[409];adst[4]=416;
av[5]=1;aa[5]=r[410];ab[5]=r[411];adst[5]=417;
end
12'd47:begin // A
kind=1;
av[0]=1;aa[0]=r[412];ab[0]=r[413];adst[0]=418;
av[1]=1;aa[1]=r[414];ab[1]=r[415];adst[1]=419;
av[2]=1;aa[2]=r[416];ab[2]=r[417];adst[2]=420;
end
12'd48:begin // A
kind=1;
av[0]=1;aa[0]=r[418];ab[0]=r[23];adst[0]=421;
av[1]=1;aa[1]=r[419];ab[1]=r[27];adst[1]=422;
av[2]=1;aa[2]=r[420];ab[2]=r[31];adst[2]=423;
end
12'd49:begin // EXP
kind=3;special_op=3'd2;special_a={1'b1,r[10][30:0]};special_dst=424;
end
12'd50:begin // A
kind=1;
av[0]=1;aa[0]=32'h3f800000;ab[0]=r[424];adst[0]=425;
end
12'd51:begin // RECIP
kind=3;special_op=3'd0;special_a=r[425];special_dst=426;
end
12'd52:begin // M
kind=1;
mv[0]=1;ma[0]=r[424];mb[0]=r[426];mdst[0]=427;
end
12'd53:begin // COPY
kind=2;copy_dst=900;copy_value=r[421];
end
12'd54:begin // COPY
kind=2;copy_dst=901;copy_value=r[422];
end
12'd55:begin // COPY
kind=2;copy_dst=902;copy_value=r[423];
end
12'd56:begin // COPY
kind=2;copy_dst=903;copy_value=r[382];
end
12'd57:begin // COPY
kind=2;copy_dst=904;copy_value=r[383];
end
12'd58:begin // COPY
kind=2;copy_dst=905;copy_value=r[384];
end
12'd59:begin // COPY
kind=2;copy_dst=906;copy_value=r[386];
end
12'd60:begin // COPY
kind=2;copy_dst=907;copy_value=r[387];
end
12'd61:begin // COPY
kind=2;copy_dst=908;copy_value=r[390];
end
12'd62:begin // COPY
kind=2;copy_dst=909;copy_value=(r[10][31]?r[427]:r[426]);
end
12'd63:begin // COPY
kind=2;copy_dst=910;copy_value=r[11];
end
12'd64:begin // COPY
kind=2;copy_dst=911;copy_value=r[12];
end
12'd65:begin // COPY
kind=2;copy_dst=912;copy_value=r[13];
end
12'd66:begin // COPY
kind=2;copy_dst=920;copy_value=r[20];
end
12'd67:begin // COPY
kind=2;copy_dst=921;copy_value=r[24];
end
12'd68:begin // COPY
kind=2;copy_dst=922;copy_value=r[28];
end
12'd69:begin // COPY
kind=2;copy_dst=923;copy_value=r[21];
end
12'd70:begin // COPY
kind=2;copy_dst=924;copy_value=r[25];
end
12'd71:begin // COPY
kind=2;copy_dst=925;copy_value=r[29];
end
12'd72:begin // COPY
kind=2;copy_dst=926;copy_value=r[22];
end
12'd73:begin // COPY
kind=2;copy_dst=927;copy_value=r[26];
end
12'd74:begin // COPY
kind=2;copy_dst=928;copy_value=r[30];
end
default:kind=4;
endcase
4'd12:case(pc)
12'd0:begin // M
kind=1;
mv[0]=1;ma[0]=r[0];mb[0]=r[0];mdst[0]=128;
mv[1]=1;ma[1]=r[1];mb[1]=r[1];mdst[1]=129;
mv[2]=1;ma[2]=r[2];mb[2]=r[2];mdst[2]=130;
mv[3]=1;ma[3]=r[3];mb[3]=r[3];mdst[3]=131;
end
12'd1:begin // A
kind=1;
av[0]=1;aa[0]=r[128];ab[0]=r[129];adst[0]=132;
av[1]=1;aa[1]=r[130];ab[1]=r[131];adst[1]=133;
end
12'd2:begin // A
kind=1;
av[0]=1;aa[0]=r[132];ab[0]=r[133];adst[0]=134;
end
12'd3:begin // A
kind=1;
av[0]=1;aa[0]=32'h3f800000;ab[0]=(r[134]^32'h80000000);adst[0]=135;
end
12'd4:begin // SQRT
kind=3;special_op=3'd1;special_a=r[135];special_dst=136;
end
12'd5:begin // M
kind=1;
mv[0]=1;ma[0]=(r[10]==1?r[136]:r[1]);mb[0]=(r[10]==1?r[136]:r[1]);mdst[0]=137;
mv[1]=1;ma[1]=(r[10]==2?r[136]:r[2]);mb[1]=(r[10]==2?r[136]:r[2]);mdst[1]=138;
mv[2]=1;ma[2]=(r[10]==3?r[136]:r[3]);mb[2]=(r[10]==3?r[136]:r[3]);mdst[2]=139;
mv[3]=1;ma[3]=(r[10]==1?r[136]:r[1]);mb[3]=(r[10]==2?r[136]:r[2]);mdst[3]=140;
mv[4]=1;ma[4]=(r[10]==1?r[136]:r[1]);mb[4]=(r[10]==3?r[136]:r[3]);mdst[4]=141;
mv[5]=1;ma[5]=(r[10]==2?r[136]:r[2]);mb[5]=(r[10]==3?r[136]:r[3]);mdst[5]=142;
mv[6]=1;ma[6]=(r[10]==0?r[136]:r[0]);mb[6]=(r[10]==1?r[136]:r[1]);mdst[6]=143;
mv[7]=1;ma[7]=(r[10]==0?r[136]:r[0]);mb[7]=(r[10]==2?r[136]:r[2]);mdst[7]=144;
mv[8]=1;ma[8]=(r[10]==0?r[136]:r[0]);mb[8]=(r[10]==3?r[136]:r[3]);mdst[8]=145;
end
12'd6:begin // A
kind=1;
av[0]=1;aa[0]=r[138];ab[0]=r[139];adst[0]=146;
av[1]=1;aa[1]=r[137];ab[1]=r[139];adst[1]=147;
av[2]=1;aa[2]=r[137];ab[2]=r[138];adst[2]=148;
av[3]=1;aa[3]=r[140];ab[3]=(r[145]^32'h80000000);adst[3]=149;
av[4]=1;aa[4]=r[141];ab[4]=r[144];adst[4]=150;
av[5]=1;aa[5]=r[140];ab[5]=r[145];adst[5]=151;
av[6]=1;aa[6]=r[142];ab[6]=(r[143]^32'h80000000);adst[6]=152;
av[7]=1;aa[7]=r[141];ab[7]=(r[144]^32'h80000000);adst[7]=153;
av[8]=1;aa[8]=r[142];ab[8]=r[143];adst[8]=154;
end
12'd7:begin // M
kind=1;
mv[0]=1;ma[0]=r[146];mb[0]=32'h40000000;mdst[0]=155;
mv[1]=1;ma[1]=r[147];mb[1]=32'h40000000;mdst[1]=156;
mv[2]=1;ma[2]=r[148];mb[2]=32'h40000000;mdst[2]=157;
mv[3]=1;ma[3]=r[149];mb[3]=32'h40000000;mdst[3]=158;
mv[4]=1;ma[4]=r[150];mb[4]=32'h40000000;mdst[4]=159;
mv[5]=1;ma[5]=r[151];mb[5]=32'h40000000;mdst[5]=160;
mv[6]=1;ma[6]=r[152];mb[6]=32'h40000000;mdst[6]=161;
mv[7]=1;ma[7]=r[153];mb[7]=32'h40000000;mdst[7]=162;
mv[8]=1;ma[8]=r[154];mb[8]=32'h40000000;mdst[8]=163;
end
12'd8:begin // A
kind=1;
av[0]=1;aa[0]=32'h3f800000;ab[0]=(r[155]^32'h80000000);adst[0]=164;
av[1]=1;aa[1]=32'h3f800000;ab[1]=(r[156]^32'h80000000);adst[1]=165;
av[2]=1;aa[2]=32'h3f800000;ab[2]=(r[157]^32'h80000000);adst[2]=166;
end
12'd9:begin // COPY
kind=2;copy_dst=900;copy_value=r[164];
end
12'd10:begin // COPY
kind=2;copy_dst=901;copy_value=r[158];
end
12'd11:begin // COPY
kind=2;copy_dst=902;copy_value=r[159];
end
12'd12:begin // COPY
kind=2;copy_dst=903;copy_value=r[4];
end
12'd13:begin // COPY
kind=2;copy_dst=904;copy_value=r[160];
end
12'd14:begin // COPY
kind=2;copy_dst=905;copy_value=r[165];
end
12'd15:begin // COPY
kind=2;copy_dst=906;copy_value=r[161];
end
12'd16:begin // COPY
kind=2;copy_dst=907;copy_value=r[5];
end
12'd17:begin // COPY
kind=2;copy_dst=908;copy_value=r[162];
end
12'd18:begin // COPY
kind=2;copy_dst=909;copy_value=r[163];
end
12'd19:begin // COPY
kind=2;copy_dst=910;copy_value=r[166];
end
12'd20:begin // COPY
kind=2;copy_dst=911;copy_value=r[6];
end
12'd21:begin // COPY
kind=2;copy_dst=912;copy_value=r[7];
end
12'd22:begin // COPY
kind=2;copy_dst=913;copy_value=r[8];
end
12'd23:begin // COPY
kind=2;copy_dst=914;copy_value=r[9];
end
12'd24:begin // COPY
kind=2;copy_dst=915;copy_value=32'h3f800000;
end
default:kind=4;
endcase
default:kind=4;
endcase
 end
 always @(posedge clk)begin
  if(!rst_n)begin busy<=0;done<=0;numeric_error<=0;state<=0;pc<=0;end
  else begin
   done<=0;
   if(load_valid&&!busy&&load_addr<128)begin r[load_addr]<=load_data;if(load_data[30:23]==255)numeric_error<=1;end
   case(state)
    0:if(start)begin pc<=0;busy<=1;numeric_error<=0;state<=1;end
    1:case(kind)
     1:begin maskm<=mv;maska<=av;for(i=0;i<12;i=i+1)begin md[i]<=mdst[i];ad[i]<=adst[i];end state<=2;end
     2:begin r[phys(copy_dst)]<=copy_value;pc<=pc+1'b1;end
     3:state<=3;
     4:begin busy<=0;done<=1;state<=0;end
     default:begin numeric_error<=1;busy<=0;done<=1;state<=0;end
    endcase
    2:if((|mo)||(|ao))begin
     for(i=0;i<12;i=i+1)begin
      if(maskm[i])begin r[md[i]]<=my[i];if(my[i][30:23]==255)numeric_error<=1;end
      if(maska[i])begin r[ad[i]]<=ay[i];if(ay[i][30:23]==255)numeric_error<=1;end
     end
     pc<=pc+1'b1;state<=1;
    end
    3:if(sdone)begin r[special_dst]<=sy;if(sy[30:23]==255)numeric_error<=1;pc<=pc+1'b1;state<=1;end
    default:state<=0;
   endcase
  end
 end
endmodule

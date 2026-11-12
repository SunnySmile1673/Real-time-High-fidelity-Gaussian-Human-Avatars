// Fixed V7 T3_Q500 production module; see external release documentation.
module m09_subtile_gate(input clk,rst_n,clear,
 input in_valid,output in_ready,input[95:0]screen_params,input[165:0]in_tag,
 input[15:0]origin_x,origin_y,width,height,
 output reg out_valid,input out_ready,output reg[3:0]keep_mask,
 output reg[165:0]out_tag,output busy);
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
 function automatic signed[31:0] half_q4;
  input[15:0]h;integer e,n;reg[31:0]m,v;reg lost;
  begin
   e=h[14:10];m=e==0?{22'b0,h[9:0]}:{21'b0,1'b1,h[9:0]};n=e==0?20:21-e;lost=0;
   if(n<=0)v=m<<(-n);
   else if(n>=32)begin v=0;lost=m!=0;end
   else begin v=m>>n;lost=(m&((32'd1<<n)-1))!=0;end
   half_q4=h[15]?-$signed(v+(lost?32'd1:32'd0)):$signed(v);
  end
 endfunction
 function automatic[31:0] center_pad;
  input[15:0]h;integer e;
  begin e=h[14:10];center_pad=(e>=21?(32'd1<<(e-21)):32'd1)+2;end
 endfunction
 function automatic signed[31:0] abc_q20;
  input[15:0]h;reg[(6+6)-1:0]p;reg[31:0]m;integer e;
  begin
   p=m05_abc_pack(h);e=p[6+:5];m=e==0?p[6-1:0]:((32'd1<<6)|p[6-1:0]);
   if(e==31)m=0;
   else if(e!=0)m=m<<(e-1);
   abc_q20=p[(6+6)-1]?-$signed(m):$signed(m);
  end
 endfunction
 function automatic[31:0] magnitude;
  input signed[31:0]x;begin magnitude=x<0?-x:x;end
 endfunction
 wire signed[31:0]ia=abc_q20(screen_params[47:32]),ib=abc_q20(screen_params[63:48]),ic=abc_q20(screen_params[79:64]);
 wire signed[31:0]ix=$signed({12'b0,origin_x,4'b0})+32'sd64-half_q4(screen_params[15:0]);
 wire signed[31:0]iy=$signed({12'b0,origin_y,4'b0})+32'sd64-half_q4(screen_params[31:16]);
 wire[31:0]px=center_pad(screen_params[15:0]),py=center_pad(screen_params[31:16]);
 wire[31:0]ihx=56+px+((magnitude(ix)+192+px)>>10)+2;
 wire[31:0]ihy=56+py+((magnitude(iy)+192+py)>>10)+2;
 wire[31:0]imx=magnitude(ix)+128+ihx,imy=magnitude(iy)+128+ihy;
 wire legal=(6==6&&10==10&&12==12&&12==12)&&
  width!=0&&height!=0&&width<=4096&&height<=4096&&origin_x<width&&origin_y<height&&
  screen_params[14:0]<=15'h6c00&&screen_params[30:16]<=15'h6c00&&
  screen_params[46:42]!=31&&screen_params[62:58]!=31&&screen_params[78:74]!=31&&
  screen_params[46:32]<=15'h4c00&&screen_params[62:48]<=15'h4c00&&screen_params[78:64]<=15'h4c00&&
  (!screen_params[47]||screen_params[46:32]==0)&&(!screen_params[79]||screen_params[78:64]==0)&&
  !screen_params[95]&&screen_params[95:80]<=16'h3c00&&
  ia>=0&&ic>=0&&ia<=32'sh01000000&&ic<=32'sh01000000&&magnitude(ib)<=32'h01000000&&
  imx<=131072&&imy<=131072;
 reg[3:0]phase;reg[1:0]block_id;reg accepted_legal;
 reg signed[31:0]a,b,c,cx,cy,hx,hy,mx,my,ta,tb,tc,gx0,gy0,sx,sb,sc;
 reg signed[63:0]ac,bb,supper,qbase,tangent_lower;
 reg signed[31:0]interval_a,interval_b,interval_c;
 reg[3:0]work_mask;
 // Debug-only observation; no output or control depends on this register.

 wire signed[31:0]dx=cx+(block_id[0]?32'sd128:32'sd0);
 wire signed[31:0]dy=cy+(block_id[1]?32'sd128:32'sd0);
 wire signed[31:0]gx=gx0+(block_id[0]?(a>>>4):32'sd0)+(block_id[1]?(b>>>5):32'sd0);
 wire signed[31:0]gy=gy0+(block_id[0]?(b>>>5):32'sd0)+(block_id[1]?(c>>>4):32'sd0);
 wire signed[63:0]qcenter=qbase+
  (block_id[0]?($signed({{32{gx0[31]}},gx0})<<<7)+($signed({{32{a[31]}},a})<<<2):64'sd0)+
  (block_id[1]?($signed({{32{gy0[31]}},gy0})<<<7)+($signed({{32{c[31]}},c})<<<2):64'sd0)+
  ((block_id==3)?($signed({{32{b[31]}},b})<<<2):64'sd0);
 wire[1:0]next_block=block_id+1'b1;
 wire signed[31:0]next_dx=cx+(next_block[0]?32'sd128:32'sd0);
 wire[31:0]next_far_x=magnitude(next_dx)+hx;
 wire[31:0]near_x=magnitude(dx)>hx?magnitude(dx)-hx:0;
 wire[31:0]near_y=magnitude(dy)>hy?magnitude(dy)-hy:0;
 wire[31:0]far_x=magnitude(dx)+hx,far_y=magnitude(dy)+hy;
 reg signed[31:0]ma[0:3];reg signed[25:0]mb[0:3];wire signed[63:0]product[0:3];genvar g;integer k;
 generate for(g=0;g<4;g=g+1)begin:shared_multipliers
  assign product[g]=$signed(ma[g])*$signed(mb[g]);
 end endgenerate
 always @*begin
  for(k=0;k<4;k=k+1)begin ma[k]=0;mb[k]=0;end
  case(phase)
   1:begin ma[0]=a;mb[0]=c;ma[1]=b;mb[1]=b;ma[2]=a;mb[2]=mx;ma[3]=c;mb[3]=my;end
   2:begin ma[0]=magnitude(b);mb[0]=mx;ma[1]=a;mb[1]=cx;ma[2]=b;mb[2]=cx;ma[3]=c;mb[3]=cy;end
   3:begin ma[0]=sx;mb[0]=mx;ma[1]=sb;mb[1]=my;ma[2]=sc;mb[2]=my;ma[3]=b;mb[3]=cy;end
   4:begin ma[0]=ta;mb[0]=cx;ma[1]=tb;mb[1]=cy;ma[2]=tc;mb[2]=cy;ma[3]=magnitude(b);mb[3]=far_x;end
   5:begin ma[0]=magnitude(gx);mb[0]=hx;ma[1]=magnitude(gy);mb[1]=hy;ma[2]=a;mb[2]=near_x;ma[3]=c;mb[3]=near_y;end
   6:begin ma[0]=interval_a;mb[0]=near_x;ma[1]=interval_c;mb[1]=near_y;ma[2]=interval_b;mb[2]=far_y;ma[3]=magnitude(b);mb[3]=next_far_x;end
   default:begin end
  endcase
 end
 wire signed[63:0]fixed_error=$signed({32'b0,magnitude(cx)})+($signed({32'b0,magnitude(cy)})<<<1)+64'sd768+5*($signed({32'b0,hx})+$signed({32'b0,hy}));
 wire signed[63:0]lower=qcenter-product[0]-product[1]-fixed_error-((supper+64'sd511)>>>9)-64'sd512;
 wire signed[63:0]interval_lower=product[0]+product[1]-product[2]-((supper+64'sd511)>>>9)-64'sd512;
 wire keep_block=(tangent_lower<327680)&&(interval_lower<327680);
 assign in_ready=phase==0&&(!out_valid||(1&&out_ready))&&!clear;
 assign busy=phase!=0;
 always @(posedge clk)begin
  if(!rst_n||clear)begin phase<=0;out_valid<=0;keep_mask<=15;work_mask<=15;block_id<=0;
   end
  else begin
   if(out_valid&&out_ready)out_valid<=0;
   if(in_valid&&in_ready)begin
    a<=ia;b<=ib;c<=ic;cx<=ix;cy<=iy;hx<=ihx;hy<=ihy;mx<=imx;my<=imy;
    out_tag<=in_tag;accepted_legal<=legal;work_mask<=15;block_id<=0;phase<=1;
   end
   case(phase)
    1:begin
     if(accepted_legal)begin ac<=product[0];bb<=product[1];sx<=(product[2]+4095)>>>12;sc<=(product[3]+4095)>>>12;phase<=2;end
     else begin keep_mask<=15;out_valid<=1;phase<=0;end
    end
    2:begin
     if((ac<<<2)>=bb)begin sb<=(product[0]+4095)>>>12;ta<=product[1]>>>12;tb<=product[2]>>>12;tc<=product[3]>>>12;phase<=3;end
     else begin keep_mask<=15;out_valid<=1;phase<=0;end
    end
    3:begin supper<=product[0]+product[1]+product[2];gx0<=2*ta+(product[3]>>>12);gy0<=tb+2*tc;phase<=4;end
    4:begin qbase<=product[0]+product[1]+product[2];interval_b<=(product[3]+4095)>>>12;phase<=5;end
    5:begin tangent_lower<=lower;interval_a<=product[2]>>>12;interval_c<=product[3]>>>12;phase<=6;end
    6:begin
     work_mask[block_id]<=keep_block;
     if(block_id==3)begin keep_mask<={keep_block,work_mask[2:0]};out_valid<=1;phase<=0;end
     else begin block_id<=block_id+1;interval_b<=(product[3]+4095)>>>12;phase<=5;end
    end
    default:begin end
   endcase
  end
 end
endmodule

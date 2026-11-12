// Fixed V7 T3_Q500 production module; see external release documentation.
module m05_pre #(parameter ENABLE_COEFF_CACHE=1)(input wire clk,rst_n,start,cancel,input wire [2047:0] descriptor,

 output reg busy,done,error,output reg [7:0] status,output reg [31:0] error_index,

 output reg rq_valid,input wire rq_ready,output reg [63:0] rq_addr,

 output reg [31:0] rq_bytes,output reg [15:0] rq_object,

 input wire rd_valid,rd_done,rd_error,input wire [7:0] rd_status,

 input wire [127:0] rd_data,input wire [31:0] rd_offset,

 output reg wr_valid,input wire wr_ready,output reg [63:0] wr_addr,

 output reg [31:0] wr_bits,input wire [31:0] wr_offset,

 output wire [127:0] wr_data,input wire wr_done,wr_error,input wire [7:0] wr_status,

 output wire stream_valid,input wire stream_ready,output wire [127:0] stream_data,

 output wire [7:0] stream_nbits,output wire stream_first,stream_last,

 output wire [31:0] stream_offset,

 output wire mul_ce,add_ce,

 output reg [2303:0] mul_a,mul_b,input wire [2303:0] mul_y,

 output reg [1919:0] add_a,add_b,input wire [1919:0] add_y,

 output reg debug_valid,output reg [3:0] debug_stage,output reg [31:0] debug_index,

 output reg [479:0] debug_values);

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

 reg [7:0] state,after_read,after_nn;

 reg [2047:0] d;

 reg [31:0] n,v,block_base,block_count,item,comp,group,neighbor;

 reg gaussian;reg [2:0] wait_count;

 reg [63:0] coeff_base,asset_base,cp_base;

 reg [31:0] vt_nbr,gs_nbr,ga_nbr,vt_basis,ga_basis,vt_base,ga_base;

 reg [4095:0] buffer;

 // COEFF is immutable for this PRE command. Cache all 300 packed 330-bit
 // records; invalidate on every start/reset/cancel, never across commands.
reg [299:0] coeff_record_valid;
 reg [329:0] anchors[0:2];reg [35:0] disp[0:2];

 reg [95:0] neighbors;
 wire [15:0] coeff_anchor_id=neighbors[neighbor*16+:16];

 reg [31:0] product[0:44],sum[0:14];

 reg [31:0] bp[0:59],bt[0:55],basis_result[0:3];

 reg [5119:0] records;reg [1151:0] cp_records;

 reg [31:0] block_disp[0:95];reg [31:0] denom,invden;

 reg [3:0] recip_start;wire [3:0] recip_done,recip_busy;wire [127:0] recip_y;

 reg [31:0] out_bit,emitted_bits;integer j,k,sj,sk,c,widthq,fracq,bitq;reg [12:0] quant;

 reg [31:0] value;reg [31:0] total_out_bits;reg invalid;

 wire [31:0] object_id=block_base+item;

 genvar g;

 generate for(g=0;g<4;g=g+1)begin:recips

  m05_iter r(.clk(clk),.rst_n(rst_n&&!cancel),.start(recip_start[g]),.reciprocal(1'b1),.a(denom),

   .busy(recip_busy[g]),.done(recip_done[g]),.y(recip_y[g*32+:32]));

 end endgenerate

 wire [479:0] basis_coeff_q;
 // Every item produces all 15 coefficients with group=0. Load the row
 // during Basis validation; the arithmetic consumes it starting at state 50.
 skegs_sram #(.WIDTH(480),.DEPTH(32),.AW(5),.PW(64),.PD(128),.PA(7)) basis_coefficients(
  .clk(clk),.re(rst_n&&busy&&!cancel&&state==41),.ra(item[4:0]),.q(basis_coeff_q),
  .we(rst_n&&busy&&!cancel&&state==35&&wait_count==0),.wa(item[4:0]),.d(add_y[479:0]));
 assign mul_ce=state==30||state==31||state==50||state==51||state==70||state==71||state==78||state==79;

 assign add_ce=state>=32&&state<=35||state>=52&&state<=61||state>=70&&state<=75;

 assign wr_data=cp_records>>wr_offset;

 assign stream_valid=state==90&&!cancel;

 assign stream_data=(records>>out_bit)&(128'hffffffffffffffffffffffffffffffff>>(128-stream_nbits));

 assign stream_nbits=(block_count*160-out_bit)>=128 ? 8'd128:(block_count*160-out_bit);

 assign stream_first=emitted_bits==0;assign stream_last=emitted_bits+stream_nbits==n*160;

 assign stream_offset=emitted_bits;

 always @*begin

  j=0;k=0;mul_a=0;mul_b=0;add_a=0;add_b=0;

  if(state==30||state==31)begin

   for(j=0;j<15;j=j+1)if(group+j<15)for(k=0;k<3;k=k+1)begin

    mul_a[(j*3+k)*32+:32]=m05_coeff_decode(anchors[k][(gaussian ? 0:165)+(group+j)*11+:11]);

    mul_b[(j*3+k)*32+:32]=m05_half(neighbors[48+k*16+:16]);

   end

  end

  if(state==32||state==33)for(j=0;j<15;j=j+1)begin

   add_a[j*32+:32]=product[j*3];add_b[j*32+:32]=product[j*3+1];

  end

  if(state==34||state==35)for(j=0;j<15;j=j+1)begin

   add_a[j*32+:32]=sum[j];add_b[j*32+:32]=product[j*3+2];

  end

  // 15 adjacent products -> 8 -> 4 -> 2 -> 1, no padded extra +0.

  if(state==50||state==51)for(j=0;j<4;j=j+1)for(k=0;k<15;k=k+1)begin

   mul_a[(j*15+k)*32+:32]=basis_coeff_q[k*32+:32];

   mul_b[(j*15+k)*32+:32]=m05_half(buffer[(k*(gaussian ? 11:3)+comp+j)*16+:16]);

  end

  if(state==52||state==53)for(j=0;j<4;j=j+1)for(k=0;k<7;k=k+1)begin

   add_a[(j*14+k)*32+:32]=bp[j*15+k*2];add_b[(j*14+k)*32+:32]=bp[j*15+k*2+1];

  end

  if(state==54||state==55)for(j=0;j<4;j=j+1)for(k=0;k<4;k=k+1)begin

   add_a[(j*14+7+k)*32+:32]=bt[j*14+k*2];add_b[(j*14+7+k)*32+:32]=(k==3 ? bp[j*15+14]:bt[j*14+k*2+1]);

  end

  if(state==56||state==57)for(j=0;j<4;j=j+1)for(k=0;k<2;k=k+1)begin

   add_a[(j*14+11+k)*32+:32]=bt[j*14+7+k*2];add_b[(j*14+11+k)*32+:32]=bt[j*14+8+k*2];

  end

  if(state==58||state==59)for(j=0;j<4;j=j+1)begin

   add_a[(j*14+13)*32+:32]=bt[j*14+11];add_b[(j*14+13)*32+:32]=bt[j*14+12];

  end

  if(state==60||state==61)for(j=0;j<4;j=j+1)begin

   add_a[(56+j)*32+:32]=bt[j*14+13];

   add_b[(56+j)*32+:32]=m05_half(buffer[ (gaussian ? 2640:720)+(comp+j)*16+:16]);

  end

  if(state==70||state==71)begin

   for(j=0;j<3;j=j+1)for(k=0;k<3;k=k+1)begin

    mul_a[(j*3+k)*32+:32]=m05_mini_decode(disp[k][j*12+:12],12,5,30);

    mul_b[(j*3+k)*32+:32]=m05_half(neighbors[48+k*16+:16]);

   end

   add_a[54*32+:32]=m05_half(neighbors[48+:16]);add_b[54*32+:32]=m05_half(neighbors[64+:16]);

  end

  if(state==72||state==73)begin

   for(j=0;j<3;j=j+1)begin add_a[j*32+:32]=product[j*3];add_b[j*32+:32]=product[j*3+1];end

   add_a[55*32+:32]=denom;add_b[55*32+:32]=m05_half(neighbors[80+:16]);

  end

  if(state==74||state==75)for(j=0;j<3;j=j+1)begin add_a[j*32+:32]=sum[j];add_b[j*32+:32]=product[j*3+2];end

  if(state==78||state==79)for(j=0;j<3;j=j+1)begin mul_a[(66+j)*32+:32]=sum[j];mul_b[(66+j)*32+:32]=invden;end

 end

 task fail;

 input [7:0] code;

 begin error<=1;status<=code;error_index<=object_id;state<=99;end

 endtask

 task read_range;

 input [15:0] obj;input [63:0] addr;input [31:0] bytes;input [7:0] ret;

 begin rq_object<=obj;rq_addr<=addr;rq_bytes<=bytes;rq_valid<=1;after_read<=ret;buffer<=0;state<=20;end

 endtask

 wire [329:0] cached_coeff;
 wire [329:0] fill_coeff=buffer>>((coeff_anchor_id*32'd330)&32'd7);
 generate if(ENABLE_COEFF_CACHE!=0)begin:coeff_sram
  skegs_sram #(.WIDTH(330),.DEPTH(300),.AW(9)) records(
   .clk(clk),.re(rst_n&&busy&&!cancel&&state==6&&coeff_record_valid[coeff_anchor_id]),
   .ra(coeff_anchor_id[8:0]),.q(cached_coeff),
   .we(rst_n&&busy&&!cancel&&state==7),.wa(coeff_anchor_id[8:0]),.d(fill_coeff));
 end else begin:coeff_bypass
  assign cached_coeff=330'd0;
 end endgenerate

 always @(posedge clk)begin

  if(!rst_n)begin coeff_record_valid<=0;busy<=0;done<=0;error<=0;error_index<=32'hffffffff;status<=0;state<=0;rq_valid<=0;wr_valid<=0;recip_start<=0;debug_valid<=0;end

  else begin

   done<=0;debug_valid<=0;recip_start<=0;

   if(rd_valid)buffer[rd_offset+:128]<=rd_data;

   if(start&&!busy)begin

    coeff_record_valid<=0;d<=descriptor;n<=descriptor[95:64];v<=descriptor[127:96];

    coeff_base<=descriptor[191:128];asset_base<=descriptor[255:192];cp_base<=descriptor[319:256];

    vt_nbr<=descriptor[351:320];gs_nbr<=descriptor[383:352];ga_nbr<=descriptor[415:384];

    vt_basis<=descriptor[447:416];ga_basis<=descriptor[479:448];vt_base<=descriptor[511:480];ga_base<=descriptor[543:512];

    busy<=1;error<=0;status<=0;error_index<=0;gaussian<=0;block_base<=0;item<=0;records<=0;cp_records<=0;emitted_bits<=0;state<=1;

   end else if(cancel&&busy)begin coeff_record_valid<=0;rq_valid<=0;wr_valid<=0;state<=0;busy<=0;done<=1;error<=1;status<=6;end

   else if(busy)case(state)

    1:begin

     if(v==0)begin gaussian<=1;block_base<=0;state<=2;end else begin block_count<=(v-block_base>=32 ? 32:v-block_base);state<=3;end

    end

    2:if(n==0||block_base>=n)state<=99;else begin block_count<=n-block_base>=32 ? 32:n-block_base;item<=0;state<=65;end

    3:begin item<=0;state<=4;end

    4:read_range(16'h0501,asset_base+(gaussian ? ga_nbr:vt_nbr)+(block_base+item)*12,12,5);

    5:begin

     neighbors<=buffer[95:0];neighbor<=0;

     invalid=0;for(sj=0;sj<3;sj=sj+1)if(buffer[sj*16+:16]>=300||buffer[48+sj*16+10+:5]==31)invalid=1;

     if(invalid)fail(2);else state<=6;

    end

    6:begin
     if(ENABLE_COEFF_CACHE!=0&&coeff_record_valid[coeff_anchor_id])begin
      state<=8;
     end else if(ENABLE_COEFF_CACHE!=0)
      read_range(3,coeff_base+((coeff_anchor_id*32'd330)>>3),
       (32'd330+((coeff_anchor_id*32'd330)&32'd7)+32'd7)>>3,7);
     else read_range(3,coeff_base+((coeff_anchor_id*32'd330+(gaussian ? 32'd0:32'd165))>>3),
       (32'd165+((coeff_anchor_id*32'd330+(gaussian ? 32'd0:32'd165))&32'd7)+32'd7)>>3,7);
    end
    8:begin
     anchors[neighbor]<=cached_coeff;
     if(neighbor==2)begin group<=0;state<=30;end
     else begin neighbor<=neighbor+1;state<=6;end
    end
    7:begin
     if(ENABLE_COEFF_CACHE!=0)begin
      anchors[neighbor]<=buffer>>((coeff_anchor_id*32'd330)&32'd7);
      coeff_record_valid[coeff_anchor_id]<=1'b1;
     end else anchors[neighbor][(gaussian ? 32'd0:32'd165)+:165]<=buffer>>((coeff_anchor_id*32'd330+(gaussian ? 32'd0:32'd165))&32'd7);
     if(neighbor==2)begin group<=0;state<=30;end else begin neighbor<=neighbor+1;state<=6;end
    end

    20:if(rq_valid&&rq_ready)begin rq_valid<=0;state<=21;end

    21:if(rd_done)begin if(rd_error)fail(rd_status);else state<=after_read;end

    30:begin wait_count<=2;state<=31;end

    31:if(wait_count!=0)wait_count<=wait_count-1;else begin for(sj=0;sj<45;sj=sj+1)product[sj]<=mul_y[sj*32+:32];state<=32;end

    32:begin wait_count<=2;state<=33;end

    33:if(wait_count!=0)wait_count<=wait_count-1;else begin for(sj=0;sj<15;sj=sj+1)sum[sj]<=add_y[sj*32+:32];state<=34;end

    34:begin wait_count<=2;state<=35;end

    35:if(wait_count!=0)wait_count<=wait_count-1;else begin

     invalid=0;for(sj=0;sj<15;sj=sj+1)if(group+sj<15)begin

      if(add_y[sj*32+23+:8]==255)invalid=1;

     end

     if(invalid)fail(3);else begin

      debug_valid<=1;debug_stage<=gaussian ? 4:1;debug_index<=object_id;

      for(sj=0;sj<15;sj=sj+1)debug_values[sj*32+:32]<=add_y[sj*32+:32];

      if(item+1<block_count)begin item<=item+1;state<=4;end else begin item<=0;comp<=0;state<=40;end

     end

    end

    // Basis and base fetched together in object-major records (3 or 11 components).

    40:read_range(16'h0501,asset_base+(gaussian ? ga_basis:vt_basis)+object_id*(gaussian ? 352:96),gaussian ? 352:96,41);

    41:begin

     invalid=0;for(sj=0;sj<176;sj=sj+1)if(sj<(gaussian ? 176:48)&&buffer[sj*16+10+:5]==31)invalid=1;

     if(invalid)fail(3);else state<=50;

    end

    50:begin wait_count<=2;state<=51;end

    51:if(wait_count!=0)wait_count<=wait_count-1;else begin for(sj=0;sj<60;sj=sj+1)bp[sj]<=mul_y[sj*32+:32];state<=52;end

    52:begin wait_count<=2;state<=53;end

    53:if(wait_count!=0)wait_count<=wait_count-1;else begin for(sj=0;sj<4;sj=sj+1)for(sk=0;sk<7;sk=sk+1)bt[sj*14+sk]<=add_y[(sj*14+sk)*32+:32];state<=54;end

    54:begin wait_count<=2;state<=55;end

    55:if(wait_count!=0)wait_count<=wait_count-1;else begin for(sj=0;sj<4;sj=sj+1)for(sk=7;sk<11;sk=sk+1)bt[sj*14+sk]<=add_y[(sj*14+sk)*32+:32];state<=56;end

    56:begin wait_count<=2;state<=57;end

    57:if(wait_count!=0)wait_count<=wait_count-1;else begin for(sj=0;sj<4;sj=sj+1)for(sk=11;sk<13;sk=sk+1)bt[sj*14+sk]<=add_y[(sj*14+sk)*32+:32];state<=58;end

    58:begin wait_count<=2;state<=59;end

    59:if(wait_count!=0)wait_count<=wait_count-1;else begin for(sj=0;sj<4;sj=sj+1)bt[sj*14+13]<=add_y[(sj*14+13)*32+:32];state<=60;end

    60:begin wait_count<=2;state<=61;end

    61:if(wait_count!=0)wait_count<=wait_count-1;else begin

     invalid=0;

     for(sj=0;sj<4;sj=sj+1)if(comp+sj<(gaussian ? 11:3))begin

      c=comp+sj;value=add_y[(56+sj)*32+:32];

      if(!gaussian)begin widthq=12;fracq=11;bitq=item*36+c*12;end

      else if(c<3)begin widthq=12;fracq=6;bitq=item*160+36+c*12;end

      else if(c<7)begin widthq=11;fracq=7;bitq=item*160+72+(c-3)*11;end

      else if(c==7)begin widthq=11;fracq=4;bitq=item*160+116;end

      else begin widthq=11;fracq=8;bitq=item*160+127+(c-8)*11;end

      quant=!gaussian ? m05_mini_encode(value,12,5,30):(c==7 ? m05_mini_encode(value,11,5,24):m05_quant(value,widthq,fracq));if(quant[12])invalid=1;

      if(!gaussian)cp_records[bitq+:12]<=quant[11:0];

      else if(widthq==12)records[bitq+:12]<=quant[11:0];else records[bitq+:11]<=quant[10:0];

      debug_values[c*32+:32]<=value;

     end

     if(invalid)fail(1);else if(comp+4<(gaussian ? 11:3))begin comp<=comp+4;state<=50;end

     else begin

      debug_valid<=1;debug_stage<=gaussian ? 5:2;debug_index<=object_id;

      if(item+1<block_count)begin item<=item+1;comp<=0;state<=40;end

      else if(gaussian)begin out_bit<=0;state<=90;end

      else begin wr_addr<=cp_base+(block_base*36>>3);wr_bits<=block_count*36;wr_valid<=1;state<=62;end

     end

    end

    62:if(wr_valid&&wr_ready)begin wr_valid<=0;state<=63;end

    63:if(wr_done)begin if(wr_error)fail(wr_status);else if(block_base+block_count<v)begin block_base<=block_base+block_count;state<=1;end

     else begin gaussian<=1;block_base<=0;state<=2;end end

    65:read_range(16'h0501,asset_base+gs_nbr+object_id*12,12,66);

    66:begin

     neighbors<=buffer[95:0];neighbor<=0;invalid=0;

     for(sj=0;sj<3;sj=sj+1)if(buffer[sj*16+:16]>=v||buffer[48+sj*16+10+:5]==31||buffer[48+sj*16+15]||buffer[48+sj*16+:15]==0)invalid=1;

     if(invalid)fail(2);else state<=67;

    end

    67:read_range(6,cp_base+((neighbors[neighbor*16+:16]*36)>>3),5,68);

    68:begin disp[neighbor]<=buffer>>((neighbors[neighbor*16+:16]*36)&7);

     if(neighbor==2)state<=70;else begin neighbor<=neighbor+1;state<=67;end

    end

    70:begin wait_count<=2;state<=71;end

    71:if(wait_count!=0)wait_count<=wait_count-1;else begin

     for(sj=0;sj<9;sj=sj+1)product[sj]<=mul_y[sj*32+:32];denom<=add_y[54*32+:32];state<=72;

    end

    72:begin wait_count<=2;state<=73;end

    73:if(wait_count!=0)wait_count<=wait_count-1;else begin

     for(sj=0;sj<3;sj=sj+1)sum[sj]<=add_y[sj*32+:32];denom<=add_y[55*32+:32];state<=74;

    end

    74:begin wait_count<=2;state<=75;end

    75:if(wait_count!=0)wait_count<=wait_count-1;else begin

     for(sj=0;sj<3;sj=sj+1)sum[sj]<=add_y[sj*32+:32];recip_start[object_id%4]<=1;state<=76;

    end

    76:if(recip_done[object_id%4])begin invden<=recip_y[(object_id%4)*32+:32];state<=78;end

    78:begin wait_count<=2;state<=79;end

    79:if(wait_count!=0)wait_count<=wait_count-1;else begin

     invalid=0;debug_valid<=1;debug_stage<=3;debug_index<=object_id;

     for(sj=0;sj<3;sj=sj+1)begin

      value=mul_y[(66+sj)*32+:32];quant=m05_mini_encode(value,12,5,30);if(quant[12])invalid=1;

      records[item*160+sj*12+:12]<=quant[11:0];debug_values[sj*32+:32]<=value;

     end

     if(invalid)fail(1);else if(item+1<block_count)begin item<=item+1;state<=65;end

     else begin item<=0;state<=4;end

    end

    90:if(stream_valid&&stream_ready)begin

     out_bit<=out_bit+stream_nbits;emitted_bits<=emitted_bits+stream_nbits;

     if(out_bit+stream_nbits>=block_count*160)begin block_base<=block_base+block_count;state<=2;records<=0;end

    end

    99:begin busy<=0;done<=1;state<=0;end

    default:fail(2);

   endcase

  end

 end

endmodule

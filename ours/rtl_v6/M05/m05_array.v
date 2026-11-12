// Fixed V7 T3_Q500 production module; see external release documentation.
module m05_array #(parameter LANES=48, parameter ENABLE_TILE_ORIGIN_CACHE=1)(
 input wire clk,rst_n,flush_valid,input wire [31:0] flush_epoch,output reg flush_ack,
 input wire i0605_valid,output wire i0605_ready,input wire [409:0] i0605_payload,
 input wire i1005c_valid,output wire i1005c_ready,input wire [409:0] i1005c_payload,
 input wire i0105_valid,output wire i0105_ready,input wire [321:0] i0105_payload,
 input wire i0105e_valid,output wire i0105e_ready,input wire [231:0] i0105e_payload,
 input wire i1005e_valid,output wire i1005e_ready,input wire [231:0] i1005e_payload,
 input wire [LANES-1:0] i0905_valid,output wire [LANES-1:0] i0905_ready,
 input wire [LANES*224-1:0] i0905_payload,
 output wire [LANES-1:0] i0509_valid,input wire [LANES-1:0] i0509_ready,
 output wire [LANES*218-1:0] i0509_payload,
 output wire i0501_valid,input wire i0501_ready,output wire [255:0] i0501_payload,
 output wire i0510a_valid,input wire i0510a_ready,output wire [255:0] i0510a_payload,
 output wire i0510w_valid,input wire i0510w_ready,output wire [321:0] i0510w_payload,
 output wire i0506_valid,input wire i0506_ready,output wire [321:0] i0506_payload,
 output wire i0506e_valid,input wire i0506e_ready,output wire [231:0] i0506e_payload,
 output wire i0510e_valid,input wire i0510e_ready,output wire [231:0] i0510e_payload,
 output reg [63:0] cycles,output wire [31:0] read_bytes,write_bytes,read_transactions,write_transactions,
 output wire pre_active,output wire kernel_active);
 generate if(LANES!=48)begin:unsupported_lane_count
  M05_PROFILE_REQUIRES_EXACTLY_48_LANES invalid_configuration();
 end endgenerate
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


// M counts explicit fraction bits. Baseline defaults permit independent tests.






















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
 generate if(23!=23)begin:unsupported_q_add_format
  V2_Q_ADD_REQUIRES_SEPARATE_IMPLEMENTATION invalid_precision();
 end endgenerate
 localparam PROFILE=32'h4d350201, KERNEL_PROFILE=32'h4d350301;
 wire pcv,pcr,gcv,gcr,pqready,gqready;wire [409:0] pcp,gcp;wire [3:0] pcl,gcl;
 reg flushing;reg [31:0] epoch_floor;
 m05_fifo #(.W(410),.DEPTH(8)) pq(.clk(clk),.rst_n(rst_n),.clear(flushing),
  .in_valid(i0605_valid&&!flush_valid&&!flushing),.in_ready(pqready),.in_data(i0605_payload),
  .out_valid(pcv),.out_ready(pcr),.out_data(pcp),.level(pcl));
 m05_fifo #(.W(410),.DEPTH(8)) gq(.clk(clk),.rst_n(rst_n),.clear(flushing),
  .in_valid(i1005c_valid&&!flush_valid&&!flushing),.in_ready(gqready),.in_data(i1005c_payload),
  .out_valid(gcv),.out_ready(gcr),.out_data(gcp),.level(gcl));
 assign i0605_ready=pqready&&!flushing&&!flush_valid;assign i1005c_ready=gqready&&!flushing&&!flush_valid;
 reg [7:0] state;reg kernel_mode,pre_pending,pre_announced,empty_announced;
 reg [409:0] pcmd,kcmd;reg [2047:0] descriptor;reg [7:0] fail_status;reg [31:0] failed_index;
 reg [3:0] ctx_valid,ctx_failed;reg [409:0] ctx_cmd[0:3];
 reg [63:0] ctx_kernel[0:3];reg [31:0] ctx_count[0:3];
 reg [15:0] ctx_width[0:3],ctx_height[0:3];reg [1:0] ctx_next;
 reg [3:0] error_pending;reg [231:0] ctx_error[0:3];
 reg evv,pev;wire evr,per;reg [231:0] evp,pep;wire [3:0] evl,pel;
 m05_fifo #(.W(232),.DEPTH(8)) eq(.clk(clk),.rst_n(rst_n),.clear(flushing),
  .in_valid(evv),.in_ready(evr),.in_data(evp),.out_valid(i0510e_valid),.out_ready(i0510e_ready),.out_data(i0510e_payload),.level(evl));
 m05_fifo #(.W(232),.DEPTH(8)) peq(.clk(clk),.rst_n(rst_n),.clear(flushing),
  .in_valid(pev),.in_ready(per),.in_data(pep),.out_valid(i0506e_valid),.out_ready(i0506e_ready),.out_data(i0506e_payload),.level(pel));
 wire [LANES-1:0] qvalid,qready,qinput_ready,lvalid,lready,lce,lempty;
 wire [223:0] qp[0:LANES-1];wire [217:0] lp[0:LANES-1];
 wire [1:0] qlevel[0:LANES-1],olevel[0:LANES-1];
 wire [31:0] debug_q[0:LANES-1],debug_exp[0:LANES-1],debug_alpha[0:LANES-1];
 reg [(128-3*(10-6))-1:0] params[0:LANES*2-1];reg [143:0] param_tag[0:LANES*2-1];
 reg [15:0] origin_x[0:LANES*2-1],origin_y[0:LANES*2-1];
 reg [LANES*2-1:0] param_valid;reg [LANES-1:0] replace_slot;
 // One origin per lane, independent of the two gid parameter slots. All
 // entries are invalidated on context installation, PRE ownership or flush.
 // The full {task,local,epoch} and image dimensions prevent Tile-ID aliasing.
 reg [LANES-1:0] tile_origin_valid;
 reg [95:0] tile_origin_tag[0:LANES-1];
 reg [15:0] tile_origin_tile[0:LANES-1];
 reg [15:0] tile_origin_width[0:LANES-1],tile_origin_height[0:LANES-1];
 reg [15:0] tile_origin_x[0:LANES-1],tile_origin_y[0:LANES-1];
 reg [LANES-1:0] hit,hit_slot,unknown_busy,unknown_pending;reg [231:0] unknown_error[0:LANES-1];reg [95:0] unknown_tag[0:LANES-1];reg [7:0] lane_status[0:LANES-1];
 reg [1:0] lane_ctx[0:LANES-1];reg [15:0] lw[0:LANES-1],lh[0:LANES-1];
 wire all_empty;reg empty_comb;integer i,j,si,sj,known_temp,found,idx,cache_index,selected,slot;
 reg miss_valid;reg [7:0] miss_lane;reg [1:0] miss_ctx;reg miss_slot;
 reg context_space;reg [1:0] context_slot;integer cs;
 always @*begin
  context_space=0;context_slot=0;
  for(cs=3;cs>=0;cs=cs-1)if(!ctx_valid[cs])begin context_space=1;context_slot=cs;end
  for(cs=3;cs>=0;cs=cs-1)if(ctx_valid[cs]&&all_empty&&
   ctx_cmd[cs][175:144]==gcp[175:144]&&ctx_cmd[cs][79:48]==gcp[79:48]&&(ctx_cmd[cs][207:176]!=gcp[207:176]||!ctx_failed[cs]))begin
   context_space=1;context_slot=cs;
  end
 end
 wire [LANES*288-1:0] rma,rmb,rmy;wire [LANES*192-1:0] raa,rab,ray;
 wire [2303:0] pma,pmb;wire [1919:0] paa,pab;
 wire [LANES*288-1:0] my;wire [LANES*192-1:0] ay;
 wire transport_idle;reg rv;wire rrdy;reg [255:0] rp;reg [31:0] txn;
 wire[4:0]sl,dinl;
 wire rdv,rlast,rdone,rerror,wdone,werror;wire [127:0] rdata;wire [31:0] roff,woff;wire [7:0] rstatus,wstatus;wire wtake;
 reg [1:0] read_owner;reg [7:0] loading_lane;reg loading_slot;reg [1:0] loading_ctx;
 wire pmce,pace;wire pb,pdone,perror;wire [7:0] pstatus;wire [31:0] pindex;
 reg pstart,pcancel;
 wire prv,prr,pwv,pwr,psv,psr;wire [63:0] pra,pwa;
 wire [31:0] prbytes,pwbits;wire [15:0] probj;wire [127:0] pwd,psd;
 wire [7:0] psnb;wire psfirst,pslast;wire [31:0] psoff;
 wire debug_valid;wire [3:0] debug_stage;wire [31:0] debug_index;wire [479:0] debug_values;
 assign pre_active=state>=10&&state<=17;assign kernel_active=kernel_mode;
 wire stop_kernel_accept=gcv&&gcr&&gcp[7:0]==12;
 assign all_empty=empty_comb;
 assign pcr=state==0&&!pre_pending&&!evv&&!pev&&!flushing&&!flush_valid;
 assign gcr=state==0&&!evv&&!flushing&&!flush_valid&&
  ((gcp[7:0]==12&&pre_pending&&all_empty&&transport_idle)||gcp[7:0]!=12)&&
  (gcp[7:0]!=9||(all_empty&&transport_idle&&sl==0&&dinl==0));
 always @*begin
  idx=0;found=-1;hit=0;hit_slot=0;empty_comb=1;miss_valid=0;miss_lane=0;miss_ctx=0;miss_slot=0;
  for(i=0;i<LANES;i=i+1)begin
   if(qvalid[i]||!lempty[i]||olevel[i]!=0)empty_comb=0;
   found=-1;for(j=0;j<4;j=j+1)if(ctx_valid[j]&&qp[i][95:0]=={ctx_cmd[j][207:176],ctx_cmd[j][79:48],ctx_cmd[j][175:144]})found=j;
   lane_ctx[i]=found<0?0:found;lw[i]=found<0?16'd0:ctx_width[found];lh[i]=found<0?16'd0:ctx_height[found];
   lane_status[i]=0;
   if(found<0)lane_status[i]=2;
   else if(ctx_failed[found])lane_status[i]=ctx_error[found][135:128];
   else if(qp[i][127:112]>255||qp[i][175:160]>=ctx_count[found]||qp[i][111:96]>=((ctx_width[found]+32'd15)>>4)*((ctx_height[found]+32'd15)>>4))lane_status[i]=1;
   if(lane_status[i]!=0)hit[i]=1;
   else for(j=0;j<2;j=j+1)begin
    idx=i*2+j;
    if(param_valid[idx]&&param_tag[idx][95:0]==qp[i][95:0]&&param_tag[idx][111:96]==qp[i][111:96]&&
       param_tag[idx][127:112]==qp[i][175:160]&&param_tag[idx][143:128]==qp[i][191:176])begin hit[i]=1;hit_slot[i]=j;end
   end
   if(qvalid[i]&&!hit[i]&&!miss_valid)begin miss_valid=1;miss_lane=i;miss_ctx=found;miss_slot=replace_slot[i];end
  end
 end
 wire [LANES*224-1:0] pool_requests;wire [LANES*128-1:0] pool_params;
 wire [LANES*16-1:0] pool_x,pool_y,pool_w,pool_h;
 wire [LANES*8-1:0] pool_status;wire [LANES-1:0] pool_valid;
 wire [LANES*218-1:0] pool_responses;wire [LANES*32-1:0] pool_q,pool_e,pool_a;
 genvar g;
 generate for(g=0;g<LANES;g=g+1)begin:lanes
  localparam [6:0] PBASE=g*2;wire [6:0] pidx=PBASE+{6'b0,hit_slot[g]};
  m05_fifo #(.W(224),.DEPTH(2)) iq(.clk(clk),.rst_n(rst_n),.clear(flushing),
   .in_valid(i0905_valid[g]&&kernel_mode&&!stop_kernel_accept&&!flushing&&!flush_valid),.in_ready(qinput_ready[g]),.in_data(i0905_payload[g*224+:224]),
   .out_valid(qvalid[g]),.out_ready(qready[g]),.out_data(qp[g]),.level(qlevel[g]));
  assign i0905_ready[g]=qinput_ready[g]&&kernel_mode&&!stop_kernel_accept&&!flushing&&!flush_valid;
  assign pool_valid[g]=qvalid[g]&&hit[g]&&!unknown_busy[g];
  assign pool_requests[g*224+:224]=qp[g];
  assign pool_params[g*128+:128]=lane_status[g]!=0?128'b0:m05_param_unpack(params[pidx]);
  assign pool_x[g*16+:16]=lane_status[g]!=0?16'b0:origin_x[pidx];
  assign pool_y[g*16+:16]=lane_status[g]!=0?16'b0:origin_y[pidx];
  assign pool_w[g*16+:16]=lw[g];assign pool_h[g*16+:16]=lh[g];assign pool_status[g*8+:8]=lane_status[g];
  assign lp[g]=pool_responses[g*218+:218];assign i0509_payload[g*218+:218]=lp[g];
  assign debug_q[g]=pool_q[g*32+:32];assign debug_exp[g]=pool_e[g*32+:32];assign debug_alpha[g]=pool_a[g*32+:32];
  assign olevel[g]=0;assign lready[g]=i0509_ready[g];
 end endgenerate
 assign i0509_valid=lvalid;
 m05_kernel_pool pool(.clk(clk),.rst_n(rst_n),.flush(flushing),
  .enable(kernel_mode&&!stop_kernel_accept&&!flushing&&!flush_valid),.pre_active(pre_active),.pmce(pmce),.pace(pace),
  .in_valid(pool_valid),.in_ready(qready),.requests(pool_requests),.parameters(pool_params),
  .origin_x(pool_x),.origin_y(pool_y),.width(pool_w),.height(pool_h),.status(pool_status),
  .out_valid(lvalid),.out_ready(i0509_ready),.responses(pool_responses),
  .debug_q(pool_q),.debug_exp(pool_e),.debug_alpha(pool_a),.empty(lempty),
  .pma(pma),.pmb(pmb),.paa(paa),.pab(pab),.my(my),.ay(ay));
 m05_pre pre(.clk(clk),.rst_n(rst_n),.start(pstart),.cancel(pcancel||flushing),.descriptor(descriptor),
  .busy(pb),.done(pdone),.error(perror),.status(pstatus),.error_index(pindex),
  .rq_valid(prv),.rq_ready(prr),.rq_addr(pra),.rq_bytes(prbytes),.rq_object(probj),
  .rd_valid(rdv&&read_owner==1),.rd_done(rdone&&read_owner==1),.rd_error(rerror),.rd_status(rstatus),.rd_data(rdata),.rd_offset(roff),
  .wr_valid(pwv),.wr_ready(pwr),.wr_addr(pwa),.wr_bits(pwbits),.wr_offset(woff),.wr_data(pwd),
  .wr_done(wdone),.wr_error(werror),.wr_status(wstatus),
  .stream_valid(psv),.stream_ready(psr),.stream_data(psd),.stream_nbits(psnb),.stream_first(psfirst),.stream_last(pslast),.stream_offset(psoff),
  .mul_ce(pmce),.add_ce(pace),.mul_a(pma),.mul_b(pmb),.mul_y(my[2303:0]),.add_a(paa),.add_b(pab),.add_y(ay[1919:0]),
  .debug_valid(debug_valid),.debug_stage(debug_stage),.debug_index(debug_index),.debug_values(debug_values));
 wire [321:0] ps_payload={psd,8'd0,pslast,psfirst,psnb,psoff,16'd6,pcmd[207:176],pcmd[207:176],pcmd[79:48],pcmd[175:144]};
 wire siv,sir;wire [321:0] sip;
 m05_fifo #(.W(322),.DEPTH(16)) sf(.clk(clk),.rst_n(rst_n),.clear(flushing),
  .in_valid(psv||state==17),.in_ready(psr),.in_data(state==17?{128'd0,8'd0,1'b1,1'b1,8'd0,32'd0,16'd6,pcmd[207:176],pcmd[207:176],pcmd[79:48],pcmd[175:144]}:ps_payload),.out_valid(i0506_valid),.out_ready(i0506_ready),.out_data(i0506_payload),.level(sl));
 reg [223:0] loading_request;reg [127:0] loading_param;
 wire l2_lookup=0&&state==0&&kernel_mode&&miss_valid&&!gcv&&!(pcv&&pcr)&&lane_status[miss_lane]==0&&!flushing&&!flush_valid;
 wire l2_hit;wire[127:0]l2_data;
 wire[LANES-1:0]l2_errors;
 genvar l2g;generate for(l2g=0;l2g<LANES;l2g=l2g+1)begin:l2_error_check
 assign l2_errors[l2g]=lvalid[l2g]&&lready[l2g]&&lp[l2g][217:210]!=0;
 end endgenerate
 wire l2_clear=flush_valid||flushing||(gcv&&gcr)||(pcv&&pcr)||(|l2_errors);
 wire[7:0]cache_status;
 wire l2_fill=0&&state==33&&cache_status==0&&ctx_valid[loading_ctx]&&!ctx_failed[loading_ctx]&&!l2_clear;
 generate if(0)begin:shared_parameter_cache
 m05_param_cache cache(clk,rst_n,l2_clear,l2_lookup,
 {ctx_kernel[miss_ctx],qp[miss_lane][95:0],qp[miss_lane][175:160]},l2_hit,l2_data,
 l2_fill,{ctx_kernel[loading_ctx],loading_request[95:0],loading_request[175:160]},loading_param);
 end else begin assign l2_hit=0;assign l2_data=0;end endgenerate



 wire[31:0]v5_param_hits=0,v5_param_misses=0;





 reg [15:0] div_quot,div_rem,div_den;reg [4:0] div_step;reg [16:0] div_trial;
 reg [255:0] wp;reg [31:0] bits;
 wire [321:0] din;wire dinv,dinr;
 m05_fifo #(.W(322),.DEPTH(16)) inf(.clk(clk),.rst_n(rst_n),.clear(1'b0),
  .in_valid(i0105_valid),.in_ready(i0105_ready),.in_data(i0105_payload),.out_valid(dinv),.out_ready(dinr),.out_data(din),.level(dinl));
 wire rv0,rr0,av0,ar0,wv0,wr0;wire [255:0] rp0,ap0;wire [321:0] wp0;
 m05_fifo #(.W(256),.DEPTH(2)) rboundary(.clk(clk),.rst_n(rst_n),.clear(1'b0),
  .in_valid(rv0),.in_ready(rr0),.in_data(rp0),.out_valid(i0501_valid),.out_ready(i0501_ready),.out_data(i0501_payload),.level());
 m05_fifo #(.W(256),.DEPTH(2)) aboundary(.clk(clk),.rst_n(rst_n),.clear(1'b0),
  .in_valid(av0),.in_ready(ar0),.in_data(ap0),.out_valid(i0510a_valid),.out_ready(i0510a_ready),.out_data(i0510a_payload),.level());
 m05_fifo #(.W(322),.DEPTH(2)) wboundary(.clk(clk),.rst_n(rst_n),.clear(1'b0),
  .in_valid(wv0),.in_ready(wr0),.in_data(wp0),.out_valid(i0510w_valid),.out_ready(i0510w_ready),.out_data(i0510w_payload),.level());
 m05_transport transport(.clk(clk),.rst_n(rst_n),.flush(flushing||flush_valid),.abort_write(pcancel),
  .r_valid(rv),.r_ready(rrdy),.r_request(rp),.r_data_valid(rdv),.r_data(rdata),.r_offset(roff),.r_last(rlast),.r_done(rdone),.r_error(rerror),.r_status(rstatus),
  .w_valid(pwv&&pre_active),.w_ready(pwr),.w_request(wp),.w_bits(pwbits),.wd_valid(pb),.wd_data(pwd),.wd_offset(woff),.wd_take(wtake),
  .w_done(wdone),.w_error(werror),.w_status(wstatus),
  .i0501_valid(rv0),.i0501_ready(rr0),.i0501_payload(rp0),
  .i0105_valid(dinv),.i0105_ready(dinr),.i0105_payload(din),
  .i0105e_valid(i0105e_valid),.i0105e_ready(i0105e_ready),.i0105e_payload(i0105e_payload),
  .i0510a_valid(av0),.i0510a_ready(ar0),.i0510a_payload(ap0),
  .i0510w_valid(wv0),.i0510w_ready(wr0),.i0510w_payload(wp0),
  .i1005e_valid(i1005e_valid),.i1005e_ready(i1005e_ready),.i1005e_payload(i1005e_payload),
  .idle(transport_idle),.read_bytes(read_bytes),.write_bytes(write_bytes),.read_transactions(read_transactions),.write_transactions(write_transactions));
 function [255:0] req;
 input [409:0] c;input [31:0] tid;input [7:0] op;input [15:0] obj;input [63:0] addr;input [31:0] bytes;
 begin req={8'd5,bytes,addr,obj,op,tid,c[207:176],c[79:48],c[175:144]};end
 endfunction
 function [231:0] eventp;
 input [409:0] c;input [31:0] obj;input [7:0] code;input [31:0] count;input [63:0] refaddr;
 begin eventp={refaddr,count,code,obj,c[207:176],c[79:48],c[175:144]};end
 endfunction
 assign cache_status=fail_status!=0?fail_status:
  (loading_param[125:110]!=loading_request[175:160]||loading_param[127]||!loading_param[126])?8'd2:
  (loading_param[21:14]==255||loading_param[44:37]==255||loading_param[60:56]==31||loading_param[76:72]==31||loading_param[92:88]==31||loading_param[108:104]==31)?8'd3:
  (loading_param[109]&&loading_param[108:94]!=0||loading_param[108:94]>15'h3c00)?8'd1:8'd0;
 // Only use this lookup after the parameter read has completed and passed
 // cache_status. A hit never bypasses the original gid/format validation.
 wire tile_origin_hit=(ENABLE_TILE_ORIGIN_CACHE!=0)&&tile_origin_valid[loading_lane]&&
  ctx_valid[loading_ctx]&&!ctx_failed[loading_ctx]&&
  tile_origin_tag[loading_lane]==loading_request[95:0]&&
  tile_origin_tile[loading_lane]==loading_request[111:96]&&
  tile_origin_width[loading_lane]==ctx_width[loading_ctx]&&
  tile_origin_height[loading_lane]==ctx_height[loading_ctx];
 // All span arithmetic is widened before addition; never accept wrapped offsets.
 wire asset_layout_bad=
  ({32'd0,descriptor[351:320]}+{32'd0,descriptor[127:96]}*64'd12>{32'd0,descriptor[511:480]})||
  ({32'd0,descriptor[383:352]}+{32'd0,descriptor[95:64]}*64'd12>{32'd0,descriptor[511:480]})||
  ({32'd0,descriptor[415:384]}+{32'd0,descriptor[95:64]}*64'd12>{32'd0,descriptor[511:480]})||
  ({32'd0,descriptor[447:416]}+{32'd0,descriptor[127:96]}*64'd96>{32'd0,descriptor[511:480]})||
  ({32'd0,descriptor[479:448]}+{32'd0,descriptor[95:64]}*64'd352>{32'd0,descriptor[511:480]})||
  ({1'b0,descriptor[255:192]}+{33'd0,descriptor[511:480]}>65'h0ffffffffffffffff)||
  ({1'b0,descriptor[191:128]}+65'd12375>65'h0ffffffffffffffff)||
  ({1'b0,descriptor[319:256]}+(({33'd0,descriptor[127:96]}*65'd36+7)>>3)>65'h0ffffffffffffffff);
 wire render_layout_bad=descriptor[579:576]!=0||
  ({1'b0,descriptor[639:576]}+{33'd0,descriptor[95:64]}*65'd16>65'h0ffffffffffffffff)||
  ({1'b0,descriptor[703:640]}+65'd60>65'h0ffffffffffffffff);
 wire desc_bad=descriptor[31:0]!=32'h4435304d||descriptor[63:32]!=3||descriptor[543:512]!=32'h0104060a||(descriptor[575:544]!=PROFILE&&descriptor[575:544]!=KERNEL_PROFILE)||
  descriptor[95:64]>65536||descriptor[127:96]>65536||descriptor[95:64]>0&&descriptor[127:96]==0||
  descriptor[1631:704]!=0||descriptor[2047:1632]!=0;
 always @*begin
  rv=0;rp=0;
  if(state==10||state==20)begin rv=1;rp=req(state==10?pcmd:kcmd,txn,0,16'h0500,(state==10?pcmd[345:282]:kcmd[345:282]),256);end
  else if(state==22)begin rv=1;rp=req(kcmd,txn,0,2,descriptor[703:640],60);end
  else if(pre_active&&prv)begin rv=1;rp=req(pcmd,txn,0,probj,pra,prbytes);end
  else if(state==35)begin rv=1;rp=req(ctx_cmd[loading_ctx],txn,0,14,ctx_kernel[loading_ctx]+{44'b0,loading_request[175:160],4'b0},16);end
  else if(!0&&state==0&&kernel_mode&&miss_valid&&!gcv&&!(pcv&&pcr))begin rv=1;rp=req(ctx_cmd[miss_ctx],txn,0,14,ctx_kernel[miss_ctx]+{44'b0,qp[miss_lane][175:160],4'b0},16);end
  if(flushing||flush_valid||txn==32'hffffffff)rv=0;
  wp=req(pcmd,txn,1,6,pwa,(pwbits+7)>>3);
  div_trial={div_rem,div_quot[15]};
 end
 assign prr=rrdy&&pre_active&&state!=10&&state!=20&&state!=22;
 always @(posedge clk)begin
  if(!rst_n)begin
   state<=0;kernel_mode<=0;pre_pending<=0;pre_announced<=0;empty_announced<=0;ctx_valid<=0;ctx_failed<=0;error_pending<=0;
   evv<=0;pev<=0;pstart<=0;pcancel<=0;flushing<=0;flush_ack<=0;txn<=0;epoch_floor<=0;cycles<=0;param_valid<=0;replace_slot<=0;ctx_next<=0;unknown_busy<=0;unknown_pending<=0;tile_origin_valid<=0;
  end else begin
   cycles<=cycles+1;pstart<=0;pcancel<=0;flush_ack<=0;
   if(evv&&evr)evv<=0;if(pev&&per)pev<=0;
   if(flush_valid)begin flushing<=1;epoch_floor<=flush_epoch;kernel_mode<=0;pcancel<=1;ctx_valid<=0;param_valid<=0;tile_origin_valid<=0;end
   if(flushing)begin
    if(transport_idle&&dinl==0&&!pb)begin flushing<=0;flush_ack<=1;state<=0;pre_pending<=0;pre_announced<=0;empty_announced<=0;evv<=0;pev<=0;error_pending<=0;unknown_busy<=0;unknown_pending<=0;end
   end else if(!flush_valid)begin
    if(rv&&rrdy)begin
     txn<=txn+1;
     if(state==10||state==20)begin read_owner<=0;state<=state+1;descriptor<=0;end
     else if(state==22)begin read_owner<=3;state<=23;end
     else if(pre_active)read_owner<=1;
     else begin
      read_owner<=2;if(state!=35)begin loading_lane<=miss_lane;loading_slot<=miss_slot;loading_ctx<=miss_ctx;loading_request<=qp[miss_lane];end state<=30;
     end
    end
    if(l2_lookup)begin loading_lane<=miss_lane;loading_slot<=miss_slot;loading_ctx<=miss_ctx;loading_request<=qp[miss_lane];state<=34;end
    if(state==34)begin if(l2_hit)begin loading_param<=l2_data;fail_status<=0;state<=33;end else state<=35;end
    if(pwv&&pwr)txn<=txn+1;
    if(rdv&&read_owner==0)descriptor[roff+:128]<=rdata;
    if(rdv&&read_owner==2)loading_param<=rdata;
    if(rdv&&read_owner==3&&roff==384)begin ctx_width[ctx_next]<=rdata[79:64];ctx_height[ctx_next]<=rdata[95:80];end
    if(pcr&&pcv)begin
     pcmd<=pcp;pre_pending<=1;pre_announced<=0;empty_announced<=0;
     if(pcp[7:0]!=4||pcp[15:8]!=0||pcp[409:378]!=PROFILE||pcp[175:144]<epoch_floor)begin
      evv<=1;evp<=eventp(pcp,16'h0500,2,32'hffffffff,pcp[345:282]);pev<=1;pep<=eventp(pcp,6,2,32'hffffffff,0);pre_pending<=0;
     end
    end
    if(pre_pending&&!pre_announced&&!evv&&!(|error_pending)&&!(|unknown_pending))begin evv<=1;evp<=eventp(pcmd,16,0,0,0);pre_announced<=1;end
    else if(pre_pending&&pre_announced&&all_empty&&!empty_announced&&!evv&&!(|error_pending)&&!(|unknown_pending)&&transport_idle&&state==0)begin
     evv<=1;evp<=eventp(pcmd,16,0,2,0);empty_announced<=1;
    end
    if(|i0905_valid)empty_announced<=0;
    if(gcv&&gcr)begin
     if(gcp[7:0]==12&&gcp[15:8]==0&&gcp[409:378]==PROFILE&&gcp[175:144]==pcmd[175:144]&&gcp[79:48]==pcmd[79:48]&&gcp[207:176]==pcmd[207:176])begin
      kernel_mode<=0;param_valid<=0;tile_origin_valid<=0;failed_index<=32'hffffffff;state<=10;
     end else if(gcp[7:0]==13&&gcp[15:8]==1&&gcp[409:378]==KERNEL_PROFILE&&gcp[175:144]>=epoch_floor)begin
      if(gcp[345:282]==0&&gcp[377:346]==0)begin kernel_mode<=1;pre_pending<=0;pre_announced<=0;empty_announced<=0;end
      else if(context_space)begin
       // Invalidate even if loading the replacement descriptor later fails.
       tile_origin_valid<=0;kcmd<=gcp;ctx_next<=context_slot;state<=20;
      end
      else begin evv<=1;evp<=eventp(gcp,16,4,32'hffffffff,0);end
     end else if(gcp[7:0]==9&&all_empty&&transport_idle)begin
      for(sj=0;sj<4;sj=sj+1)if(ctx_valid[sj]&&ctx_cmd[sj][175:144]==gcp[175:144]&&ctx_cmd[sj][79:48]==gcp[79:48]&&ctx_cmd[sj][207:176]==gcp[207:176])begin
       ctx_valid[sj]<=0;ctx_failed[sj]<=0;error_pending[sj]<=0;
      end
      for(sj=0;sj<LANES*2;sj=sj+1)if(param_tag[sj][95:0]=={gcp[207:176],gcp[79:48],gcp[175:144]})param_valid[sj]<=0;
      for(sj=0;sj<LANES;sj=sj+1)if(tile_origin_tag[sj]=={gcp[207:176],gcp[79:48],gcp[175:144]})tile_origin_valid[sj]<=0;
      evv<=1;evp<=eventp(gcp,16,6,32'hffffffff,0);
     end
     else begin evv<=1;evp<=eventp(gcp,16,2,32'hffffffff,0);end
    end
    if((state==11||state==21)&&rdone)begin
     if(rerror)begin fail_status<=rstatus;state<=state==11?15:25;end
     else state<=state==11?12:24;
    end
    if(state==12)begin
     if(desc_bad||asset_layout_bad||descriptor[575:544]!=pcmd[409:378]||descriptor[95:64]!=pcmd[377:346])begin fail_status<=2;state<=15;end
     else if(descriptor[95:64]==0)state<=17;
     else begin pstart<=1;state<=13;end
    end
    if(state==13&&pdone)begin if(perror)begin fail_status<=pstatus;failed_index<=pindex;state<=15;end else state<=14;end
    if(state==17&&psr)state<=14;
    if(state==14&&sl==0&&transport_idle&&!pev)begin pev<=1;pep<=eventp(pcmd,6,0,descriptor[95:64],0);state<=16;end
    if(state==16&&!pev&&!evv)begin evv<=1;evp<=eventp(pcmd,16,0,1,0);state<=0;pre_pending<=0;end
    if(state==15&&transport_idle&&!pb&&sl==0&&!pev&&!evv)begin
     pev<=1;pep<=eventp(pcmd,6,fail_status,failed_index,0);evv<=1;evp<=eventp(pcmd,6,fail_status,failed_index,0);pre_pending<=0;state<=0;
    end
    if(state==24)begin
     if(desc_bad||descriptor[95:64]!=kcmd[377:346]||(descriptor[575:544]!=PROFILE&&descriptor[575:544]!=kcmd[409:378])||render_layout_bad)begin fail_status<=2;state<=25;end
     else state<=22;
    end
    if(state==23&&rdone)begin
     if(rerror)begin fail_status<=rstatus;state<=25;end
     else state<=26;
    end
    if(state==26)begin
     if(ctx_width[ctx_next]==0||ctx_height[ctx_next]==0||((ctx_width[ctx_next]+32'd15)>>4)*((ctx_height[ctx_next]+32'd15)>>4)>16384)begin fail_status<=1;state<=25;end
     else begin
      ctx_valid[ctx_next]<=1;ctx_failed[ctx_next]<=0;ctx_cmd[ctx_next]<=kcmd;ctx_kernel[ctx_next]<=descriptor[639:576];ctx_count[ctx_next]<=descriptor[95:64];
      kernel_mode<=1;state<=0;
     end
    end
    if(state==25&&!evv)begin evv<=1;evp<=eventp(kcmd,16'h0500,fail_status,32'hffffffff,kcmd[345:282]);state<=0;end
    if(state==30&&rdone)begin fail_status<=rerror?rstatus:8'd0;state<=33;end
    if(state==33)begin
     if(cache_status!=0)begin
      tile_origin_valid<=0;
      ctx_failed[loading_ctx]<=1;error_pending[loading_ctx]<=1;ctx_error[loading_ctx]<=eventp(ctx_cmd[loading_ctx],14,cache_status,{16'b0,loading_request[175:160]},ctx_kernel[loading_ctx]);state<=0;
     end else if(tile_origin_hit)begin
      // Same publication as state 32, with a previously computed origin.
      // No new state, arithmetic, interface or lane-pipeline latency is added.
      cache_index=loading_lane*2+loading_slot;
      params[cache_index]<=m05_param_pack(loading_param);param_tag[cache_index]<={loading_request[191:160],loading_request[111:0]};
      origin_x[cache_index]<=tile_origin_x[loading_lane];origin_y[cache_index]<=tile_origin_y[loading_lane];
      param_valid[cache_index]<=1;replace_slot[loading_lane]<=!loading_slot;state<=0;
     end else begin
      div_quot<=loading_request[111:96];div_rem<=0;div_den<=(ctx_width[loading_ctx]+32'd15)>>4;div_step<=0;state<=31;
     end
    end
    if(state==31)begin
     div_quot<=div_quot<<1;div_rem<=div_trial;
     if(div_trial>={1'b0,div_den})begin div_rem<=div_trial-div_den;div_quot<=(div_quot<<1)|16'd1;end
     div_step<=div_step+1;if(div_step==15)state<=32;
    end
    if(state==32)begin
     cache_index=loading_lane*2+loading_slot;
     params[cache_index]<=m05_param_pack(loading_param);param_tag[cache_index]<={loading_request[191:160],loading_request[111:0]};origin_x[cache_index]<=div_rem<<4;origin_y[cache_index]<=div_quot<<4;
     param_valid[cache_index]<=1;replace_slot[loading_lane]<=!loading_slot;state<=0;
     if(ENABLE_TILE_ORIGIN_CACHE!=0)begin
      tile_origin_tag[loading_lane]<=loading_request[95:0];tile_origin_tile[loading_lane]<=loading_request[111:96];
      tile_origin_width[loading_lane]<=ctx_width[loading_ctx];tile_origin_height[loading_lane]<=ctx_height[loading_ctx];
      tile_origin_x[loading_lane]<=div_rem<<4;tile_origin_y[loading_lane]<=div_quot<<4;
      tile_origin_valid[loading_lane]<=ctx_valid[loading_ctx]&&!ctx_failed[loading_ctx];
     end
    end
    for(si=0;si<LANES;si=si+1)begin
     if(qvalid[si]&&qready[si]&&lane_status[si]==2)begin
      known_temp=0;for(sj=0;sj<4;sj=sj+1)if(ctx_valid[sj]&&qp[si][95:0]=={ctx_cmd[sj][207:176],ctx_cmd[sj][79:48],ctx_cmd[sj][175:144]})known_temp=1;
      if(!known_temp)begin unknown_busy[si]<=1;unknown_tag[si]<=qp[si][95:0];end
     end
     if(lvalid[si]&&lready[si]&&unknown_busy[si]&&!unknown_pending[si]&&lp[si][95:0]==unknown_tag[si]&&lp[si][217:210]!=0)begin
      unknown_pending[si]<=1;unknown_error[si]<={64'd0,16'd0,lp[si][175:160],lp[si][217:210],32'd14,lp[si][95:0]};
     end
    end
    // Error events are task-scoped; other frame contexts remain runnable.
    for(si=0;si<LANES;si=si+1)if(lvalid[si]&&lready[si]&&lp[si][217:210]!=0)begin
     for(sj=0;sj<4;sj=sj+1)if(ctx_valid[sj]&&lp[si][95:0]=={ctx_cmd[sj][207:176],ctx_cmd[sj][79:48],ctx_cmd[sj][175:144]}&&!ctx_failed[sj])begin
      tile_origin_valid<=0;
      ctx_failed[sj]<=1;error_pending[sj]<=1;ctx_error[sj]<=eventp(ctx_cmd[sj],14,lp[si][217:210],{16'b0,lp[si][175:160]},0);
     end
    end
    if(state==0&&!evv&&!gcv&&!pcv)begin
     selected=-1;for(sj=3;sj>=0;sj=sj-1)if(error_pending[sj])selected=sj;
     if(selected>=0)begin evv<=1;evp<=ctx_error[selected];error_pending[selected]<=0;end
     else begin
      selected=-1;for(sj=LANES-1;sj>=0;sj=sj-1)if(unknown_pending[sj])selected=sj;
      if(selected>=0)begin evv<=1;evp<=unknown_error[selected];unknown_pending[selected]<=0;unknown_busy[selected]<=0;end
     end
    end
   end
  end
 end
endmodule

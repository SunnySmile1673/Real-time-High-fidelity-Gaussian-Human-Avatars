// Fixed V7 T3_Q500 production module; see external release documentation.
module m04_network(input wire clk,rst_n,start,cancel,input wire [63:0] pose_base,model_base,coeff_base,
 input wire [31:0] model_id,input wire empty,
 output reg busy,done,error,output reg [7:0] error_status,
 output reg [15:0] error_object,output reg [31:0] error_index,output reg [63:0] error_ref,
 output reg req_valid,input wire req_ready,output reg [63:0] req_addr,
 output reg [31:0] req_bytes,output reg [15:0] req_object,
 input wire data_valid,input wire [127:0] data,input wire [31:0] data_offset,input wire data_last,
 output wire block_ready,input wire grant,output reg block_done,
 output reg write_valid,input wire write_ready,output wire [63:0] write_addr,output wire [31:0] write_bits,
 output wire [127:0] write_data,output wire write_data_valid,input wire write_take,input wire [31:0] write_offset,input wire write_done,
 output wire [63:0] mul_valid,add_valid,output wire [2047:0] mul_a,mul_b,add_a,add_b,
 input wire [63:0] mul_ov,add_ov,input wire [2047:0] mul_y,add_y);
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
 localparam IDLE=0,META_REQ=1,META_WAIT=2,POSE_REQ=3,POSE_WAIT=4,SET_BLOCK=5,
  WEIGHT_REQ=6,WEIGHT_WAIT=7,READY=8,CALC=9,SAVE=10,ADVANCE=11,
  COMBINE=12,COMBINE_WAIT=13,WRITE=14,WRITE_WAIT=15,FAIL=16,INIT_COEFF=17,INIT_ADDR=18,INIT_READ=19,INIT_DECODE=20,
  INIT_ENCODE=21,INIT_WRITE=22,INIT_DRAIN=23,META_PID_Q=24,META_EMBED_Q=25;
 reg [4:0] state;reg [2:0] layer,part;reg [8:0] anchor,active_count,active_pos;
 reg [7:0] block_no;reg [5:0] groups;reg [8:0] nout;reg empty_saved;
 reg [63:0] pb,mb,cb;reg [31:0] mid;reg [15:0] threshold;
 reg [127:0] meta_header0,meta_header1;reg [15:0] meta_threshold;reg [15:0] features[0:63],trunk1[0:191],shared_head[0:179],summary[0:95];
 reg [15:0] gate_hidden[0:7],adapter_hidden[0:39];// 初始化每拍复用一个系数通路；只保存跨拍需要的编号、地址和数值。
 reg [2:0] init_pid;reg [4:0] init_j;
 reg [7:0] init_head_addr,init_fmt_addr;
 reg [15:0] init_value;reg [7:0] init_format;
 reg [31:0] init_decoded;reg [11:0] init_encoded;
 reg [7:0] coeff_we;reg [87:0] coeff_wdata;reg [87:0] coeff_waddr;
 wire [10:0] coeff_q[0:7];reg [13:0] pack_index;reg pack_pending;
 reg [2:0] pack_bank;reg [138:0] pack_acc;reg [7:0] pack_nbits;
 wire pack_read=state==WRITE_WAIT&&!empty_saved&&!pack_pending&&pack_nbits<128&&pack_index<9000;
 wire [10:0] coeff_read_addr=pack_index[13:3];
 genvar cg;
 generate for(cg=0;cg<8;cg=cg+1)begin:coeff_bank
  // Logical 1125 x 11 per bank; macro wrapper may round depth/width upward.
  skegs_sram #(.WIDTH(11),.DEPTH(1125),.AW(11)) coeff_store(
   .clk(clk),.re(pack_read&&pack_index[2:0]==cg),.ra(coeff_read_addr),.q(coeff_q[cg]),
   .we(rst_n&&!cancel&&!error&&coeff_we[cg]),.wa(coeff_waddr[cg*11+:11]),.d(coeff_wdata[cg*11+:11]));
 end endgenerate
 integer ci,cbank;
 // synopsys translate_off
 reg [31:0] scores[0:299];
 // synopsys translate_on
 reg [10:0] score_observe[0:299];reg active[0:299];reg [15:0] active_ids[0:299];
 reg [3:0] load_lane;reg [5:0] load_group;reg [2047:0] registered_x;
 reg hidden_selected;
 reg [7:0] hidden_format;
 wire [127:0] hidden_q,hidden_d;
 wire [255:0] hidden_x;
 reg load_active,loaded,loaded_bad;
 reg [2:0] load_layer,load_part;
 reg [8:0] load_anchor;reg [7:0] load_block;
 reg [5:0] load_groups;reg [127:0] load_bias;
 reg [15:0] xhalf;
 reg [127:0] bias_half;reg [31:0] block_addr;reg data_bad,meta_format_bad,meta_numeric_bad;
 wire [127:0] weight_word[0:7];wire [5:0] group_index;wire fetch;
 reg dot_start;wire dot_busy,dot_done;wire [255:0] dot_result;
 reg [2047:0] dot_x,dot_w;reg [255:0] dot_bias,input_group;
 wire [63:0] dm,da;wire [2047:0] dma,dmb,daa,dab;
 reg [63:0] extra_valid;reg [2047:0] extra_a,extra_b;
 reg [255:0] saved_result;reg [15:0] htemp;reg [11:0] qtemp;reg [31:0] ftemp;
 integer l,k,ix,pid,ck;
 reg block_compact;reg [31:0] range_value,max_value;integer cf;
 reg [7:0] block_format,source_code,max_exp,min_exp,head_format,output_format;reg [16:0] bfp_temp;
 reg [7:0] format_index,source_format;
 reg [1303:0] activation_formats;
 reg [7:0] anchor_pid;
 reg [63:0] anchor_embedding;
 reg [8:0] cached_anchor;
 reg cached_anchor_valid;
 wire [127:0] meta_q;
 wire need_anchor_meta=layer>=4&&(!cached_anchor_valid||cached_anchor!=anchor);
 wire meta_re=state==SET_BLOCK&&need_anchor_meta||state==META_PID_Q;
 wire [7:0] meta_ra=state==META_PID_Q?8'd32+{1'b0,anchor[8:1]}:8'd4+{3'b0,anchor[8:4]};
 skegs_sram #(.WIDTH(128),.DEPTH(256),.AW(8),.PW(64),.PD(128),.PA(7)) anchor_metadata(
  .clk(clk),.re(rst_n&&!cancel&&meta_re),.ra(meta_ra),.q(meta_q),
  .we(rst_n&&!cancel&&state==META_WAIT&&data_valid),.wa(data_offset[14:7]),.d(data));
 // 163 format bytes occupy already allocated, otherwise unused metadata
 // at bytes 3200..3362. No activation word or interface grows.
 function [7:0] activation_format;input integer index;
 begin activation_format=activation_formats[index*8 +: 8];end endfunction
 function [31:0] decode_activation;input [15:0] value;input integer index;
 reg [7:0] fmt;begin
  fmt=activation_format(index);
  decode_activation=fmt==0?m04_half(value):(2==2?m04_bfp_decode(value,fmt):m04_act(value));
 end endfunction

 function [31:0] layer_base;input [2:0] ly;input integer p,a;
 begin
  case(ly)
   0:layer_base=4096+p*86752;
   1:layer_base=4096+p*86752+24960;
   2:layer_base=4096+p*86752+74368;
   3:layer_base=4096+p*86752+82624;
   4:layer_base=524608;
   5:layer_base=525008;
   6:layer_base=525152+a*12944;
   7:layer_base=525152+a*12944+10320;
   default:layer_base=0;
  endcase
 end endfunction
 // 当前块权重共 8 个 bank，每个 24 行 x 128 bit，总计 3072 字节；bias 独立。
 // groups 最大为 24，加载与计算的有效行均为 0..groups-1，禁止截断或取模。
 // 同步读与 registered_x 在同一时钟沿更新，保留 dot8 的一拍对齐。
 genvar g;
 generate for(g=0;g<8;g=g+1)begin:weight_bank
  wire we=rst_n&&!cancel&&!error&&load_active&&data_valid&&load_lane==g&&load_group<load_groups&&load_group<24;
  skegs_sram #(.WIDTH(128),.DEPTH(24),.AW(6),.PW(64),.PD(128),.PA(7)) weight_store(
   .clk(clk),.re(fetch),.ra(group_index),.q(weight_word[g]),.we(we),.wa(load_group),.d(data));
 end endgenerate
 m04_dot8 dots(.clk(clk),.rst_n(rst_n&&!cancel),.start(dot_start),.groups(groups),
  .x(hidden_selected?{8{hidden_x}}:registered_x),.w(dot_w),.bias(dot_bias),.group_index(group_index),.fetch(fetch),
  .busy(dot_busy),.done(dot_done),.result(dot_result),.mul_valid(dm),.add_valid(da),
  .mul_a(dma),.mul_b(dmb),.add_a(daa),.add_b(dab),.mul_ov(mul_ov),.add_ov(add_ov),.mul_y(mul_y),.add_y(add_y));
 assign mul_valid=dm;assign mul_a=dma;assign mul_b=dmb;
 assign add_valid=state==COMBINE?extra_valid:da;
 assign add_a=state==COMBINE?extra_a:daa;assign add_b=state==COMBINE?extra_b:dab;
 assign block_ready=state==READY;
 assign write_addr=cb;assign write_bits=empty_saved?0:99000;assign write_data=pack_acc[127:0];
 assign write_data_valid=state==WRITE_WAIT&&(empty_saved||pack_nbits>=128||(pack_index==9000&&!pack_pending&&pack_nbits!=0));
 always @(posedge clk)begin
  if(!rst_n||cancel||state==WRITE)begin pack_index<=0;pack_pending<=0;pack_acc<=0;pack_nbits<=0;pack_bank<=0;end
  else begin
   if(pack_read)begin pack_index<=pack_index+1'b1;pack_bank<=pack_index[2:0];pack_pending<=1;end
   if(pack_pending)begin
    pack_acc<=pack_acc|({128'b0,coeff_q[pack_bank]}<<pack_nbits);
    pack_nbits<=pack_nbits+11;pack_pending<=0;
   end
   if(write_take)begin
    pack_acc<=pack_acc>>128;pack_nbits<=pack_nbits>=128?pack_nbits-128:0;
   end
  end
 end
 always @*begin
  // Keep shared heads and residual outputs in FP16. Only the adapter
  // hidden ReLU block uses the extra significand bit before its final dot.
  format_index=0;block_compact=((8'hdf>>layer)&1);range_value=0;
  block_format=0;max_value=0;max_exp=0;min_exp=254;bfp_temp=0;
  case(layer)
   0:format_index=block_no;
   1:format_index=24+part*16+block_no;
   2:format_index=120+part*4+block_no;
   3:format_index=144+part*2+block_no;
   4:format_index=156;
   6:format_index=157+block_no;
   7:format_index=162;
   default:format_index=0;
  endcase
  for(cf=0;cf<8;cf=cf+1)if(block_no*8+cf<nout)begin
   range_value=saved_result[cf*32 +: 32];
   if((layer==0||layer==4||layer==6)&&range_value[31])range_value=0;
   if(range_value[30:0]!=0)begin
    if(range_value[30:0]>max_value[30:0])max_value={1'b0,range_value[30:0]};
    if(range_value[30:23]>max_exp)max_exp=range_value[30:23];
    if(range_value[30:23]<min_exp)min_exp=range_value[30:23];
    if(2==1&&(range_value[30:0]<31'h3b800000||range_value[30:0]>31'h42fff000))block_compact=0;
   end
  end
  if(2==2)begin
   bfp_temp=m04_bfp_encode(max_value,max_exp);
   if(bfp_temp[16])max_exp=max_exp+1'b1;
   if(max_value==0||max_value>32'h477fe000||min_exp<113||max_exp>142||max_exp-min_exp>4)block_compact=0;
   block_format=block_compact?max_exp:8'b0;
  end else block_format=block_compact?8'd1:8'd0;
 end
 always @*begin
  dot_x=0;dot_w=0;dot_bias=0;extra_valid=0;extra_a=0;extra_b=0;
  pid=anchor_pid;input_group=0;
  head_format=activation_formats[(120+pid*4+block_no)*8 +: 8];
  output_format=activation_formats[162*8 +: 8];
  for(ck=0;ck<8;ck=ck+1)begin
    ix=group_index*8+ck;xhalf=0;source_format=8'hff;source_code=0;
    case(layer)
     0:if(ix<63)xhalf=features[ix];
     1:if(ix<192)begin xhalf=trunk1[ix];source_format=ix/8;end
     2,3:begin end
     4:if(ix<16)begin xhalf=summary[pid*16+ix];source_format=144+pid*2+ix/8;end else if(ix<20)xhalf=anchor_embedding[(ix-16)*16+:16];
     5:if(ix<8)begin xhalf=gate_hidden[ix];source_format=156;end
     6:begin end
     7:if(ix<40)begin xhalf=adapter_hidden[ix];source_format=157+ix/8;end
     default:;
    endcase
    if(source_format!=8'hff)source_code=activation_formats[source_format*8 +: 8];
    input_group[ck*32 +: 32]=source_code==0?m04_half(xhalf):(2==2?m04_bfp_decode(xhalf,source_code):m04_act(xhalf));
  end
  for(l=0;l<8;l=l+1)begin
   dot_x[l*256 +: 256]=input_group;
   dot_bias[l*32 +: 32]=m04_half(bias_half[l*16 +: 16]);
   for(ck=0;ck<8;ck=ck+1)dot_w[(l*8+ck)*32 +: 32]=m04_half(weight_word[l][ck*16 +: 16]);
   extra_valid[l*8]=1;
   // Explicit flag dependency is required by Verilog-2001 @* sensitivity;
   // hiding the metadata read inside a function can retain the previous block.
   // SAVE already encoded the adapter output into the low 16 bits of the
   // existing result register. COMBINE only decodes, avoiding encoder +
   // decoder + adder alignment in one combinational path.
   extra_a[l*256 +: 32]=output_format==0?m04_half(saved_result[l*32 +: 16]):
    (2==2?m04_bfp_decode(saved_result[l*32 +: 16],output_format):m04_act(saved_result[l*32 +: 16]));
   extra_b[l*256 +: 32]=block_no*8+l<30?(head_format==0?m04_half(shared_head[pid*30+block_no*8+l]):
    (2==2?m04_bfp_decode(shared_head[pid*30+block_no*8+l],head_format):m04_act(shared_head[pid*30+block_no*8+l]))):0;
  end
 end
 wire hidden_read=fetch&&(layer==2||layer==3||layer==6);
 wire [6:0] hidden_ra=(layer==6?anchor_pid:part)*16+group_index;
 wire [6:0] hidden_wa=part*16+block_no;
 skegs_sram #(.WIDTH(128),.DEPTH(96),.AW(7),.PW(64),.PD(128),.PA(7)) hidden_store(
  .clk(clk),.re(rst_n&&!cancel&&hidden_read),.ra(hidden_ra),.q(hidden_q),
  .we(rst_n&&!cancel&&state==SAVE&&layer==1),.wa(hidden_wa),.d(hidden_d));
 genvar hx;
 generate for(hx=0;hx<8;hx=hx+1)begin:hidden_values
  wire [31:0] value=saved_result[hx*32+:32];
  assign hidden_d[hx*16+:16]=block_compact?m04_bfp_encode(value,block_format):m04_to_half(value);
  assign hidden_x[hx*32+:32]=hidden_format==0?m04_half(hidden_q[hx*16+:16]):m04_bfp_decode(hidden_q[hx*16+:16],hidden_format);
 end endgenerate
 always @(posedge clk)if(fetch)begin
  registered_x<=dot_x;hidden_selected<=hidden_read;
  hidden_format<=activation_formats[(24+hidden_ra)*8+:8];
 end
 function [5:0] layer_groups;input [2:0] ly;begin
  case(ly)0:layer_groups=8;1:layer_groups=24;2,3,6:layer_groups=16;
   4:layer_groups=3;5:layer_groups=1;7:layer_groups=5;default:layer_groups=0;endcase
 end endfunction
 task begin_load;
  input [2:0] ly,pt;input [8:0] an;input [7:0] bl;
  begin
   load_active<=1;loaded<=0;loaded_bad<=0;
   load_layer<=ly;load_part<=pt;load_anchor<=an;load_block<=bl;load_groups<=layer_groups(ly);
   load_lane<=0;load_group<=0;
   req_addr<=mb+layer_base(ly,pt,an)+bl*(layer_groups(ly)*8+1)*16;
   req_bytes<=(layer_groups(ly)*8+1)*16;req_object<=16'h0402;req_valid<=1;
  end
 endtask
 task fail;input [7:0] status;begin
  coeff_we<=0;load_active<=0;loaded<=0;req_valid<=0;error<=1;error_status<=status;state<=FAIL;write_valid<=0;
  error_index<=layer>=4?{23'b0,anchor}:{24'b0,block_no};
  if(state==POSE_REQ)begin error_object<=16'h0401;error_ref<=mb;error_index<=32'hffffffff;end
  else if(state==SET_BLOCK)begin error_object<=1;error_ref<=pb;error_index<=32'hffffffff;end
  else if(state==WEIGHT_WAIT)begin
   error_object<=16'h0402;error_ref<=mb+layer_base(layer,part,anchor)+block_no*(groups*8+1)*16;
  end else begin error_object<=(layer==5&&state==SAVE)?4:3;error_ref<=(layer==5&&state==SAVE)?64'b0:cb;end
 end endtask
 always @(posedge clk)begin
  if(!rst_n||cancel)begin state<=IDLE;busy<=0;done<=0;error<=0;req_valid<=0;write_valid<=0;dot_start<=0;block_done<=0;coeff_we<=0;load_active<=0;loaded<=0;loaded_bad<=0;end
  else begin
   done<=0;dot_start<=0;block_done<=0;coeff_we<=0;
   if(req_valid&&req_ready)req_valid<=0;
   if(data_valid&&state==POSE_WAIT)begin
    for(k=0;k<8;k=k+1)if(data[k*16+10 +: 5]==31)data_bad<=1;
   end
   if(load_active&&data_valid)begin
    for(k=0;k<8;k=k+1)if(data[k*16+10 +: 5]==31)loaded_bad<=1;
    if(load_lane==8)load_bias<=data;
    else if(load_group+1==load_groups)begin load_group<=0;load_lane<=load_lane+1'b1;end
    else load_group<=load_group+1'b1;
    if(data_last)begin load_active<=0;loaded<=1;end
   end
   case(state)
    IDLE:if(start)begin
     empty_saved<=empty;pb<=pose_base;mb<=model_base;cb<=coeff_base;mid<=model_id;busy<=1;error<=0;
     active_count<=0;active_pos<=0;anchor<=0;cached_anchor_valid<=0;part<=0;layer<=0;block_no<=0;
     if(empty)state<=WRITE;else state<=META_REQ;
    end
    META_REQ:begin req_addr<=mb;req_bytes<=4096;req_object<=16'h0401;req_valid<=1;state<=META_WAIT;meta_format_bad<=0;meta_numeric_bad<=0;end
    META_WAIT:begin
     if(data_valid)begin
      case(data_offset[14:7])
       0:meta_header0<=data;
       1:meta_header1<=data;
       2:meta_threshold<=data[15:0];
      endcase
      if(data_offset[14:7]>=200&&data_offset[14:7]<210)
       activation_formats[(data_offset[14:7]-8'd200)*128+:128]<=data;
      if(data_offset[14:7]==210)activation_formats[1303:1280]<=data[23:0];
      for(k=0;k<16;k=k+1)if((data_offset>>3)+k>=64&&(data_offset>>3)+k<364&&data[k*8 +: 8]>=6)meta_format_bad<=1;
      for(k=0;k<8;k=k+1)if((data_offset>>3)+k*2>=512&&(data_offset>>3)+k*2<2912&&data[k*16+10 +: 5]==31)meta_numeric_bad<=1;
      if(data_offset==256&&data[14:10]==31)meta_numeric_bad<=1;
     end
     if(data_valid&&data_last)state<=POSE_REQ;
    end
    POSE_REQ:begin
     if(meta_format_bad||meta_header0[31:0]!=32'h4d303441||meta_header0[63:32]!=2||meta_header1[63:32]!=32'h0104060a||meta_header0[95:64]!=mid||meta_header0[127:96]!=32'h3fc0801e||meta_header1[31:0]!=32'h012c2806)fail(2);
     else if(meta_numeric_bad)fail(3);
     else begin
      threshold<=meta_threshold;data_bad<=0;
      req_addr<=pb;req_bytes<=128;req_object<=1;req_valid<=1;state<=POSE_WAIT;
     end
    end
    POSE_WAIT:begin
     if(data_valid)for(k=0;k<8;k=k+1)features[(data_offset>>4)+k]<=data[k*16 +: 16];
     if(data_valid&&data_last)state<=SET_BLOCK;
    end
    META_PID_Q:begin
     anchor_pid<=meta_q[anchor[3:0]*8+:8];
     state<=META_EMBED_Q;
    end
    META_EMBED_Q:begin
     anchor_embedding<=anchor[0]?meta_q[127:64]:meta_q[63:0];
     cached_anchor<=anchor;cached_anchor_valid<=1;state<=SET_BLOCK;
    end
    SET_BLOCK:begin
     if(need_anchor_meta)state<=META_PID_Q;
     else if(data_bad||threshold[14:10]==31)fail(3);
     else begin
      case(layer)
       0:begin groups<=8;nout<=192;end
       1:begin groups<=24;nout<=128;end
       2:begin groups<=16;nout<=30;end
       3:begin groups<=16;nout<=16;end
       4:begin groups<=3;nout<=8;end
       5:begin groups<=1;nout<=1;end
       6:begin groups<=16;nout<=40;end
       7:begin groups<=5;nout<=30;end
      endcase
      state<=WEIGHT_REQ;
     end
    end
    WEIGHT_REQ:begin
     if(!load_active&&!loaded)begin_load(layer,part,anchor,block_no);
     state<=WEIGHT_WAIT;
    end
    WEIGHT_WAIT:if(loaded)begin
     if(load_layer!=layer||load_part!=part||load_anchor!=anchor||load_block!=block_no)fail(2);
     else if(loaded_bad)fail(3);
     else begin bias_half<=load_bias;loaded<=0;state<=READY;end
    end
    READY:if(grant)begin
     dot_start<=1;state<=CALC;
    end
    CALC:if(dot_done)begin saved_result<=dot_result;state<=SAVE;end
    SAVE:begin
     state<=ADVANCE;
     // Constant word selects avoid a full 256-word bit-write decoder.
     if(layer!=5)begin
      case(format_index[7:4])
       4'd0:activation_formats[format_index*8+:8]<=block_format;
       4'd1:activation_formats[format_index*8+:8]<=block_format;
       4'd2:activation_formats[format_index*8+:8]<=block_format;
       4'd3:activation_formats[format_index*8+:8]<=block_format;
       4'd4:activation_formats[format_index*8+:8]<=block_format;
       4'd5:activation_formats[format_index*8+:8]<=block_format;
       4'd6:activation_formats[format_index*8+:8]<=block_format;
       4'd7:activation_formats[format_index*8+:8]<=block_format;
       4'd8:activation_formats[format_index*8+:8]<=block_format;
       4'd9:activation_formats[format_index*8+:8]<=block_format;
       4'd10:activation_formats[format_index*8+:8]<=block_format;
       default:;
      endcase
     end
     for(k=0;k<8;k=k+1)if(block_no*8+k<nout)begin
      ftemp=saved_result[k*32 +: 32];
      if(ftemp[30:23]==255)fail(3);
      if((layer==0||layer==4||layer==6)&&ftemp[31])ftemp=0;
      htemp=(layer!=5&&block_compact)?(2==2?m04_bfp_encode(ftemp,block_format):m04_to_act(ftemp)):m04_to_half(ftemp);
      if(ftemp[30:23]==255||((layer!=5&&block_compact)?(2==1&&htemp[14:11]==15):htemp[14:10]==31))fail(3);
      case(layer)
       0:trunk1[block_no*8+k]<=htemp;
       1:begin end
       2:shared_head[part*30+block_no*8+k]<=htemp;
       3:summary[part*16+block_no*8+k]<=htemp;
       4:gate_hidden[k]<=htemp;
       5:begin
        // synopsys translate_off
        scores[anchor]<=ftemp;
        // synopsys translate_on
        qtemp=m04_q11(ftemp,8);score_observe[anchor]<=qtemp[10:0];
        if(qtemp[11])fail(1);
        active[anchor]<=!m04_lt(ftemp,m04_half(threshold));
        if(!m04_lt(ftemp,m04_half(threshold)))begin active_ids[active_count]<=anchor;active_count<=active_count+1'b1;end
       end
       6:adapter_hidden[block_no*8+k]<=htemp;
       7:begin saved_result[k*32 +: 16]<=htemp;state<=COMBINE;end
      endcase
     end
    end
    COMBINE:state<=COMBINE_WAIT;
    COMBINE_WAIT:if(add_ov[0])begin
     state<=ADVANCE;
     for(k=0;k<8;k=k+1)if(block_no*8+k<30)begin
      qtemp=m04_coeff_encode(add_y[k*256 +: 32]);ci=anchor*30+block_no*8+k;cbank=ci%8;
      coeff_we[cbank]<=1;coeff_waddr[cbank*11 +: 11]<=ci/8;coeff_wdata[cbank*11 +: 11]<=qtemp[10:0];if(qtemp[11])fail(1);
     end
    end
    ADVANCE:begin
     block_done<=1;
     if((block_no+1)*8<nout)begin block_no<=block_no+1'b1;state<=SET_BLOCK;end
     else begin
      block_no<=0;state<=SET_BLOCK;
      case(layer)
       0,1,2,4,6:layer<=layer+1'b1;
       3:if(part<5)begin part<=part+1'b1;layer<=0;end else begin layer<=4;anchor<=0;end
       5:begin state<=INIT_COEFF;end
       7:if(active_pos+1<active_count)begin active_pos<=active_pos+1'b1;anchor<=active_ids[active_pos+1'b1];layer<=6;end else state<=WRITE;
      endcase
     end
    end
    // 每个 anchor 只在入口查一次编号；j/8 必须随系数跨格式边界变化。
    INIT_COEFF:begin init_pid<=anchor_pid;init_j<=0;state<=INIT_ADDR;end
    INIT_ADDR:begin
     init_head_addr<=init_pid*30+init_j;
     init_fmt_addr<=120+init_pid*4+(init_j/8);state<=INIT_READ;
    end
    INIT_READ:begin
     init_value<=shared_head[init_head_addr];
     init_format<=activation_format(init_fmt_addr);state<=INIT_DECODE;
    end
    INIT_DECODE:begin
     init_decoded<=init_format==0?m04_half(init_value):m04_bfp_decode(init_value,init_format);
     state<=INIT_ENCODE;
    end
    INIT_ENCODE:begin init_encoded<=m04_coeff_encode(init_decoded);state<=INIT_WRITE;end
    INIT_WRITE:begin
     if(init_encoded[11])fail(1);
     else begin
      ci=anchor*30+init_j;cbank=ci%8;
      coeff_we[cbank]<=1;coeff_waddr[cbank*11 +: 11]<=ci/8;
      coeff_wdata[cbank*11 +: 11]<=init_encoded[10:0];
      if(init_j==29)state<=INIT_DRAIN;
      else begin init_j<=init_j+1'b1;state<=INIT_ADDR;end
     end
    end
    // coeff_we 是寄存使能；此沿才写入最后一项，之后才能进入后续读取状态。
    // cancel/reset/error 同时门控 bank 写口，不能让取消前的延迟写穿透。
    INIT_DRAIN:begin
     state<=SET_BLOCK;
     if(anchor<299)begin anchor<=anchor+1'b1;layer<=4;end
     else if(active_count!=0)begin anchor<=active_ids[0][8:0];active_pos<=0;layer<=6;end else state<=WRITE;
    end
    WRITE:begin write_valid<=1;state<=WRITE_WAIT;end
    WRITE_WAIT:begin if(write_valid&&write_ready)write_valid<=0;if(write_done)begin done<=1;busy<=0;state<=IDLE;end end
    FAIL:begin busy<=0;end
    default:;
   endcase
   // Fault priority is above every normal state advance and output commit.
   if(error)begin state<=FAIL;write_valid<=0;end
  end
 end
endmodule

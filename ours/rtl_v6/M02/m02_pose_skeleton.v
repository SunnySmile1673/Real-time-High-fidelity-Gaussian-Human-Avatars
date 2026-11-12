// Fixed V7 T3_Q500 production module; see external release documentation.
module m02_pose_skeleton #(
 parameter [63:0] SKELETON_BASE=64'h00100000,
 parameter [63:0] BONES_BASE=64'h00200000,
 parameter [63:0] FK_WORK_BASE=64'h00300000,
 parameter [63:0] POSE_CHECK_BASE=64'h00400000
) (input wire bones_release_valid,input wire [95:0] bones_release_tag,
 output reg bones_owned,output reg [95:0] bones_owner_tag,
 input wire clk,rst_n,flush_valid,input wire [31:0] flush_epoch,output reg flush_ack,
 input wire i0302_valid,output wire i0302_ready,input wire [409:0] i0302_payload,
 output wire i0203_valid,input wire i0203_ready,output wire [231:0] i0203_payload,
 output wire i0210r_valid,input wire i0210r_ready,output wire [255:0] i0210r_payload,
 input wire i1002d_valid,output wire i1002d_ready,input wire [321:0] i1002d_payload,
 output wire i0210a_valid,input wire i0210a_ready,output wire [255:0] i0210a_payload,
 output wire i0210w_valid,input wire i0210w_ready,output wire [321:0] i0210w_payload,
 input wire i1002e_valid,output wire i1002e_ready,input wire [231:0] i1002e_payload,
 output reg [63:0] cycles,output reg [31:0] overflow_count,
 output wire [31:0] read_transactions,write_transactions,read_bytes,write_bytes);
// IEEE binary32 helpers. Integer datapaths only; round to nearest, ties even.
function automatic [27:0] m02_jam;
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
  m02_jam=v;
 end
endfunction
function automatic [31:0] m02_pack;
 input s; input integer exponent; input [27:0] sig;
 reg [27:0] v; reg [24:0] rounded; integer e,k,top,n;
 begin
  v=sig; e=exponent;
  if(v[27]) begin v=m02_jam(v,1); e=e+1; end
  // Priority leading-one encoder + one barrel shift, rather than 27 serial shifts.
  top=0;for(k=0;k<27;k=k+1)if(v[k])top=k;
  n=26-top;
  if(n>e-1)n=e-1;
  if(v!=0&&e>1)begin v=v<<n;e=e-n;end
  if(e<1) begin v=m02_jam(v,1-e); e=1; end
  rounded={1'b0,v[26:3]}+(v[2]&&(v[1]||v[0]||v[3]));
  if(rounded[24]) begin rounded=rounded>>1; e=e+1; end
  if(e>=255) m02_pack={s,8'hff,23'b0};
  else if(rounded==0) m02_pack={s,31'b0};
  else if(!rounded[23]) m02_pack={s,8'b0,rounded[22:0]};
  else m02_pack={s,8'b0,rounded[22:0]} | (e<<23);
 end
endfunction
function automatic [31:0] m02_half;
 input [15:0] h; integer e,k; reg [23:0] m;
 begin
  e=h[14:10];m={14'b0,h[9:0]};
  if(e==0) begin
   e=113;
   for(k=0;k<10;k=k+1) if(m!=0&&!m[10]) begin m=m<<1;e=e-1;end
   m02_half=m==0?{h[15],31'b0}:({h[15],8'b0,m[9:0],13'b0}|(e<<23));
  end else if(e==31) m02_half={h[15],8'hff,h[9:0],13'b0};
  else m02_half={h[15],8'b0,h[9:0],13'b0}|((e+112)<<23);
 end
endfunction
function automatic [31:0] m02_fixed_float;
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
  m02_fixed_float=mag==0?32'b0:m02_pack(s,top-frac+127,sig);
 end
endfunction
// {overflow, signed Q code[11:0]}; F=9 or 10. No silent wrapping.
function automatic [12:0] m02_q12;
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
  if(e==255 || (!a[31]&&mag>2047) || (a[31]&&mag>2048))
   m02_q12={1'b1,(a[31]?12'h800:12'h7ff)};
  else m02_q12={1'b0,(a[31]?(~mag[11:0]+12'd1):mag[11:0])};
 end
endfunction
 localparam [5:0] IDLE=0,SEND=1,IO_WAIT=2,LOAD_STORE=3,LOAD_NEXT=4,
  CREAD=5,CGET=6,RAW_POSE=7,RAW_VIEW=8,STATIC_START=9,STATIC_GOT=10,
  STATIC_CACHE0=11,STATIC_CACHE1=12,PARENT_GOT=13,AXIS_STORE=14,
  ROT_START=15,ROT_WAIT=16,ENC_ROT=17,ROT_SAVED=18,PARENT_FK=19,
  MAT_START=20,MAT_WAIT=21,FK_SAVED=22,INV0=23,INV1=24,
  ROOT_BEGIN=25,ROOT_VALUE=26,ENC_WORLD=27,NEXT_JOINT=28,
  CHECK_BEGIN=29,CHECK_ROT=30,CHECK_FK_GOT=31,APPEND=32,APPEND_NEXT=33,
  TAIL=34,REPORT=35,LOAD_GOT=36,RAW_BEGIN=37,ROOT_FETCH=38;
 reg [5:0] state,io_return,cache_return;
 reg [31:0] epoch,local_id,task_id,command_count;reg [63:0] source_id,pose_base;
 reg [7:0] failure,parent_id;reg [5:0] joint_id;reg [2:0] block_id,subword;
 reg [6:0] raw_index;reg [15:0] raw_pose_value;
 reg [1:0] axis_index,mat_phase;reg [4:0] element;
 reg [95:0] axis,joint_pos,parent_pos;
 reg [511:0] matrix_a,matrix_b;
 reg [191:0] pack_buffer;
 wire [127:0] cache_q;
 reg [6:0] cache_word;reg [2:0] cache_lane;reg [15:0] cache_value;
 reg [31:0] half_index;
 reg cache_write;reg [6:0] cache_write_addr;reg [127:0] cache_write_data;
 wire cache_read=state==CREAD;
 reg [63:0] job_address;reg [15:0] job_object;reg [9:0] job_bits;
 reg job_write;reg [511:0] job_data,job_rx;
 wire mem_busy,mem_done;wire [7:0] mem_status;wire [511:0] mem_result;
 reg flushing;wire stop=flushing||flush_valid;
 wire cqv,cqr,cqready,eqready;wire [409:0] cqp;
 wire [3:0] clevel,elevel;wire eqv;wire [231:0] eqp;
 assign i0302_ready=cqready&&clevel<7&&!stop;
 m02_fifo #(.W(410),.DEPTH(8)) commands(clk,rst_n,stop,i0302_valid&&i0302_ready,cqready,i0302_payload,cqv,cqr,cqp,clevel);
 assign cqr=state==IDLE&&!stop&&!bones_owned;
 assign i0203_valid=eqv&&!stop;assign i0203_payload=eqp;
 m02_fifo #(.W(232),.DEPTH(8)) events(clk,rst_n,stop,state==REPORT&&!stop,eqready,
  {BONES_BASE,(failure==0?command_count:{26'b0,joint_id}),failure,32'd5,task_id,local_id,epoch},
  eqv,i0203_ready&&!stop,eqp,elevel);
 m02_memory memory(.clk(clk),.rst_n(rst_n),.start(state==SEND&&!stop),.cancel(stop),.write(job_write),
  .epoch(epoch),.local_id(local_id),.task_id(task_id),.object_id(job_object),.address(job_address),.bits(job_bits),.data(job_data),
  .busy(mem_busy),.done(mem_done),.status(mem_status),.result(mem_result),
  .i0210r_valid(i0210r_valid),.i0210r_ready(i0210r_ready),.i0210r_payload(i0210r_payload),
  .i1002d_valid(i1002d_valid),.i1002d_ready(i1002d_ready),.i1002d_payload(i1002d_payload),
  .i0210a_valid(i0210a_valid),.i0210a_ready(i0210a_ready),.i0210a_payload(i0210a_payload),
  .i0210w_valid(i0210w_valid),.i0210w_ready(i0210w_ready),.i0210w_payload(i0210w_payload),
  .i1002e_valid(i1002e_valid),.i1002e_ready(i1002e_ready),.i1002e_payload(i1002e_payload),
  .read_transactions(read_transactions),.write_transactions(write_transactions),.read_bytes(read_bytes),.write_bytes(write_bytes));
 wire core_rst_n=rst_n&&!stop;
 wire rot_busy,rot_done,rot_error,mat_busy,mat_done,mat_error;
 wire [287:0] rotation;wire [95:0] translation;wire [511:0] mat_result;
 m02_rotation rotate(clk,core_rst_n,state==ROT_START,axis,joint_pos,parent_pos,rot_busy,rot_done,rotation,translation,rot_error);
 m02_matmul matrix(clk,core_rst_n,state==MAT_START,matrix_a,matrix_b,mat_busy,mat_done,mat_result,mat_error);
 reg [511:0] reservoir;reg [9:0] fill;reg [31:0] check_bytes;
 reg check_fk;reg [31:0] encode_input;reg [12:0] encoded;
 reg [11:0] append_code;reg [523:0] appended;
 integer i;
 reg [511:0] raw_next;
 always @*begin raw_next=job_rx;raw_next[16*raw_index[4:0]+:16]=cache_value;end
 always @*begin
  encode_input=state==ENC_ROT?rotation[32*element+:32]:
   (state==ENC_WORLD?mat_result[32*element+:32]:job_rx[32*element+:32]);
  encoded=m02_q12(encode_input,state==ENC_ROT?10:9);
  append_code=check_fk?encoded[11:0]:cache_q[12*element+:12];
  appended={12'b0,reservoir}|({512'b0,append_code}<<fill);
  cache_write=0;cache_write_addr=0;cache_write_data=0;
  if(state==LOAD_STORE)begin
   cache_write=1;cache_write_addr={block_id,2'b0}+subword;
   cache_write_data=job_rx[128*subword+:128];
  end else if(state==STATIC_CACHE0||state==STATIC_CACHE1)begin
   cache_write=1;cache_write_addr=state==STATIC_CACHE0?7'd90:7'd91;
   cache_write_data=state==STATIC_CACHE0?job_rx[191:64]:job_rx[319:192];
  end else if(state==ENC_ROT&&element==8)begin
   cache_write=1;cache_write_addr=7'd32+joint_id;
   cache_write_data={20'b0,encoded[11:0],pack_buffer[95:0]};
  end
 end
 skegs_sram #(.WIDTH(128),.DEPTH(128),.AW(7),.PW(64),.PD(128),.PA(7)) cache_sram(
 .clk(clk),.re(cache_read),.ra(cache_word),.q(cache_q),.we(cache_write),.wa(cache_write_addr),.d(cache_write_data));
 // Launch a single bounded memory operation; each completion includes M10 ACK.
 task io;
  input wr;input [15:0] ob;input [63:0] addr;input [9:0] n;
  input [511:0] d;input [5:0] next_state;
  begin job_write<=wr;job_object<=ob;job_address<=addr;job_bits<=n;job_data<=d;io_return<=next_state;state<=SEND;end
 endtask
 task cached_half;
  input [31:0] idx;input [5:0] next_state;
  begin cache_word<=idx>>3;cache_lane<=idx[2:0];cache_return<=next_state;state<=CREAD;end
 endtask
 task cached_word;
  input [6:0] idx;input [5:0] next_state;
  begin cache_word<=idx;cache_lane<=0;cache_return<=next_state;state<=CREAD;end
 endtask
 always @(posedge clk)begin
  if(!rst_n)begin
   state<=IDLE;flushing<=0;flush_ack<=0;cycles<=0;overflow_count<=0;failure<=0;joint_id<=0;bones_owned<=0;bones_owner_tag<=0;
  end else begin
   if(bones_owned&&bones_release_valid&&bones_release_tag==bones_owner_tag)bones_owned<=0;
   if(state!=IDLE)cycles<=cycles+1'b1;
   if(flush_valid)flushing<=1;
   if(stop)begin
    // An already advertised request is drained by memory; no new job is issued.
    if(!mem_busy)begin state<=IDLE;flush_ack<=1;bones_owned<=0;end
    if(flush_ack&&!flush_valid)begin flushing<=0;flush_ack<=0;end
   end else case(state)
    IDLE:if(cqv&&!bones_owned)begin
     epoch<=cqp[175:144];local_id<=cqp[79:48];source_id<=cqp[143:80];task_id<=cqp[207:176];pose_base<=cqp[345:282];
     failure<=0;joint_id<=0;block_id<=0;cycles<=0;command_count<=cqp[377:346];
     if(cqp[377:346]==0)state<=REPORT;
     else if(cqp[377:346]!=55)begin failure<=1;state<=REPORT;end
     else if(cqp[7:0]>2||cqp[15:8]!=0)begin failure<=2;state<=REPORT;end
     else if(cqp[345:282]>64'hfffffffffffffe9d)begin failure<=7;state<=REPORT;end
     else io(0,16'd1,cqp[345:282],10'd512,512'b0,LOAD_GOT);
    end
    SEND:state<=IO_WAIT;
    IO_WAIT:if(mem_done)begin
     if(!job_write)job_rx<=mem_result;
     if(mem_status!=0)begin failure<=mem_status;state<=REPORT;end
     else state<=io_return;
    end
    LOAD_GOT:begin
     subword<=0;state<=LOAD_STORE;
     for(i=0;i<32;i=i+1)if(16*i<job_bits&&job_rx[16*i+10+:5]==31)begin failure<=3;state<=REPORT;end
    end
    LOAD_STORE:if(subword==(block_id==5?2:3))begin
     io(1,16'd1,POSE_CHECK_BASE+{55'b0,block_id,6'b0},job_bits,job_rx,LOAD_NEXT);
    end else subword<=subword+1'b1;
    LOAD_NEXT:if(block_id==5)begin raw_index<=0;state<=RAW_BEGIN;end
     else begin block_id<=block_id+1'b1;io(0,16'd1,pose_base+({55'b0,block_id,6'b0})+64'd64,block_id==4?10'd272:10'd512,0,LOAD_GOT);end
    RAW_BEGIN:cached_half(32'd3+raw_index,RAW_POSE);
    RAW_POSE:begin
     job_rx<=raw_next;
     if(raw_index==31||raw_index==62)
      io(1,16'd1,POSE_CHECK_BASE+64'd354+(raw_index==62?64'd64:64'd0),raw_index==62?10'd496:10'd512,raw_next,RAW_VIEW);
     else begin raw_index<=raw_index+1'b1;state<=RAW_BEGIN;end
    end
    RAW_VIEW:if(raw_index==62)state<=STATIC_START;
     else begin raw_index<=raw_index+1'b1;job_rx<=0;state<=RAW_BEGIN;end
    CREAD:state<=CGET;
    CGET:begin cache_value<=cache_q[16*cache_lane+:16];state<=cache_return;end
    STATIC_START:io(0,16'd17,SKELETON_BASE+({58'b0,joint_id}<<5)+({58'b0,joint_id}<<3),10'd320,0,STATIC_GOT);
    STATIC_GOT:begin
     parent_id<=job_rx[7:0];
     for(i=0;i<3;i=i+1)joint_pos[32*i+:32]<=m02_half(job_rx[16+16*i+:16]);
     state<=STATIC_CACHE0;
     if((joint_id==0&&job_rx[7:0]!=255)||(joint_id!=0&&job_rx[7:0]>=joint_id))begin failure<=1;state<=REPORT;end
     if(job_rx[15:8]!=0)begin failure<=2;state<=REPORT;end
     for(i=1;i<20;i=i+1)if(job_rx[16*i+10+:5]==31)begin failure<=3;state<=REPORT;end
    end
    STATIC_CACHE0:state<=STATIC_CACHE1;
    STATIC_CACHE1:if(joint_id==0)begin parent_pos<=0;axis_index<=0;cached_half(0,AXIS_STORE);end
     else io(0,16'd17,SKELETON_BASE+({56'b0,parent_id}<<5)+({56'b0,parent_id}<<3),10'd64,0,PARENT_GOT);
    PARENT_GOT:begin
     for(i=0;i<3;i=i+1)parent_pos[32*i+:32]<=m02_half(job_rx[16+16*i+:16]);
     axis_index<=0;cached_half(joint_id*3,AXIS_STORE);
    end
    AXIS_STORE:begin
     axis[32*axis_index+:32]<=m02_half(cache_value);
     if(axis_index==2)state<=ROT_START;
     else begin axis_index<=axis_index+1'b1;cached_half(joint_id*3+axis_index+1,AXIS_STORE);end
    end
    ROT_START:state<=ROT_WAIT;
    ROT_WAIT:if(rot_done)begin
     if(rot_error)begin failure<=3;state<=REPORT;end
     else begin
      for(i=0;i<16;i=i+1)matrix_b[32*i+:32]<=i==15?32'h3f800000:0;
      for(i=0;i<9;i=i+1)matrix_b[32*((i/3)*4+i%3)+:32]<=rotation[32*i+:32];
      for(i=0;i<3;i=i+1)matrix_b[32*(4*i+3)+:32]<=translation[32*i+:32];
      element<=0;pack_buffer<=0;state<=ENC_ROT;
     end
    end
    ENC_ROT:begin
     pack_buffer[12*element+:12]<=encoded[11:0];
     if(encoded[12])begin failure<=1;overflow_count<=overflow_count+1'b1;state<=REPORT;end
     else if(element==8)state<=ROT_SAVED;else element<=element+1'b1;
    end
    ROT_SAVED:begin
     mat_phase<=0;
     if(joint_id==0)begin
      for(i=0;i<16;i=i+1)matrix_a[32*i+:32]<=(i%5==0)?32'h3f800000:0;
      state<=MAT_START;
     end else io(0,16'd18,FK_WORK_BASE+({56'b0,parent_id}<<6),10'd512,0,PARENT_FK);
    end
    PARENT_FK:begin matrix_a<=job_rx;state<=MAT_START;end
    MAT_START:state<=MAT_WAIT;
    MAT_WAIT:if(mat_done)begin
     if(mat_error)begin failure<=3;state<=REPORT;end
     else if(mat_phase==0)io(1,16'd18,FK_WORK_BASE+({58'b0,joint_id}<<6),10'd512,mat_result,FK_SAVED);
     else if(mat_phase==1)state<=ROOT_BEGIN;
     else begin element<=0;pack_buffer<=0;state<=ENC_WORLD;end
    end
    FK_SAVED:begin matrix_a<=mat_result;cached_word(7'd90,INV0);end
    INV0:begin
     for(i=0;i<8;i=i+1)matrix_b[32*i+:32]<=m02_half(cache_q[16*i+:16]);
     cached_word(7'd91,INV1);
    end
    INV1:begin
     for(i=0;i<8;i=i+1)matrix_b[256+32*i+:32]<=m02_half(cache_q[16*i+:16]);
     mat_phase<=1;state<=MAT_START;
    end
    ROOT_BEGIN:begin
     matrix_b<=mat_result;
     for(i=0;i<16;i=i+1)matrix_a[32*i+:32]<=i==15?32'h3f800000:0;
     element<=0;state<=ROOT_FETCH;
    end
    ROOT_FETCH:cached_half(32'd165+element,ROOT_VALUE);
    ROOT_VALUE:begin
     if(element<9)matrix_a[32*((element/3)*4+element%3)+:32]<=m02_half(cache_value);
     else matrix_a[32*(4*(element-9)+3)+:32]<=m02_half(cache_value);
     if(element==11)begin mat_phase<=2;state<=MAT_START;end
     else begin element<=element+1'b1;state<=ROOT_FETCH;end
    end
    ENC_WORLD:begin
     pack_buffer[12*element+:12]<=encoded[11:0];
     if(encoded[12])begin failure<=1;overflow_count<=overflow_count+1'b1;state<=REPORT;end
     else if(element==15)io(1,16'd5,BONES_BASE+({58'b0,joint_id}<<4)+({58'b0,joint_id}<<3),10'd192,
      {320'b0,encoded[11:0],pack_buffer[179:0]},NEXT_JOINT);
     else element<=element+1'b1;
    end
    NEXT_JOINT:if(joint_id==54)state<=CHECK_BEGIN;
     else begin joint_id<=joint_id+1'b1;state<=STATIC_START;end
    CHECK_BEGIN:begin
     joint_id<=0;element<=0;reservoir<=0;fill<=0;check_bytes<=0;check_fk<=0;
     cached_word(7'd32,CHECK_ROT);
    end
    CHECK_ROT:begin element<=0;state<=APPEND;end
    CHECK_FK_GOT:begin element<=0;state<=APPEND;end
    APPEND:begin
     if(check_fk&&encoded[12])begin failure<=1;overflow_count<=overflow_count+1'b1;state<=REPORT;end
     else if(fill+12>=512)begin
      reservoir<={500'b0,appended[523:512]};fill<=fill+10'd12-10'd512;
      io(1,16'd5,BONES_BASE+64'd1320+check_bytes,10'd512,appended[511:0],APPEND_NEXT);
      check_bytes<=check_bytes+64;
     end else begin reservoir<=appended[511:0];fill<=fill+10'd12;state<=APPEND_NEXT;end
    end
    APPEND_NEXT:if(element==(check_fk?15:8))begin
     element<=0;
     if(joint_id==54&&!check_fk)begin
      joint_id<=0;check_fk<=1;io(0,16'd18,FK_WORK_BASE,10'd512,0,CHECK_FK_GOT);
     end else if(joint_id==54)state<=TAIL;
     else begin
      joint_id<=joint_id+1'b1;
      if(check_fk)io(0,16'd18,FK_WORK_BASE+({58'b0,joint_id}<<6)+64'd64,10'd512,0,CHECK_FK_GOT);
      else cached_word(7'd33+joint_id,CHECK_ROT);
     end
    end else begin element<=element+1'b1;state<=APPEND;end
    TAIL:if(fill!=0)io(1,16'd5,BONES_BASE+64'd1320+check_bytes,fill,reservoir,REPORT);else state<=REPORT;
    REPORT:if(eqready)begin state<=IDLE;
     if(failure==0&&command_count!=0)begin bones_owned<=1;bones_owner_tag<={task_id,local_id,epoch};end
    end
    default:begin failure<=2;state<=REPORT;end
   endcase
  end
 end
endmodule

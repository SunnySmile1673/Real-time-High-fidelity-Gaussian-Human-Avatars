// Fixed V7 T3_Q500 production module; see external release documentation.
module m08_sort(
 input clk,input rst_n,input flush_valid,input [31:0] flush_epoch,output reg flush_ack,
 input i0708_valid,output i0708_ready,input [231:0] i0708_payload,
 output i0810r_valid,input i0810r_ready,output [255:0] i0810r_payload,
 input i1008d_valid,output i1008d_ready,input [321:0] i1008d_payload,
 output i0810a_valid,input i0810a_ready,output [255:0] i0810a_payload,
 output i0810w_valid,input i0810w_ready,output [321:0] i0810w_payload,
 input i1008e_valid,output i1008e_ready,input [231:0] i1008e_payload,
 output i0809_valid,input i0809_ready,output [231:0] i0809_payload,
 output reg [63:0] cycles,output [63:0] read_bytes,write_bytes,
 output [31:0] transactions,output reg [31:0] tiles_accepted,
 output reg [31:0] compare_count0,compare_count1);
 localparam [5:0] WAIT=0,DESC=1,CAP=2,OVERLAP=3,OFF_ZERO=4,CHECK_COUNT=5,CHECK_OFFSET=6,
  BUILD=7,BUILD_KEY=8,BUILD_NEXT=9,PR_INIT=10,PR_ROUND=11,PR_FENCE=12,
  COMPACT=13,COMPACT_WRITE=14,COMPACT_NEXT=15,DISPATCH=16,GET_ID=17,GET_COUNT=18,GET_OFFSET=19,
  PUB_DESC=20,PUB_EVENT=21,FINAL=22,FINAL_WAIT=23,FAIL_DRAIN=24,FAIL_EVENT=25,FAIL_WAIT=26,
  IO_REQ=30,IO_WAIT=31,CACHE_ID=32,CACHE_COUNT=33,CACHE_OFFSET=34;
 reg [5:0] state,after_io;
 reg [31:0] epoch,local_id,task_id,nt,nref,ng;
 reg [63:0] task_ref;reg [7:0] failure;reg cancelled,flush_seen,flush_returned;
 reg [31:0] killed_epoch;reg killed_valid;
 wire stop=failure!=0||cancelled;
 wire cmd_valid,cmd_ready,cmd_space;wire [231:0] cmd_data;wire [3:0] cmd_used;
 wire event_space,event_valid;reg event_push;reg [231:0] event_data;wire [3:0] event_used;
 reg context_clear;reg [15:0] ctx_start,ctx_release,busy;
 wire [15:0] ctx_idle,ctx_done,cmp_valid,cmp_ready,cmp_result;
 wire [127:0] ctx_error;wire [1023:0] ctx_final,cmp_a,cmp_b;
 wire [511:0] cmp_seq;wire [16:0] req_valid,req_ready,req_write,rvalid,rready,wvalid,wready,io_done;
 wire [1087:0] req_addr;wire [2175:0] wdata;wire [543:0] req_bytes;wire [271:0] req_obj;
 wire [127:0] rdata;wire [7:0] io_status;wire mem_idle,memory_core_idle;
 wire read_stream_valid,read_stream_ready,write_stream_valid,write_stream_ready;
 wire [321:0] read_stream_payload,write_stream_payload;
 wire [4:0] read_stream_used,write_stream_used;
 assign mem_idle=memory_core_idle&&read_stream_used==0&&write_stream_used==0;
 reg job_once;reg [63:0] job_src,job_dst;reg [31:0] job_count,job_width;reg [15:0] job_tile;
 reg [31:0] job_offset;
 reg [31:0] ranks[0:15],counts[0:15];reg [15:0] tiles[0:15];
 reg [63:0] bases[0:8],caps[0:8],needs[0:8];
 reg [3:0] cap_i,cap_j;reg [64:0] range_end;
 reg [31:0] index,previous_offset,current_count,next_pair,priority_width,rank_next;
 reg [63:0] priority_src,priority_dst;
 reg [15:0] dispatch_tile;reg [3:0] dispatch_ctx,publish_ctx;
 reg ctrl_valid,ctrl_write;reg [63:0] ctrl_addr;reg [31:0] ctrl_bytes;reg [15:0] ctrl_obj;
 reg [4095:0] ctrl_buf;reg [5:0] ctrl_ri,ctrl_wi;
 reg [2047:0] count_cache,offset_cache;reg [1023:0] priority_cache;
 reg count_valid,offset_valid,priority_valid;reg [31:0] count_tag,offset_tag,priority_tag;
 reg [6:0] block_len,block_pos;
 wire [31:0] check_c=count_cache[block_pos*32+:32],check_o=ctrl_buf[block_pos*32+:32];
 wire [31:0] dispatch_offset=offset_cache[dispatch_tile[5:0]*32+:32];
 wire [31:0] round_chunk=priority_width<32?32'd64:(priority_width<<1);
 wire [31:0] remaining_tiles=nt-index,next_remaining_tiles=nt-index-block_len;
 integer i,free_ctx,pub_ctx;
 reg [2:0] rr0,rr1;integer k,c0,c1,scan;
 wire cv0,cr0,cv1,cr1;wire [131:0] tag0,tag1;
 wire lt0,eq0,gt0,lt1,eq1,gt1;
 assign cmd_ready=state==WAIT&&!flush_valid;
 assign i0708_ready=cmd_space&&!flush_valid;
 m08_fifo commands(.clk(clk),.rst_n(rst_n),.clear(1'b0),
  .in_valid(i0708_valid&&!flush_valid),.in_ready(cmd_space),.in_data(i0708_payload),
  .out_valid(cmd_valid),.out_ready(cmd_ready),.out_data(cmd_data),.occupancy(cmd_used));
 m08_fifo events(.clk(clk),.rst_n(rst_n),.clear(1'b0),
  .in_valid(event_push),.in_ready(event_space),.in_data(event_data),
  .out_valid(i0809_valid),.out_ready(i0809_ready),.out_data(i0809_payload),.occupancy(event_used));
 assign req_valid[16]=ctrl_valid&&!stop;
 assign req_write[16]=ctrl_write;assign req_addr[16*64+:64]=ctrl_addr;
 assign req_bytes[16*32+:32]=ctrl_bytes;assign req_obj[16*16+:16]=ctrl_obj;
 assign rready[16]=1'b1;assign wvalid[16]=1'b1;
 assign wdata[16*128+:128]=ctrl_buf[ctrl_wi*128+:128];
 // Data-stream queues hold sixteen complete tagged beats. Occupancy-based
 // ready has no combinational path from one external consumer to another.
 m08_fifo #(.WIDTH(322),.DEPTH(16),.AW(4)) read_stream_queue(
  .clk(clk),.rst_n(rst_n),.clear(1'b0),.in_valid(i1008d_valid),.in_ready(i1008d_ready),.in_data(i1008d_payload),
  .out_valid(read_stream_valid),.out_ready(read_stream_ready),.out_data(read_stream_payload),.occupancy(read_stream_used));
 m08_fifo #(.WIDTH(322),.DEPTH(16),.AW(4)) write_stream_queue(
  .clk(clk),.rst_n(rst_n),.clear(1'b0),.in_valid(write_stream_valid),.in_ready(write_stream_ready),.in_data(write_stream_payload),
  .out_valid(i0810w_valid),.out_ready(i0810w_ready),.out_data(i0810w_payload),.occupancy(write_stream_used));
 m08_memory memory_port(.clk(clk),.rst_n(rst_n),.stop(stop),.read_pending(read_stream_valid||i1008d_valid),.epoch(epoch),.local_id(local_id),.task_id(task_id),
  .c_valid(req_valid),.c_ready(req_ready),.c_write(req_write),.c_addr(req_addr),.c_bytes(req_bytes),.c_object(req_obj),
  .c_rvalid(rvalid),.c_rready(rready),.c_rdata(rdata),.c_wvalid(wvalid),.c_wready(wready),.c_wdata(wdata),
  .c_done(io_done),.c_status(io_status),.idle(memory_core_idle),
  .i0810r_valid(i0810r_valid),.i0810r_ready(i0810r_ready),.i0810r_payload(i0810r_payload),
  .i1008d_valid(read_stream_valid),.i1008d_ready(read_stream_ready),.i1008d_payload(read_stream_payload),
  .i0810a_valid(i0810a_valid),.i0810a_ready(i0810a_ready),.i0810a_payload(i0810a_payload),
  .i0810w_valid(write_stream_valid),.i0810w_ready(write_stream_ready),.i0810w_payload(write_stream_payload),
  .i1008e_valid(i1008e_valid),.i1008e_ready(i1008e_ready),.i1008e_payload(i1008e_payload),
  .read_bytes(read_bytes),.write_bytes(write_bytes),.transactions(transactions));
 genvar g;
 generate for(g=0;g<16;g=g+1)begin:contexts
  wire left_result;wire [31:0] result_sequence;
  assign left_result=(g%2)==0?(lt0||eq0):(lt1||eq1);
  assign result_sequence=(g%2)==0?tag0[31:0]:tag1[31:0];
  assign cmp_ready[g]=(g%2)==0?(c0==g&&cr0):(c1==g&&cr1);
  assign cmp_result[g]=(g%2)==0?(cv0&&tag0[35:32]==g):(cv1&&tag1[35:32]==g);
  m08_context #(.ID(g)) engine(.clk(clk),.rst_n(rst_n),.clear(context_clear),.stop(stop),
   .start(ctx_start[g]),.release_ctx(ctx_release[g]),.pair_only(job_once),
   .source_base(job_src),.dest_base(job_dst),.item_count(job_count),.run_width(job_width),
   .tile(job_tile),.n_gaussian(ng),.idle(ctx_idle[g]),.done(ctx_done[g]),.error(ctx_error[g*8+:8]),.final_base(ctx_final[g*64+:64]),
   .descriptor_base(bases[7]),.tile_offset(job_offset),.epoch(epoch),.local_id(local_id),.task_id(task_id),
   .req_valid(req_valid[g]),.req_ready(req_ready[g]),.req_write(req_write[g]),.req_addr(req_addr[g*64+:64]),
   .req_bytes(req_bytes[g*32+:32]),.req_object(req_obj[g*16+:16]),
   .rd_valid(rvalid[g]),.rd_ready(rready[g]),.rd_data(rdata),
   .wr_valid(wvalid[g]),.wr_ready(wready[g]),.wr_data(wdata[g*128+:128]),.io_done(io_done[g]),.io_status(io_status),
   .cmp_valid(cmp_valid[g]),.cmp_ready(cmp_ready[g]),.cmp_a(cmp_a[g*64+:64]),.cmp_b(cmp_b[g*64+:64]),
   .cmp_seq(cmp_seq[g*32+:32]),.cmp_result(cmp_result[g]),.cmp_left(left_result),.result_seq(result_sequence));
 end endgenerate
 always @*begin
  c0=-1;c1=-1;
  for(k=0;k<8;k=k+1)begin
   scan=((rr0+k)&7)*2;if(c0<0&&cmp_valid[scan])c0=scan;
   scan=((rr1+k)&7)*2+1;if(c1<0&&cmp_valid[scan])c1=scan;
  end
  free_ctx=-1;pub_ctx=-1;
  for(i=0;i<16;i=i+1)begin
   if(free_ctx<0&&!busy[i]&&ctx_idle[i])free_ctx=i;
   if(busy[i]&&ctx_done[i])begin
    if(pub_ctx<0)pub_ctx=i;
    else if(ranks[i]<ranks[pub_ctx]||(ranks[i]==ranks[pub_ctx]&&tiles[i]<tiles[pub_ctx]))pub_ctx=i;
   end
  end
  range_end={1'b0,bases[cap_i]}+{1'b0,caps[cap_i]};
 end
 m08_compare lane0(.clk(clk),.rst_n(rst_n),.clear(context_clear),.in_valid(c0>=0&&!stop),.in_ready(cr0),
  .key_a(c0>=0?cmp_a[c0*64+:64]:64'b0),.key_b(c0>=0?cmp_b[c0*64+:64]:64'b0),
  .in_tag({epoch,local_id,task_id,c0[3:0],(c0>=0?cmp_seq[c0*32+:32]:32'b0)}),
  .out_valid(cv0),.out_ready(1'b1),.out_tag(tag0),.lt(lt0),.eq(eq0),.gt(gt0));
 m08_compare lane1(.clk(clk),.rst_n(rst_n),.clear(context_clear),.in_valid(c1>=0&&!stop),.in_ready(cr1),
  .key_a(c1>=0?cmp_a[c1*64+:64]:64'b0),.key_b(c1>=0?cmp_b[c1*64+:64]:64'b0),
  .in_tag({epoch,local_id,task_id,c1[3:0],(c1>=0?cmp_seq[c1*32+:32]:32'b0)}),
  .out_valid(cv1),.out_ready(1'b1),.out_tag(tag1),.lt(lt1),.eq(eq1),.gt(gt1));
 task read_object;
  input [63:0] address;input [31:0] bytes;input [15:0] object_id;input [5:0] return_to;
  begin ctrl_addr<=address;ctrl_bytes<=bytes;ctrl_obj<=object_id;ctrl_write<=0;
   ctrl_valid<=1;ctrl_ri<=0;ctrl_wi<=0;after_io<=return_to;state<=IO_REQ;end
 endtask
 task write_object;
  input [63:0] address;input [31:0] bytes;input [15:0] object_id;input [5:0] return_to;
  begin ctrl_addr<=address;ctrl_bytes<=bytes;ctrl_obj<=object_id;ctrl_write<=1;
   ctrl_valid<=1;ctrl_ri<=0;ctrl_wi<=0;after_io<=return_to;state<=IO_REQ;end
 endtask
 task fail_task;
  input [7:0] code;
  begin failure<=code;ctrl_valid<=0;state<=FAIL_DRAIN;end
 endtask
 always @(posedge clk)begin
  if(!rst_n)begin
   state<=WAIT;failure<=0;cancelled<=0;flush_seen<=0;flush_returned<=0;flush_ack<=0;killed_valid<=0;
   ctrl_valid<=0;event_push<=0;context_clear<=1;ctx_start<=0;ctx_release<=0;busy<=0;
   rr0<=0;rr1<=0;cycles<=0;tiles_accepted<=0;compare_count0<=0;compare_count1<=0;
   cap_i<=0;cap_j<=0;epoch<=0;local_id<=0;task_id<=0;
  end else begin
   flush_ack<=0;context_clear<=0;ctx_start<=0;ctx_release<=0;event_push<=0;
   if(!flush_valid)flush_seen<=0;
   if(state!=WAIT)cycles<=cycles+1'b1;
   if(c0>=0&&cr0&&!stop)begin rr0<=c0[3:1]+3'd1;compare_count0<=compare_count0+1'b1;end
   if(c1>=0&&cr1&&!stop)begin rr1<=c1[3:1]+3'd1;compare_count1<=compare_count1+1'b1;end
   if(i0809_valid&&i0809_ready&&i0809_payload[127:96]==17&&i0809_payload[135:128]==0)
    tiles_accepted<=tiles_accepted+1'b1;
   if(rvalid[16])begin ctrl_buf[ctrl_ri*128+:128]<=rdata;ctrl_ri<=ctrl_ri+1'b1;end
   if(wready[16])ctrl_wi<=ctrl_wi+1'b1;
   case(state)
    WAIT:if(cmd_valid&&!flush_valid)begin
     epoch<=cmd_data[31:0];local_id<=cmd_data[63:32];task_id<=cmd_data[95:64];
     task_ref<=cmd_data[231:168];nref<=cmd_data[167:136];tiles_accepted<=0;
     cycles<=0;failure<=0;cancelled<=0;busy<=0;context_clear<=1;
     count_valid<=0;offset_valid<=0;priority_valid<=0;
     // Epochs are monotonic generations; wrap requires the contract's cold reset.
     // Retaining a cancellation watermark also rejects older queued commands
     // after multiple flush broadcasts, without resurrecting an old frame.
     if(killed_valid&&cmd_data[31:0]<=killed_epoch)begin failure<=6;state<=FAIL_DRAIN;end
     else if(cmd_data[135:128]!=0)begin failure<=cmd_data[135:128];state<=FAIL_DRAIN;end
     else if(cmd_data[127:96]!=9||cmd_data[171:168]!=0)begin failure<=2;state<=FAIL_DRAIN;end
     else if(cmd_data[231:168]>64'hffffffffffffff3f)begin failure<=7;state<=FAIL_DRAIN;end
     else read_object(cmd_data[231:168],192,9,DESC);
    end
    IO_REQ:if(req_ready[16])begin ctrl_valid<=0;state<=IO_WAIT;end
    IO_WAIT:if(io_done[16])state<=after_io;
    DESC:begin
     if(ctrl_buf[95:0]!={task_id,local_id,epoch}||ctrl_buf[159:128]!=nref||ctrl_buf[1535:1344]!=0||ctrl_buf[1343:1280]!=0)
      fail_task(2);
     else if(ctrl_buf[127:96]>16384||ctrl_buf[191:160]>262144)fail_task(1);
     else begin
      nt<=ctrl_buf[127:96];ng<=ctrl_buf[191:160];
      for(i=0;i<8;i=i+1)begin bases[i]<=ctrl_buf[192+i*128+:64];caps[i]<=ctrl_buf[256+i*128+:64];end
      bases[8]<=task_ref;caps[8]<=192;needs[8]<=192;
      needs[0]<={32'b0,ctrl_buf[127:96]}<<2;needs[1]<=({32'b0,ctrl_buf[127:96]}+1)<<2;
      needs[2]<={32'b0,nref}<<3;needs[3]<={32'b0,nref}<<3;
      needs[4]<={32'b0,ctrl_buf[127:96]}<<3;needs[5]<={32'b0,ctrl_buf[127:96]}<<3;
      needs[6]<={32'b0,ctrl_buf[127:96]}<<1;needs[7]<={32'b0,ctrl_buf[127:96]}<<5;
      cap_i<=0;state<=CAP;
     end
    end
    CAP:begin
     if(caps[cap_i]<needs[cap_i])fail_task(4);
     else if(range_end[64])fail_task(7);
     else if((cap_i<2&&bases[cap_i][1:0]!=0)||(cap_i>=2&&cap_i<=5&&bases[cap_i][2:0]!=0)||
       (cap_i==6&&bases[cap_i][0])||(cap_i==7&&bases[cap_i][4:0]!=0)||(cap_i==8&&bases[cap_i][3:0]!=0))fail_task(1);
     else if(cap_i==8)begin cap_i<=0;cap_j<=1;state<=OVERLAP;end
     else cap_i<=cap_i+1'b1;
    end
    OVERLAP:begin
     if(caps[cap_i]!=0&&caps[cap_j]!=0&&bases[cap_i]<bases[cap_j]+caps[cap_j]&&bases[cap_j]<bases[cap_i]+caps[cap_i])fail_task(1);
     else if(cap_j==8)begin
      if(cap_i==7)read_object(bases[1],4,10,OFF_ZERO);
      else begin cap_i<=cap_i+1'b1;cap_j<=cap_i+4'd2;end
     end else cap_j<=cap_j+1'b1;
    end
    OFF_ZERO:begin
     index<=0;previous_offset<=0;
     if(ctrl_buf[31:0]!=0)fail_task(2);
     else if(nt==0)begin if(nref!=0)fail_task(2);else state<=FINAL;end
     else begin block_len<=nt>64?7'd64:nt[6:0];block_pos<=0;
      read_object(bases[0],nt>64?32'd256:(nt<<2),10,CHECK_COUNT);end
    end
    CHECK_COUNT:begin
     count_cache<=ctrl_buf[2047:0];
     read_object(bases[1]+(({32'b0,index}+1)<<2),{25'b0,block_len}<<2,10,CHECK_OFFSET);
    end
    CHECK_OFFSET:begin
     if({1'b0,previous_offset}+{1'b0,check_c}>33'hffffffff)fail_task(7);
     else if(check_o!=previous_offset+check_c||check_o>nref)fail_task(2);
     else if(index+block_pos+1==nt)begin
      if(check_o!=nref)fail_task(2);else begin index<=0;state<=BUILD;end
     end else if(block_pos+1==block_len)begin
      previous_offset<=check_o;index<=index+block_len;block_pos<=0;
      block_len<=next_remaining_tiles>64?7'd64:next_remaining_tiles[6:0];
      read_object(bases[0]+(({32'b0,index}+block_len)<<2),nt-index-block_len>64?32'd256:((nt-index-block_len)<<2),10,CHECK_COUNT);
     end else begin previous_offset<=check_o;block_pos<=block_pos+1'b1;end
    end
    BUILD:begin
     block_len<=remaining_tiles>64?7'd64:remaining_tiles[6:0];block_pos<=remaining_tiles>64?7'd63:remaining_tiles[6:0]-7'd1;
     read_object(bases[0]+({32'b0,index}<<2),nt-index>64?32'd256:((nt-index)<<2),10,BUILD_KEY);
    end
    BUILD_KEY:begin
     ctrl_buf[block_pos*64+:64]<={(~ctrl_buf[block_pos*32+:32]),(index+block_pos)};
     if(block_pos==0)write_object(bases[4]+({32'b0,index}<<3),{25'b0,block_len}<<3,15,BUILD_NEXT);
     else block_pos<=block_pos-1'b1;
    end
    BUILD_NEXT:if(index+block_len==nt)state<=PR_INIT;else begin index<=index+block_len;state<=BUILD;end
    PR_INIT:begin
     priority_src<=bases[4];priority_dst<=bases[5];priority_width<=1;next_pair<=0;
     if(nt<=1)begin index<=0;state<=COMPACT;end else state<=PR_ROUND;
    end
    PR_ROUND:begin
     for(i=0;i<16;i=i+1)if(busy[i]&&ctx_done[i])begin busy[i]<=0;ctx_release[i]<=1;end
     if(next_pair<nt&&free_ctx>=0)begin
      job_once<=1;job_src<=priority_src+({32'b0,next_pair}<<3);job_dst<=priority_dst+({32'b0,next_pair}<<3);
      job_count<=nt-next_pair<round_chunk?nt-next_pair:round_chunk;
      job_width<=priority_width;job_tile<=0;ctx_start[free_ctx]<=1;busy[free_ctx]<=1;
      ranks[free_ctx]<=next_pair;tiles[free_ctx]<=0;next_pair<=next_pair+round_chunk;
     end
     if(next_pair>=nt&&busy==0)state<=PR_FENCE;
    end
    PR_FENCE:begin
     priority_src<=priority_dst;priority_dst<=priority_src;
     if((priority_width<<1)>=nt)begin index<=0;state<=COMPACT;end
     else begin priority_width<=priority_width<<1;next_pair<=0;state<=PR_ROUND;end
    end
    COMPACT:begin
     block_len<=remaining_tiles>64?7'd64:remaining_tiles[6:0];block_pos<=0;
     read_object(priority_src+({32'b0,index}<<3),nt-index>64?32'd512:((nt-index)<<3),15,COMPACT_WRITE);
    end
    COMPACT_WRITE:begin
     ctrl_buf[block_pos*16+:16]<=ctrl_buf[block_pos*64+:16];
     if(block_pos+1==block_len)write_object(bases[6]+({32'b0,index}<<1),{25'b0,block_len}<<1,15,COMPACT_NEXT);
     else block_pos<=block_pos+1'b1;
    end
    COMPACT_NEXT:if(index+block_len==nt)begin rank_next<=0;state<=DISPATCH;end
     else begin index<=index+block_len;state<=COMPACT;end
    DISPATCH:begin
     if(pub_ctx>=0)begin publish_ctx<=pub_ctx[3:0];state<=PUB_EVENT;end
     else if(rank_next<nt&&free_ctx>=0)begin
      dispatch_ctx<=free_ctx[3:0];
      if(priority_valid&&priority_tag=={rank_next[31:6],6'b0})state<=GET_ID;
      else begin priority_tag<={rank_next[31:6],6'b0};
       read_object(bases[6]+({32'b0,rank_next[31:6],6'b0}<<1),
        nt-{rank_next[31:6],6'b0}>64?32'd128:((nt-{rank_next[31:6],6'b0})<<1),15,CACHE_ID);end
     end else if(rank_next==nt&&busy==0)state<=FINAL;
    end
    GET_ID:begin
     dispatch_tile<=priority_cache[rank_next[5:0]*16+:16];state<=CACHE_COUNT;
    end
    CACHE_ID:begin priority_cache<=ctrl_buf[1023:0];priority_valid<=1;state<=GET_ID;end
    CACHE_COUNT:begin
     if(dispatch_tile>=nt)fail_task(2);
     else if(count_valid&&count_tag=={16'b0,dispatch_tile[15:6],6'b0})state<=GET_COUNT;
     else begin count_tag<={16'b0,dispatch_tile[15:6],6'b0};count_valid<=1;
      read_object(bases[0]+({48'b0,dispatch_tile[15:6],6'b0}<<2),
       nt-{16'b0,dispatch_tile[15:6],6'b0}>64?32'd256:((nt-{16'b0,dispatch_tile[15:6],6'b0})<<2),10,GET_COUNT);
      count_valid<=0;end
    end
    GET_COUNT:begin
     if(!count_valid)begin count_cache<=ctrl_buf[2047:0];count_valid<=1;end
     current_count<=count_valid?count_cache[dispatch_tile[5:0]*32+:32]:ctrl_buf[dispatch_tile[5:0]*32+:32];
     if(offset_valid&&offset_tag=={16'b0,dispatch_tile[15:6],6'b0})state<=GET_OFFSET;
     else begin offset_tag<={16'b0,dispatch_tile[15:6],6'b0};
      read_object(bases[1]+({48'b0,dispatch_tile[15:6],6'b0}<<2),
       nt-{16'b0,dispatch_tile[15:6],6'b0}>64?32'd256:((nt-{16'b0,dispatch_tile[15:6],6'b0})<<2),10,CACHE_OFFSET);end
    end
    CACHE_OFFSET:begin offset_cache<=ctrl_buf[2047:0];offset_valid<=1;state<=GET_OFFSET;end
    GET_OFFSET:begin
     job_once<=0;job_src<=bases[2]+({32'b0,dispatch_offset}<<3);job_dst<=bases[3]+({32'b0,dispatch_offset}<<3);
     job_count<=current_count;job_width<=1;job_tile<=dispatch_tile;
     job_offset<=dispatch_offset;
     counts[dispatch_ctx]<=current_count;tiles[dispatch_ctx]<=dispatch_tile;
     ranks[dispatch_ctx]<=rank_next;rank_next<=rank_next+1;ctx_start[dispatch_ctx]<=1;busy[dispatch_ctx]<=1;state<=DISPATCH;
    end
    PUB_DESC:state<=PUB_EVENT; // Context DONE includes its descriptor write ACK.
    PUB_EVENT:if(event_space&&!event_push)begin
     event_data<={bases[7]+({48'b0,tiles[publish_ctx]}<<5),counts[publish_ctx],8'd0,32'd17,task_id,local_id,epoch};
     event_push<=1;ctx_release[publish_ctx]<=1;busy[publish_ctx]<=0;state<=DISPATCH;
    end
    FINAL:if(event_used==0&&!event_push)begin
     event_data<={bases[7],nref,8'd0,32'd9,task_id,local_id,epoch};event_push<=1;state<=FINAL_WAIT;
    end
    FINAL_WAIT:if(event_used==0&&!event_push)state<=WAIT;
    FAIL_DRAIN:if(mem_idle)begin
     context_clear<=1;busy<=0;ctrl_valid<=0;
     // M09 may itself be paused by the global flush. DMA drain acknowledgement
     // must not wait on its event ready. Old tagged events remain stable until
     // accepted; the consumer rejects that cancelled epoch. New tasks here
     // remain queued until the old error notification has been accepted.
     if(cancelled&&!flush_returned)begin flush_ack<=1;flush_returned<=1;end
     if(event_used==0&&!event_push)state<=FAIL_EVENT;
    end
    FAIL_EVENT:if(event_space&&!event_push)begin
     event_data<={task_ref,nref,failure,32'd9,task_id,local_id,epoch};event_push<=1;state<=FAIL_WAIT;
    end
    FAIL_WAIT:if(event_used==0&&!event_push)begin
     cancelled<=0;failure<=0;state<=WAIT;
    end
    default:state<=WAIT;
   endcase
   // Error overrides all commits scheduled in the same cycle.
   if(state!=WAIT&&state!=FAIL_DRAIN&&state!=FAIL_EVENT&&state!=FAIL_WAIT)begin
    if((|io_done)&&io_status!=0)begin fail_task(io_status);event_push<=0;end
    for(i=0;i<16;i=i+1)if(busy[i]&&ctx_done[i]&&ctx_error[i*8+:8]!=0)begin
     fail_task(ctx_error[i*8+:8]);event_push<=0;
    end
   end
   if(flush_valid&&!flush_seen)begin
    flush_seen<=1;
    if(!killed_valid||flush_epoch>killed_epoch)killed_epoch<=flush_epoch;
    killed_valid<=1;
    if(state==WAIT||epoch>flush_epoch)flush_ack<=1;
    else begin cancelled<=1;flush_returned<=0;failure<=6;ctrl_valid<=0;event_push<=0;state<=FAIL_DRAIN;end
   end
  end
 end
endmodule

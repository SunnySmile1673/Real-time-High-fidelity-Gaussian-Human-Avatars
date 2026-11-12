// Fixed V7 T3_Q500 production module; see external release documentation.
module m07_binning #(parameter MAX_TILES=12288,MAX_TILE_ROWS=256)(

 input wire clk,rst_n,flush_valid,input wire [31:0] flush_epoch,output reg flush_ack,

 input wire cfg_valid,output wire cfg_ready,input wire [447:0] cfg_payload,

 output wire i0701_valid,input wire i0701_ready,output wire [255:0] i0701_payload,

 input wire i0107_valid,output wire i0107_ready,input wire [321:0] i0107_payload,

 input wire i0107e_valid,output wire i0107e_ready,input wire [231:0] i0107e_payload,

 output wire i0710a_valid,input wire i0710a_ready,output wire [255:0] i0710a_payload,

 output wire i0710w_valid,input wire i0710w_ready,output wire [321:0] i0710w_payload,

 input wire i1007e_valid,output wire i1007e_ready,input wire [231:0] i1007e_payload,

 output wire i0708_valid,input wire i0708_ready,output wire [231:0] i0708_payload,

 output reg [63:0] cycles,output reg [31:0] references,output reg [31:0] protocol_errors

);

 function automatic [31:0] half_to_single(input [15:0] h);

  reg [7:0] e;

  begin

   e=0;

   if(h[14:10]==0)begin

    // Mutually exclusive leading-one decode replaces ten serial shift/subtract stages.

    casez(h[9:0])

     10'b1?????????:half_to_single={h[15],8'd112,h[8:0],14'b0};

     10'b01????????:half_to_single={h[15],8'd111,h[7:0],15'b0};

     10'b001???????:half_to_single={h[15],8'd110,h[6:0],16'b0};

     10'b0001??????:half_to_single={h[15],8'd109,h[5:0],17'b0};

     10'b00001?????:half_to_single={h[15],8'd108,h[4:0],18'b0};

     10'b000001????:half_to_single={h[15],8'd107,h[3:0],19'b0};

     10'b0000001???:half_to_single={h[15],8'd106,h[2:0],20'b0};

     10'b00000001??:half_to_single={h[15],8'd105,h[1:0],21'b0};

     10'b000000001?:half_to_single={h[15],8'd104,h[0],22'b0};

     10'b0000000001:half_to_single={h[15],8'd103,23'b0};

     default:half_to_single={h[15],31'b0};

    endcase

   end else if(h[14:10]==31)half_to_single={h[15],8'hff,h[9:0],13'b0};

   else begin e={3'b0,h[14:10]}+8'd112;half_to_single={h[15],e,h[9:0],13'b0};end

  end

 endfunction

 function automatic [255:0] request(input [31:0] e,l,t,x,input [7:0] op,input [15:0] ob,input [63:0] a,input [31:0] len);

  request={8'd7,len,a,ob,op,x,t,l,e};

 endfunction

 function automatic [321:0] beat(input [31:0] e,l,t,x,input [15:0] ob,input [7:0] nb,input [127:0] data);

  beat={data,8'b0,1'b1,1'b1,nb,32'b0,ob,x,t,l,e};

 endfunction

 localparam IDLE=0,ROWS=1,CLEAR=2,READ_REQ=3,INPUT=4,ENUM=5,PIPE_DRAIN=6,

  READ_FENCE=7,DUMP_READ=8,DUMP_VALUE=9,PREFIX_READ=10,PREFIX_VALUE=11,

  PREFIX_END=12,WRITE_FENCE=13,REPORT=14,ABORT=15;

 reg [4:0] state;

 reg [31:0] epoch,local_id,task_id,npoints,capacity;

 reg [63:0] screen_base,key_base,count_base,offset_base;

 reg [15:0] nx,ny;reg [31:0] ntile;

 reg [31:0] index,scan,total,prefix;

 reg [31:0] txn_seq,read_txn;reg read_pending,read_tail,read_done;

 reg scatter,scatter_done,flushing;reg [7:0] failure;

 wire stop=flushing||flush_valid;

 wire cqv,cqr,cqready;wire [447:0] cqp;

 assign cfg_ready=cqready&&!stop;

 m07_fifo #(.W(448),.DEPTH(8)) cq(.clk(clk),.rst_n(rst_n),.clear(stop),.in_valid(cfg_valid&&!stop),.in_ready(cqready),.in_data(cfg_payload),.out_valid(cqv),.out_ready(cqr),.out_data(cqp),.level());

 assign cqr=state==IDLE&&!stop;

 reg [13:0] row_lut[0:MAX_TILE_ROWS-1];reg [13:0] row_acc;

 // One 48 KiB logical 1R1W array, mapped to three 4096x32 banks by address.

 // Counts use banked 512x32 hard macros.

 wire [31:0] ram_q;

 reg [13:0] ram_addr,write_addr;reg ram_read,ram_write;reg [31:0] write_data;

 skegs_sram #(.WIDTH(32),.DEPTH(MAX_TILES),.AW(14),.PW(32),.PD(512),.PA(9)) counts_sram(
 .clk(clk),.re(ram_read),.ra(ram_addr),.q(ram_q),.we(ram_write),.wa(write_addr),.d(write_data));

 reg [383:0] record_buf;reg [1:0] part;

 wire [383:0] full_record={i0107_payload[321:194],record_buf[255:0]};

 reg [15:0] xmin,xend,tx,ty,yend,gid;

 reg [13:0] row_base;

 reg [31:0] depth_bits,decoded_depth_bits;

 reg pipe_valid;reg [13:0] pipe_tile;reg [63:0] pipe_key;

 reg bypass_valid;reg [13:0] bypass_addr;reg [31:0] bypass_data;

 wire [31:0] old_count=bypass_valid&&bypass_addr==pipe_tile?bypass_data:ram_q;

 wire [32:0] increment={1'b0,old_count}+33'd1;

 wire enum_last=(tx+1'b1==xend)&&(ty+1'b1==yend);

 wire [13:0] enum_tile=row_base+tx;

 wire [63:0] enum_key={enum_tile,depth_bits,2'b0,gid};



 // Queue single-beat writes; both address and data are immutable under backpressure.

 // A 64-bit sparse write addresses exactly 8B, so it never overwrites a neighbour.

 reg wpush;wire wready,wvalid,wpop;reg [639:0] witem;wire [639:0] whead;

 wire [4:0] wlevel;

 m07_fifo #(.W(640),.DEPTH(16),.USE_SRAM(1)) writes(.clk(clk),.rst_n(rst_n),.clear(stop||failure!=0),.in_valid(wpush),.in_ready(wready),.in_data(witem),.out_valid(wvalid),.out_ready(wpop),.out_data(whead),.level(wlevel));

 // item: address64,object16,nbits8,data128,wire_txn32, padding240.

 wire [63:0] wa=whead[63:0];wire [15:0] wo=whead[79:64];wire [9:0] wn=whead[89:80];

 wire [511:0] wd=whead[601:90];wire [31:0] wx=whead[633:602];

 wire data_valid,data_ready;wire [321:0] data_payload;

 reg [3:0] pending_writes;
 // Events have no txn: associate with the exact issued range, not just task.
 reg [7:0] ack_live,ack_data,ack_drop;
 reg [63:0] ack_addr[0:7];reg [15:0] ack_object[0:7];
 reg [31:0] ack_bytes[0:7],ack_txn[0:7];
 integer ack_free,ack_hit,ack_scan;reg drop_head;
 always @* begin
  ack_free=-1;ack_hit=-1;drop_head=0;
  for(ack_scan=0;ack_scan<8;ack_scan=ack_scan+1)begin
   if(!ack_live[ack_scan]&&!ack_drop[ack_scan])ack_free=ack_scan;
   if(ack_drop[ack_scan]&&ack_txn[ack_scan]==data_payload[127:96])drop_head=1;
   if(ack_live[ack_scan]&&(ack_data[ack_scan]||i1007e_payload[135:128]!=0)&&ack_addr[ack_scan]==i1007e_payload[231:168]&&
      {16'b0,ack_object[ack_scan]}==i1007e_payload[127:96]&&ack_bytes[ack_scan]==i1007e_payload[167:136])ack_hit=ack_scan;
  end
 end

 reg stream_busy;
 assign i0710a_valid=wvalid&&pending_writes<8&&ack_free>=0&&!stream_busy&&!stop&&failure==0;

 assign i0710a_payload=request(epoch,local_id,task_id,wx,8'd1,wo,wa,{25'b0,wn[9:3]});

 assign wpop=i0710a_valid&&i0710a_ready;

 // Accepted writes survive cancel/error until every queued beat retires.
 reg [511:0] stream_data;reg [9:0] stream_bits,stream_offset;
 reg [31:0] stream_txn;reg [15:0] stream_object;
 wire [9:0] stream_remaining=stream_bits-stream_offset;
 wire [7:0] stream_nbits=stream_remaining>=128?8'd128:stream_remaining[7:0];
 wire stream_last=stream_offset+stream_nbits==stream_bits;
 wire [321:0] stream_payload={stream_data[127:0],8'b0,stream_last,(stream_offset==0),
  stream_nbits,{22'b0,stream_offset},stream_object,stream_txn,task_id,local_id,epoch};
 m07_fifo #(.W(322),.DEPTH(2)) write_boundary(.clk(clk),.rst_n(rst_n),.clear(1'b0),
  .in_valid(stream_busy),.in_ready(data_ready),.in_data(stream_payload),
  .out_valid(data_valid),.out_ready(i0710w_ready||drop_head),.out_data(data_payload),.level());
 always @(posedge clk)begin
  if(!rst_n)stream_busy<=0;
  else begin
   if(wpop)begin stream_busy<=1;stream_data<=wd;stream_bits<=wn;stream_offset<=0;stream_txn<=wx;stream_object<=wo;end
   if(stream_busy&&data_ready)begin
    stream_data<=stream_data>>128;stream_offset<=stream_offset+stream_nbits;
    if(stream_last)stream_busy<=0;
   end
  end
 end
 assign i0710w_valid=data_valid&&!drop_head;assign i0710w_payload=data_payload;

 wire write_ack=i1007e_valid&&i1007e_ready;

 assign i1007e_ready=state!=IDLE;

 wire ack_identity=i1007e_payload[31:0]==epoch&&i1007e_payload[63:32]==local_id&&i1007e_payload[95:64]==task_id&&ack_hit>=0;

 wire combine_ready,combine_valid,combine_empty,combine_duplicate;

 wire [63:0]combine_addr;wire[511:0]combine_data;wire[9:0]combine_nbits;

 wire addr_ready,addr_valid,addr_empty;wire[63:0]scatter_addr,scatter_key;

 wire raw_valid,raw_ready;wire[63:0]raw_addr;wire[511:0]raw_data;wire[9:0]raw_nbits;

 wire[585:0]cache_out;

 wire quiet_writes=!wvalid&&!data_valid&&!stream_busy&&pending_writes==0&&combine_empty&&!combine_valid&&!pipe_valid&&addr_empty;

 wire pipe_ce=!pipe_valid||!scatter||addr_ready;

 m07_scatter_address address_pipeline(.clk(clk),.rst_n(rst_n),.cancel(stop||failure!=0),

  .in_valid(pipe_valid&&scatter&&!stop&&failure==0),.in_ready(addr_ready),.base(key_base),.cursor(old_count),.key(pipe_key),

  .out_valid(addr_valid),.out_ready(combine_ready),.out_addr(scatter_addr),.out_key(scatter_key),.empty(addr_empty));

 m07_write_combine64 combine(.clk(clk),.rst_n(rst_n),.cancel(stop||failure!=0),.drain(scatter_done&&addr_empty),

  .in_valid(addr_valid),.in_ready(combine_ready),

  .in_addr(scatter_addr),.in_key(scatter_key),

  .out_valid(raw_valid),.out_ready(raw_ready),.out_addr(raw_addr),.out_data(raw_data),.out_nbits(raw_nbits),

  .empty(combine_empty),.duplicate_error(combine_duplicate));

 m07_fifo #(.W(586),.DEPTH(2)) cache_boundary(.clk(clk),.rst_n(rst_n),.clear(stop||failure!=0),

  .in_valid(raw_valid),.in_ready(raw_ready),.in_data({raw_nbits,raw_data,raw_addr}),

  .out_valid(combine_valid),.out_ready(wready),.out_data(cache_out),.level());

 assign combine_addr=cache_out[63:0];assign combine_data=cache_out[575:64];assign combine_nbits=cache_out[585:576];

 wire emit=state==ENUM&&pipe_ce&&!stop&&failure==0;

 reg [127:0] packed_words;reg [1:0] word_slot;reg [31:0] pack_start;

 reg [127:0] next_words;

 wire scan_last=scan+1==ntile;

 always @* begin

  ram_read=0;ram_addr=0;ram_write=0;write_addr=0;write_data=0;

  wpush=0;witem=0;next_words=packed_words;

  if(state==CLEAR&&!stop)begin ram_write=1;write_addr=scan[13:0];write_data=0;end

  if(emit)begin ram_read=1;ram_addr=enum_tile;end

  if(pipe_valid&&pipe_ce&&!stop&&failure==0)begin

   ram_write=1;write_addr=pipe_tile;write_data=increment[31:0];

  end

  if(combine_valid&&!stop&&failure==0)begin

   wpush=1;witem[63:0]=combine_addr;witem[79:64]=9;witem[89:80]=combine_nbits;

   witem[601:90]=combine_data;witem[633:602]=txn_seq;

  end

  if(state==DUMP_READ||state==PREFIX_READ)begin ram_read=1;ram_addr=scan[13:0];end

  if((state==DUMP_VALUE||state==PREFIX_VALUE)&&(!(word_slot==3||scan_last)||wready)&&!scan_last)begin

   ram_read=1;ram_addr=scan[13:0]+14'd1;

  end

  if(state==DUMP_VALUE||state==PREFIX_VALUE)begin

   next_words[word_slot*32+:32]=state==DUMP_VALUE?ram_q:prefix;

   if((word_slot==3||scan_last)&&wready&&!stop)begin

    wpush=1;witem[63:0]=(state==DUMP_VALUE?count_base:offset_base)+({32'b0,pack_start}<<2);

    witem[79:64]=10;witem[89:80]=({6'b0,word_slot}+8'd1)<<5;

    witem[601:90]=next_words;witem[633:602]=txn_seq;

   end

   if(state==PREFIX_VALUE&&(!(word_slot==3||scan_last)||wready)&&!stop)begin

    ram_write=1;write_addr=scan[13:0];write_data=prefix;

   end

  end

  if(state==PREFIX_END&&wready&&!stop)begin

   wpush=1;witem[63:0]=offset_base+({32'b0,ntile}<<2);witem[79:64]=10;witem[89:80]=32;

   witem[601:90]={96'b0,prefix};witem[633:602]=txn_seq;

  end

 end

 assign i0701_valid=state==READ_REQ&&!stop;

 // length=N*48 using shifts. The byte/bit envelope is checked on configuration.

 assign i0701_payload=request(epoch,local_id,task_id,read_txn,0,8,screen_base,(npoints<<5)+(npoints<<4));

 assign i0107_ready=((stop||state==ABORT)&&read_pending)||(state==INPUT&&!stop&&failure==0);

 assign i0107e_ready=state!=IDLE;

 assign i0708_valid=state==REPORT&&!stop;

 assign i0708_payload={key_base,references,failure,32'd9,task_id,local_id,epoch};

 wire input_take=i0107_valid&&i0107_ready;

 wire input_identity=i0107_payload[31:0]==epoch&&i0107_payload[63:32]==local_id&&i0107_payload[95:64]==task_id&&i0107_payload[127:96]==read_txn&&i0107_payload[143:128]==8;

 reg [31:0] read_bits;

 wire event_identity=i0107e_payload[31:0]==epoch&&i0107e_payload[63:32]==local_id&&i0107e_payload[95:64]==task_id&&i0107e_payload[127:96]==8;

 wire [32:0] prefix_sum={1'b0,prefix}+{1'b0,ram_q};

 wire [16:0] config_nx=({1'b0,cqp[143:128]}+17'd15)>>4;

 wire [16:0] config_ny=({1'b0,cqp[159:144]}+17'd15)>>4;

 // Configuration dimensions are control-only; repeated addition in ROWS checks product.

 integer ack_update;
 always @(posedge clk)begin

  if(!rst_n)begin

   state<=IDLE;cycles<=0;references<=0;protocol_errors<=0;pending_writes<=0;ack_live<=0;ack_data<=0;ack_drop<=0;

   read_pending<=0;read_done<=0;read_tail<=0;flushing<=0;flush_ack<=0;txn_seq<=0;pipe_valid<=0;bypass_valid<=0;

   failure<=0;epoch<=0;local_id<=0;task_id<=0;

  end else begin

   flush_ack<=0;
   if(wpop)begin
    ack_live[ack_free]<=1;ack_data[ack_free]<=0;ack_addr[ack_free]<=wa;
    ack_object[ack_free]<=wo;ack_bytes[ack_free]<={25'b0,wn[9:3]};ack_txn[ack_free]<=wx;
   end
   if(i0710w_valid&&i0710w_ready)for(ack_update=0;ack_update<8;ack_update=ack_update+1)
    if(ack_live[ack_update]&&ack_txn[ack_update]==i0710w_payload[127:96]&&i0710w_payload[185])ack_data[ack_update]<=1;
   if(write_ack&&ack_identity)begin ack_live[ack_hit]<=0;ack_data[ack_hit]<=0;end
   // A rejected write address may return an error without ever accepting data.
   // Discard only that transaction's queued beat; keep other accepted writes.
   if(write_ack&&ack_identity&&!ack_data[ack_hit]&&
      !(i0710w_valid&&i0710w_ready&&data_payload[127:96]==ack_txn[ack_hit]&&data_payload[185]))ack_drop[ack_hit]<=1;
   if(data_valid&&drop_head&&data_payload[185])for(ack_update=0;ack_update<8;ack_update=ack_update+1)
    if(ack_drop[ack_update]&&ack_txn[ack_update]==data_payload[127:96])ack_drop[ack_update]<=0;

   if(combine_duplicate)failure<=2;

   if(state!=IDLE)cycles<=cycles+1'b1;

   case({wpop,write_ack&&ack_identity&&pending_writes!=0})

    2'b10:pending_writes<=pending_writes+1'b1;

    2'b01:pending_writes<=pending_writes-1'b1;

    default:;

   endcase

   if(wpush&&wready)txn_seq<=txn_seq+1'b1;

   if(write_ack)begin

    if(!ack_identity||pending_writes==0)begin protocol_errors<=protocol_errors+1'b1;failure<=2;end

    else if(i1007e_payload[135:128]!=0)failure<=i1007e_payload[135:128];

   end

   if(i0107e_valid&&i0107e_ready)begin

    if(event_identity)begin

     read_done<=1;

     if(i0107e_payload[135:128]!=0)begin failure<=i0107e_payload[135:128];read_pending<=0;end

    end else begin protocol_errors<=protocol_errors+1'b1;failure<=2;end

   end

   if(input_take)begin

    if(i0107_payload[185])begin read_tail<=1;end

    if(!stop&&state==INPUT)begin

     if(!input_identity||i0107_payload[175:144]!=read_bits||i0107_payload[183:176]!=(npoints==0?0:128)||i0107_payload[184]!=(read_bits==0))begin failure<=2;protocol_errors<=protocol_errors+1'b1;end

     if(i0107_payload[193:186]!=0)failure<=i0107_payload[193:186];

     read_bits<=read_bits+i0107_payload[183:176];

     if(part==1)decoded_depth_bits<=half_to_single(i0107_payload[225:210]);

     record_buf[part*128+:128]<=i0107_payload[321:194];

     if(npoints==0)state<=READ_FENCE;

     else if(part==2)begin

      part<=0;index<=index+1'b1;

      if(full_record[271:256]!=index[15:0]||full_record[383:280]!=0||full_record[279:273]!=0)failure<=2;

      if(full_record[272])begin

       if(full_record[207:192]>full_record[239:224]||full_record[223:208]>full_record[255:240]||full_record[239:224]>nx||full_record[255:240]>ny)failure<=1;

       else if(full_record[159]||full_record[158:154]==31)failure<=3;

       else if(full_record[207:192]<full_record[239:224]&&full_record[223:208]<full_record[255:240])begin

        xmin<=full_record[207:192];tx<=full_record[207:192];ty<=full_record[223:208];xend<=full_record[239:224];yend<=full_record[255:240];

        row_base<=row_lut[full_record[223:208]];gid<=full_record[271:256];depth_bits<=decoded_depth_bits;state<=ENUM;

       end

      end

      if(index+1==npoints&&!full_record[272])state<=READ_FENCE;

      if(i0107_payload[185]!=(index+1==npoints))failure<=2;

     end else part<=part+1'b1;

    end

   end

   if(read_tail&&read_done)read_pending<=0;

   if(pipe_ce)begin

    pipe_valid<=emit;

    if(emit)begin pipe_tile<=enum_tile;pipe_key<=enum_key;end

    if(pipe_valid&&!stop&&failure==0)begin

     bypass_valid<=1;bypass_addr<=pipe_tile;bypass_data<=increment[31:0];

     if(increment[32])failure<=7;

     if(!scatter)begin

      if(total==32'hffffffff)failure<=7;else total<=total+1'b1;

     end

    end

   end

   if(flush_valid&&!flushing)begin flushing<=1;failure<=6;pipe_valid<=0;state<=ABORT;end

   else if(failure!=0&&state!=IDLE&&state!=REPORT&&state!=ABORT)begin pipe_valid<=0;state<=ABORT;end

   else case(state)

    IDLE:if(cqv&&cqr)begin

     epoch<=cqp[31:0];local_id<=cqp[63:32];task_id<=cqp[95:64];npoints<=cqp[127:96];nx<=config_nx[15:0];ny<=config_ny[15:0];

     screen_base<=cqp[223:160];key_base<=cqp[287:224];count_base<=cqp[351:288];offset_base<=cqp[415:352];capacity<=cqp[447:416];

     failure<=0;cycles<=0;total<=0;references<=0;scan<=0;row_acc<=0;scatter<=0;scatter_done<=0;pipe_valid<=0;bypass_valid<=0;read_pending<=0;

     if(cqp[143:128]==0||cqp[159:144]==0||config_ny>MAX_TILE_ROWS||cqp[127:96]>65536||cqp[163:160]!=0||cqp[226:224]!=0||cqp[289:288]!=0||cqp[353:352]!=0)failure<=1;

     state<=ROWS;

    end

    ROWS:begin

     row_lut[scan]<=row_acc;

     if({1'b0,row_acc}+{1'b0,nx}>MAX_TILES)begin failure<=1;state<=ABORT;end

     else if(scan+1==ny)begin ntile<=row_acc+nx;scan<=0;state<=CLEAR;end

     else begin row_acc<=row_acc+nx;scan<=scan+1'b1;end

    end

    CLEAR:if(scan+1==ntile)begin scan<=0;state<=READ_REQ;read_txn<=txn_seq;txn_seq<=txn_seq+1'b1;end else scan<=scan+1'b1;

    READ_REQ:if(i0701_valid&&i0701_ready)begin

     read_pending<=1;read_tail<=0;read_done<=0;read_bits<=0;part<=0;index<=0;record_buf<=0;state<=INPUT;

    end

    INPUT:if(index==npoints&&npoints!=0&&!pipe_valid)state<=READ_FENCE;

    ENUM:if(emit)begin

     // The next record's three ingress beats hide the final RMW stage.

     // Only the final frame fence needs to observe the drained pipeline.

     if(enum_last)state<=INPUT;

     else if(tx+1'b1==xend)begin tx<=xmin;ty<=ty+1'b1;row_base<=row_base+nx;end

     else tx<=tx+1'b1;

    end

    PIPE_DRAIN:if(!pipe_valid)state<=index==npoints?READ_FENCE:INPUT;

    READ_FENCE:if(!read_pending&&!pipe_valid)begin

     if(scatter)begin scatter_done<=1;state<=WRITE_FENCE;end

     else begin

      references<=total;

      if(total>capacity)begin failure<=4;state<=REPORT;end

      else begin scan<=0;word_slot<=0;packed_words<=0;pack_start<=0;state<=DUMP_READ;end

     end

    end

    DUMP_READ:state<=DUMP_VALUE;

    PREFIX_READ:state<=PREFIX_VALUE;

    DUMP_VALUE,PREFIX_VALUE:if(!(word_slot==3||scan_last)||wready)begin

     if(state==PREFIX_VALUE)begin prefix<=prefix_sum[31:0];if(prefix_sum[32])failure<=7;end

     if(word_slot==3||scan_last)begin word_slot<=0;packed_words<=0;pack_start<=scan+1'b1;end

     else begin word_slot<=word_slot+1'b1;packed_words<=next_words;end

     if(scan_last)begin

      scan<=0;word_slot<=0;pack_start<=0;packed_words<=0;

      if(state==DUMP_VALUE)begin prefix<=0;state<=PREFIX_READ;end

      else state<=PREFIX_END;

     end else begin scan<=scan+1'b1;end

    end

    PREFIX_END:if(wready)begin scatter<=1;bypass_valid<=0;state<=WRITE_FENCE;end

    WRITE_FENCE:if(quiet_writes)begin

     if(scatter_done)state<=REPORT;

     else begin state<=READ_REQ;read_txn<=txn_seq;txn_seq<=txn_seq+1'b1;index<=0;end

    end

    REPORT:if(i0708_valid&&i0708_ready)state<=IDLE;

    ABORT:if(quiet_writes&&!read_pending)begin

     pipe_valid<=0;

     if(flushing)begin state<=IDLE;flushing<=0;flush_ack<=1;end

     else state<=REPORT;

    end

    default:state<=IDLE;

   endcase

  end

 end

endmodule

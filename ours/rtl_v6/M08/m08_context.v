// Fixed V7 T3_Q500 production module; see external release documentation.
module m08_context #(parameter ID=0)(
 input clk,input rst_n,input clear,input stop,
 input start,input release_ctx,input pair_only,
 input [63:0] source_base,dest_base,input [31:0] item_count,run_width,
 input [15:0] tile,input [31:0] n_gaussian,
 input [63:0] descriptor_base,input [31:0] tile_offset,epoch,local_id,task_id,
 output idle,output done,output reg [7:0] error,output reg [63:0] final_base,
 output req_valid,input req_ready,output req_write,output [63:0] req_addr,
 output [31:0] req_bytes,output [15:0] req_object,
 input rd_valid,output rd_ready,input [127:0] rd_data,
 output wr_valid,input wr_ready,output [127:0] wr_data,
 input io_done,input [7:0] io_status,
 output cmp_valid,input cmp_ready,output [63:0] cmp_a,cmp_b,
 output [31:0] cmp_seq,input cmp_result,input cmp_left,input [31:0] result_seq);
 localparam [4:0] IDLE=0,PAIR=1,NEED=2,READ_REQ=3,READ_DATA=4,READ_ACK=5,
  HEAD_RD=6,HEAD_GET=7,COMPARE=8,CMP_WAIT=9,EMIT=10,WRITE_REQ=11,
  OUT_RD=12,OUT_GET=13,OUT_SEND=14,WRITE_ACK=15,ADVANCE=16,DONE=17,
  OUT_HIGH=18,DESC_REQ=19,DESC_SEND=20,DESC_ACK=21,CACHE_RD=22,CACHE_COPY=23;
 reg [4:0] state;wire [63:0] bank_q;
 reg bank_re,bank_we;reg [8:0] bank_ra,bank_wa;reg [63:0] bank_wd;
 reg [63:0] src,dst,head_a,head_b,selected;
 reg hv_a,hv_b,choose_left,side,once;
 reg [31:0] count,width,pair_start,lp,rp,middle,ending,opos,chunk_start;
 reg [6:0] ca,cb,fill_count,fill_pos,out_count,send_pos;
 reg [5:0] ia,ib;reg [31:0] seq;reg [15:0] tile_id;reg [31:0] ng;
 reg [32:0] mid_wide,end_wide;
 reg [63:0] upper_word,out_low,desc_addr;reg upper_pending,io_seen,desc_half,cache_valid;
 reg [31:0] cache_start,cache_end,saved_offset;
 reg resident;
 wire cache_tile=!once;
 wire small_round=width<64;
 wire [31:0] read_start=small_round?cache_start:(side?rp:lp);
 wire [31:0] block_remaining=count-{lp[31:6],6'b0};
 wire [63:0] input_word=upper_pending?upper_word:rd_data[63:0];
 wire head_prefetch=state==EMIT&&out_count!=63&&opos+1<ending&&
   (choose_left?(lp+1<middle&&(small_round||ca>1)):(rp+1<ending&&(small_round||cb>1)));
 wire [31:0] left_remaining=middle-lp,right_remaining=ending-rp;
 assign idle=state==IDLE;assign done=state==DONE;
 assign req_valid=(state==READ_REQ||state==WRITE_REQ||state==DESC_REQ)&&!stop;
 assign req_write=state==WRITE_REQ||state==DESC_REQ;
 assign req_addr=state==DESC_REQ?desc_addr:(req_write ? dst+({32'b0,chunk_start}<<3) : src+({32'b0,read_start}<<3));
 assign req_bytes=state==DESC_REQ?32'd32:(req_write ? {22'b0,out_count,3'b0} : {22'b0,fill_count,3'b0});
 assign req_object=state==DESC_REQ?16'd17:(once?16'd15:16'd9);
 assign rd_ready=state==READ_DATA&&!upper_pending;
 assign wr_valid=state==OUT_SEND||state==DESC_SEND;
 assign wr_data=state==DESC_SEND?(desc_half?{task_id,local_id,epoch,saved_offset}:
     {final_base,count,15'b0,(count==0),tile_id}):{(send_pos+1<out_count?bank_q:64'b0),out_low};
 assign cmp_valid=state==NEED&&hv_a&&hv_b&&lp<middle&&rp<ending&&!stop;
 assign cmp_a=head_a;assign cmp_b=head_b;assign cmp_seq=seq;
 always @* begin
  mid_wide={1'b0,pair_start}+{1'b0,width};
  end_wide=mid_wide+{1'b0,width};
  bank_re=0;bank_ra=0;bank_we=0;bank_wa=0;bank_wd=0;
  if(state==READ_DATA&&(upper_pending||rd_valid))begin
   bank_we=1;bank_wa=(!small_round&&side?9'd64:9'd0)+fill_pos;bank_wd=input_word;
  end
  if(state==HEAD_RD)begin bank_re=1;bank_ra=small_round?(side?{3'b0,rp[5:0]}:{3'b0,lp[5:0]}):(side?9'd64+ib:{3'b0,ia});end
  if(state==EMIT)begin bank_we=1;bank_wa=9'd128+out_count;bank_wd=selected;end
  if(head_prefetch)begin
   bank_re=1;
   if(small_round)bank_ra=choose_left?({3'b0,lp[5:0]}+9'd1):({3'b0,rp[5:0]}+9'd1);
   else bank_ra=choose_left?({3'b0,ia}+9'd1):(9'd65+ib);
  end
  if(state==OUT_RD)begin bank_re=1;bank_ra=9'd128+send_pos;end
  if(state==OUT_GET&&send_pos+1<out_count)begin bank_re=1;bank_ra=9'd129+send_pos;end
  // The prescribed 2KiB prefetch area retains the first 256 committed keys.
  // Width <=64 consumes both source runs before replacing that pair.
  // Width 128 only reads the cache. Width >=256 fetches the committed DDR
  // source again, so large tiles never overwrite an unread cached run.
  if(cache_tile&&chunk_start<256&&width<128&&
     (state==OUT_GET||(state==OUT_SEND&&wr_ready&&send_pos+1<out_count)))begin
   bank_we=1;bank_wa=9'd256+chunk_start[7:0]+send_pos+(state==OUT_SEND);bank_wd=bank_q;
  end
  if(state==CACHE_RD)begin bank_re=1;bank_ra=9'd256+read_start[7:0];end
  if(state==CACHE_COPY)begin
   bank_we=1;bank_wa=(!small_round&&side?9'd64:9'd0)+fill_pos;bank_wd=bank_q;
   if(fill_pos+1<fill_count)begin bank_re=1;bank_ra=9'd257+read_start[7:0]+fill_pos;end
  end
 end
 skegs_sram #(.WIDTH(64),.DEPTH(512),.AW(9),.PW(32),.PD(512),.PA(9)) context_sram(
 .clk(clk),.re(bank_re),.ra(bank_ra),.q(bank_q),.we(bank_we),.wa(bank_wa),.d(bank_wd));
 always @(posedge clk)begin
  if(!rst_n||clear)begin state<=IDLE;error<=0;seq<=0;io_seen<=0;upper_pending<=0;end
  else begin
   if(io_done)io_seen<=1;
   if(req_valid&&req_ready)io_seen<=0;
   if(io_done&&io_status!=0)begin error<=io_status;state<=DONE;end
   else case(state)
    IDLE:if(start&&!stop)begin
     src<=source_base;dst<=dest_base;count<=item_count;width<=run_width;
     pair_start<=0;once<=pair_only;tile_id<=tile;ng<=n_gaussian;
     error<=0;seq<=0;final_base<=item_count==0?64'b0:source_base;
     desc_addr<=descriptor_base+({48'b0,tile}<<5);saved_offset<=tile_offset;
     out_count<=0;chunk_start<=0;cache_valid<=0;upper_pending<=0;resident<=0;
     if(item_count<=1&&!pair_only)state<=DESC_REQ;else state<=PAIR;
    end
    PAIR:begin
     lp<=pair_start;middle<=mid_wide>{1'b0,count}?count:mid_wide[31:0];
     rp<=mid_wide>{1'b0,count}?count:mid_wide[31:0];
     ending<=end_wide>{1'b0,count}?count:end_wide[31:0];
     opos<=pair_start;
     hv_a<=0;hv_b<=0;ca<=0;cb<=0;ia<=0;ib<=0;state<=NEED;
    end
    NEED:if(!stop)begin
     if(lp<middle&&!hv_a)begin
      side<=0;
      if(small_round)begin
       if(cache_valid&&lp>=cache_start&&lp<cache_end)state<=HEAD_RD;
       else begin cache_start<={lp[31:6],6'b0};cache_end<=count- {lp[31:6],6'b0}>64?{lp[31:6],6'b0}+32'd64:count;
        fill_count<=block_remaining>64?7'd64:block_remaining[6:0];fill_pos<=0;state<=resident&&lp<256?CACHE_RD:READ_REQ;end
      end
      else if(ca==0)begin fill_count<=left_remaining>64?7'd64:left_remaining[6:0];fill_pos<=0;ia<=0;state<=resident&&lp<256&&width<=128?CACHE_RD:READ_REQ;end
      else state<=HEAD_RD;
     end else if(rp<ending&&!hv_b)begin
      side<=1;
      if(small_round)state<=HEAD_RD;
      else if(cb==0)begin fill_count<=right_remaining>64?7'd64:right_remaining[6:0];fill_pos<=0;ib<=0;state<=resident&&rp<256&&width<=128?CACHE_RD:READ_REQ;end
      else state<=HEAD_RD;
     end else if(lp<middle&&rp<ending)begin if(cmp_ready)state<=CMP_WAIT;end
     else begin
      choose_left<=lp<middle;selected<=lp<middle?head_a:head_b;state<=EMIT;
     end
    end
    READ_REQ:if(req_ready&&!stop)state<=READ_DATA;
    READ_DATA:if(upper_pending||rd_valid)begin
     fill_pos<=fill_pos+1'b1;
     if(!once&&(input_word[63:50]!=tile_id||{14'b0,input_word[17:0]}>=ng))error<=2;
     if(upper_pending)upper_pending<=0;
     else if(fill_pos+1<fill_count)begin upper_word<=rd_data[127:64];upper_pending<=1;end
     if(fill_pos+1'b1==fill_count)state<=READ_ACK;
    end
    READ_ACK:if(io_seen||io_done)begin
     if(error!=0)state<=DONE;
     else begin cache_valid<=1;if(side)cb<=fill_count;else ca<=fill_count;state<=HEAD_RD;end
    end
    CACHE_RD:state<=CACHE_COPY;
    CACHE_COPY:begin
     fill_pos<=fill_pos+1'b1;
     if(fill_pos+1==fill_count)begin
      cache_valid<=1;if(side)cb<=fill_count;else ca<=fill_count;state<=HEAD_RD;
     end
    end
    HEAD_RD:state<=HEAD_GET;
    HEAD_GET:begin
     if(side)begin head_b<=bank_q;hv_b<=1;end else begin head_a<=bank_q;hv_a<=1;end
     state<=NEED;
    end
    COMPARE:if(cmp_ready&&!stop)state<=CMP_WAIT;
    CMP_WAIT:if(cmp_result)begin
     if(result_seq!=seq)begin error<=2;state<=DONE;end
     else if(seq==32'hffffffff)begin error<=7;state<=DONE;end
     else begin
      choose_left<=cmp_left;selected<=cmp_left?head_a:head_b;
      seq<=seq+1'b1;state<=EMIT;
     end
    end
    EMIT:begin
     if(choose_left)begin lp<=lp+1'b1;ia<=ia+1'b1;ca<=ca-1'b1;hv_a<=0;end
     else begin rp<=rp+1'b1;ib<=ib+1'b1;cb<=cb-1'b1;hv_b<=0;end
     out_count<=out_count+1'b1;opos<=opos+1'b1;
     if(out_count==63||opos+1'b1==count)state<=WRITE_REQ;
     else if(opos+1'b1==ending)state<=ADVANCE;
     else if(head_prefetch)begin side<=!choose_left;state<=HEAD_GET;end
     else state<=NEED;
    end
    WRITE_REQ:if(req_ready&&!stop)begin send_pos<=0;state<=OUT_RD;end
    OUT_RD:state<=OUT_GET;
    OUT_GET:begin out_low<=bank_q;state<=OUT_SEND;end
    OUT_HIGH:state<=OUT_SEND;
    OUT_SEND:if(wr_ready)begin
     send_pos<=send_pos+7'd2;
     if(send_pos+2>=out_count)state<=WRITE_ACK;else state<=OUT_RD;
    end
    WRITE_ACK:if(io_seen||io_done)begin
     out_count<=0;chunk_start<=opos;
     if(opos==ending)state<=ADVANCE;else state<=NEED;
    end
    ADVANCE:begin
     if(ending<count)begin pair_start<=ending;state<=PAIR;end
     else if(once)begin final_base<=dst;state<=DONE;end
     else if({1'b0,width,1'b0}>={2'b0,count})begin final_base<=dst;state<=DESC_REQ;end
     else begin src<=dst;dst<=src;width<=width<<1;pair_start<=0;chunk_start<=0;cache_valid<=0;resident<=cache_tile;state<=PAIR;end
    end
    DESC_REQ:if(req_ready&&!stop)begin desc_half<=0;state<=DESC_SEND;end
    DESC_SEND:if(wr_ready)begin desc_half<=1;if(desc_half)state<=DESC_ACK;end
    DESC_ACK:if(io_seen||io_done)state<=DONE;
    DONE:if(release_ctx)state<=IDLE;
    default:state<=IDLE;
   endcase
  end
 end
endmodule

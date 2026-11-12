// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_dma #(parameter OWNERS=12)(
 input wire clk,rst_n,flush_valid,input wire [31:0] flush_epoch,output reg flush_ack,
 input wire cancel_valid,input wire[95:0]cancel_tag,output reg cancel_busy,
 input wire rejected_write_valid,input wire[7:0]rejected_write_owner,input wire[143:0]rejected_write_identity,
 input wire [OWNERS-1:0] req_valid,output reg [OWNERS-1:0] req_ready,
 input wire [OWNERS*256-1:0] req_payload,
 input wire [OWNERS*32-1:0] req_nbits,
 input wire[511:0]image_line_data,input wire[63:0]image_line_keep,
 input wire [OWNERS-1:0] wr_valid,output reg [OWNERS-1:0] wr_ready,
 input wire [OWNERS*322-1:0] wr_payload,
 output reg [OWNERS-1:0] rd_valid,input wire [OWNERS-1:0] rd_ready,
 output reg [OWNERS*322-1:0] rd_payload,
 output reg [OWNERS-1:0] ev_valid,input wire [OWNERS-1:0] ev_ready,
 output reg [OWNERS*232-1:0] ev_payload,
 output reg ddr_valid,input wire ddr_ready,output reg [167:0] ddr_payload,
 output reg ddrw_valid,input wire ddrw_ready,output reg [616:0] ddrw_payload,
 input wire ddrr_valid,output wire ddrr_ready,input wire [616:0] ddrr_payload,
 output reg [63:0] bus_read_bytes,bus_write_bytes,
 output reg [31:0] protocol_errors
);
 reg [31:0] active_epoch;reg epoch_valid;reg flushing;
 reg [31:0] busy,sent,acknowledged,ended,iswrite,failed,custom_line;reg[63:0]custom_keep[0:31];
 reg [255:0] request[0:31];reg [7:0] owner[0:31],status[0:31];
 reg [31:0] totalbits[0:31],inputbits[0:31],outputbits[0:31],wireid[0:31];
 reg [63:0] address[0:31];reg [1023:0] buffer[0:31];
 reg [10:0] fill[0:31];reg [6:0] skip[0:31];
 reg [5:0] rr;reg [4:0] dma_rr;reg [31:0] next_id;
 reg[63:0]owner_grants[0:OWNERS-1],owner_wait_cycles[0:OWNERS-1],owner_read_bus_bytes[0:OWNERS-1],owner_write_bus_bytes[0:OWNERS-1],owner_read_payload_bytes[0:OWNERS-1],owner_write_payload_bytes[0:OWNERS-1];
 reg[7:0]command_owner,data_owner;reg[5:0]peak_reads,peak_writes;reg[31:0]canceled_transactions;
 integer a,b,k,sel,free_r,free_w,chosen,idx,hit,n,validcount;
 integer rsel[0:OWNERS-1],esel[0:OWNERS-1];
 reg [OWNERS-1:0] rdlock,evlock;reg [4:0] rdslot[0:OWNERS-1],evslot[0:OWNERS-1];
 reg [255:0] rq;reg [321:0] wp;reg [127:0] bits128;reg [63:0] keep;
 reg [10:0] take;reg [31:0] leftbits;reg [31:0] emitted;
 // Eight write credits per client bound the failed-token drain history.
 // Token = object16 + txn/task/local/epoch128; unrelated/future data is never
 // discarded just because its address request has not reached DMA yet.
 reg [OWNERS*8-1:0] retired_write_valid;
 reg [143:0] retired_write_identity[0:OWNERS*8-1];
 reg [2:0] retired_write_next[0:OWNERS-1];
 wire [OWNERS-1:0] retired_match;
 reg [OWNERS-1:0] retired_sink;
 genvar rg,rs;
 generate for(rg=0;rg<OWNERS;rg=rg+1)begin:retired_owners
  wire [7:0] matches;
  for(rs=0;rs<8;rs=rs+1)begin:tokens
   assign matches[rs]=retired_write_valid[rg*8+rs]&&
    retired_write_identity[rg*8+rs]==wr_payload[rg*322+:144];
  end
  assign retired_match[rg]=|matches;
 end endgenerate
 wire stop=flushing||flush_valid;
 assign ddrr_ready=1'b1;
 function [7:0] client_id;
 input [7:0] channel;
 begin case(channel)
 0:client_id=1;1,5:client_id=2;2,8:client_id=6;
 3,10:client_id=8;4,12:client_id=9;6:client_id=4;
 7:client_id=5;9:client_id=7;default:client_id=0;
 endcase end endfunction
 // Selection of requests is round robin, one registration per clock. Each
 // owner has <=8 live transactions, and duplicate identity is not admitted.
 always @*begin
 cancel_busy=0;for(a=0;a<32;a=a+1)if(busy[a]&&request[a][95:0]==cancel_tag)cancel_busy=1;
 retired_sink=0;req_ready=0;wr_ready=0;rd_valid=0;rd_payload=0;ev_valid=0;ev_payload=0;
 leftbits=0;take=0;bits128=0;rq=0;wp=0;idx=0;n=0;hit=0;free_r=-1;free_w=-1;chosen=-1;
 for(a=0;a<16;a=a+1)begin if(!busy[a])free_r=a;if(!busy[a+16])free_w=a+16;end
 for(a=0;a<OWNERS;a=a+1)begin
  idx=rr+a;if(idx>=OWNERS)idx=idx-OWNERS;rq=req_payload[idx*256+:256];
  n=0;hit=0;
  for(b=0;b<32;b=b+1)if(busy[b]&&client_id(owner[b])==client_id(idx[7:0]))begin
   n=n+1;if(owner[b]==idx&&request[b][127:0]==rq[127:0])hit=1;
  end
  if(chosen<0&&req_valid[idx]&&n<8&&!hit&&((rq[135:128]==0&&free_r>=0)||(rq[135:128]==1&&free_w>=0)))chosen=idx;
 end
 if(chosen>=0&&!stop)req_ready[chosen]=1;
 for(a=0;a<OWNERS;a=a+1)begin
 rsel[a]=-1;esel[a]=-1;
 for(b=31;b>=0;b=b-1)begin
  if(busy[b]&&owner[b]==a)begin
   if(!failed[b]&&!(cancel_valid&&request[b][95:0]==cancel_tag)&&!iswrite[b]&&acknowledged[b]&&(outputbits[b]<totalbits[b]||(totalbits[b]==0&&!ended[b])))rsel[a]=b;
   if((failed[b]||(iswrite[b]?ended[b]&&fill[b]==0&&!sent[b]:outputbits[b]==totalbits[b]&&(totalbits[b]!=0||ended[b])))&&!sent[b])esel[a]=b;
  end
 end
 if(rdlock[a])rsel[a]=rdslot[a];if(evlock[a])esel[a]=evslot[a];
 if(rsel[a]>=0&&!stop)begin
  idx=rsel[a];leftbits=totalbits[idx]-outputbits[idx];take=leftbits>128?11'd128:leftbits[10:0];
  // Hold a partial transport word until the next DDR beat fills it.
  // Only the final logical word may carry fewer than128 bits.
  if((take!=0&&fill[idx]>=take)||totalbits[idx]==0)begin
   rd_valid[a]=1;bits128=buffer[idx][127:0]&({128{1'b1}}>>(128-take));
   rd_payload[a*322+:322]={bits128,status[idx],(outputbits[idx]+take==totalbits[idx]),(outputbits[idx]==0),take[7:0],outputbits[idx],request[idx][151:136],request[idx][127:0]};
  end
 end
 if(esel[a]>=0&&!stop)begin
  idx=esel[a];ev_valid[a]=1;
  ev_payload[a*232+:232]={request[idx][215:152],request[idx][247:216],status[idx],16'b0,request[idx][151:136],request[idx][95:0]};
 end
 wp=wr_payload[a*322+:322];
 n=0;
 for(b=16;b<32;b=b+1)begin
  if(busy[b]&&owner[b]==a&&iswrite[b]&&wp[127:0]==request[b][127:0]&&wp[143:128]==request[b][151:136])n=1;
  if(busy[b]&&owner[b]==a&&iswrite[b]&&!ended[b]&&!failed[b]&&!(cancel_valid&&request[b][95:0]==cancel_tag)&&!sent[b]&&fill[b]<=512&&wp[127:0]==request[b][127:0]&&wp[143:128]==request[b][151:136]&&!stop)wr_ready[a]=1;
 end
 retired_sink[a]=(retired_match[a]&&n==0)||(epoch_valid&&wp[31:0]<active_epoch)||
  (stop&&epoch_valid&&wp[31:0]<flush_epoch);
 if(retired_sink[a])wr_ready[a]=1;
 end
 end
 integer c,d,t,q,sum_reads,sum_writes,keep_bytes,cancel_inc;reg [255:0] regreq;reg [321:0] regwr;
 reg [31:0] nb;reg [10:0] amount;reg [63:0] mk;
 reg wire_id_busy;
 integer wire_scan,history_inserts;reg[2:0]history_slot;
 always @*begin
 wire_id_busy=0;
 for(wire_scan=0;wire_scan<32;wire_scan=wire_scan+1)if(busy[wire_scan]&&sent[wire_scan]&&wireid[wire_scan]==next_id)wire_id_busy=1;
 end
 always @(posedge clk)begin
 if(!rst_n)begin
 busy<=0;sent<=0;acknowledged<=0;ended<=0;iswrite<=0;failed<=0;custom_line<=0;
 rr<=0;dma_rr<=0;next_id<=1;ddr_valid<=0;ddrw_valid<=0;epoch_valid<=0;
 flushing<=0;flush_ack<=0;active_epoch<=0;bus_read_bytes<=0;bus_write_bytes<=0;protocol_errors<=0;
 retired_write_valid<=0;rdlock<=0;evlock<=0;
 peak_reads<=0;peak_writes<=0;canceled_transactions<=0;
 for(c=0;c<OWNERS;c=c+1)begin retired_write_next[c]<=0;owner_grants[c]<=0;owner_wait_cycles[c]<=0;owner_read_bus_bytes[c]<=0;owner_write_bus_bytes[c]<=0;owner_read_payload_bytes[c]<=0;owner_write_payload_bytes[c]<=0;end
 end else begin
 flush_ack<=0;
 cancel_inc=0;
 for(c=0;c<OWNERS;c=c+1)if(req_valid[c]&&!req_ready[c])owner_wait_cycles[c]<=owner_wait_cycles[c]+1'b1;
 sum_reads=0;sum_writes=0;for(c=0;c<16;c=c+1)begin if(busy[c])sum_reads=sum_reads+1;if(busy[c+16])sum_writes=sum_writes+1;end
 if(sum_reads>peak_reads)peak_reads<=sum_reads;if(sum_writes>peak_writes)peak_writes<=sum_writes;
 if(flush_valid)flushing<=1;
 if(stop)begin
 rdlock<=0;evlock<=0;
 for(c=0;c<32;c=c+1)if(busy[c]&&!sent[c])busy[c]<=0;
 if(busy==0&&!ddr_valid&&!ddrw_valid)begin
 flushing<=0;flush_ack<=1;active_epoch<=flush_epoch;epoch_valid<=1;next_id<=1;
 end
 end
 if(chosen>=0&&req_valid[chosen]&&req_ready[chosen])begin
 regreq=req_payload[chosen*256+:256];t=regreq[135:128]==1?free_w:free_r;
 owner_grants[chosen]<=owner_grants[chosen]+1'b1;
 busy[t]<=1;sent[t]<=0;acknowledged[t]<=0;ended[t]<=0;failed[t]<=0;
 custom_line[t]<=chosen==12;
 iswrite[t]<=regreq[135:128]==1;request[t]<=regreq;owner[t]<=chosen[7:0];status[t]<=0;
 address[t]<={regreq[215:158],6'b0};skip[t]<={1'b0,regreq[157:152]};
 buffer[t]<=0;fill[t]<=regreq[135:128]==1?{2'b0,regreq[157:152],3'b0}:11'd0;
 inputbits[t]<=0;outputbits[t]<=0;
 if(chosen==12)begin
 buffer[t]<={512'b0,image_line_data};fill[t]<=512;skip[t]<=0;ended[t]<=1;custom_keep[t]<=image_line_keep;
 if(regreq[157:152]!=0||regreq[247:216]!=64||regreq[135:128]!=1||regreq[151:136]!=13)begin failed[t]<=1;status[t]<=2;end
 end
 nb=req_nbits[chosen*32+:32];totalbits[t]<=nb==0?regreq[247:216]<<3:nb;
 rr<=chosen==OWNERS-1?6'd0:chosen[5:0]+6'd1;
 if(!epoch_valid)begin active_epoch<=regreq[31:0];epoch_valid<=1;end
 else if(regreq[31:0]!=active_epoch)begin failed[t]<=1;status[t]<=6;end
 if(regreq[247:216]>32'h1fffffff||({1'b0,regreq[215:152]}+regreq[247:216])>65'h0ffffffffffffffff||regreq[151:136]==0)begin failed[t]<=1;status[t]<=7;end
 if(cancel_valid&&regreq[95:0]==cancel_tag)begin failed[t]<=1;status[t]<=6;end
 if(regreq[247:216]==0)begin ended[t]<=0;fill[t]<=0;acknowledged[t]<=regreq[135:128]==0;end
 end
 for(c=0;c<OWNERS;c=c+1)begin
 if(rd_valid[c])begin rdlock[c]<=!rd_ready[c];rdslot[c]<=rsel[c][4:0];end
 if(ev_valid[c])begin evlock[c]<=!ev_ready[c];evslot[c]<=esel[c][4:0];end
 if(rd_valid[c]&&rd_ready[c])begin
 t=rsel[c];amount={3'b0,rd_payload[c*322+176+:8]};
 buffer[t]<=buffer[t]>>amount;fill[t]<=fill[t]-amount;outputbits[t]<=outputbits[t]+amount;
 owner_read_payload_bytes[c]<=owner_read_payload_bytes[c]+((amount+7)>>3);
 if(fill[t]==amount||(fill[t]-amount<128&&outputbits[t]+fill[t]<totalbits[t]))acknowledged[t]<=0;
 if(totalbits[t]==0)ended[t]<=1;
 end
 if(ev_valid[c]&&ev_ready[c])begin
 busy[esel[c]]<=0;evlock[c]<=0;
 if(status[esel[c]]==6)cancel_inc=cancel_inc+1;
 end
 // Record both DMA failures and pre-DMA admission rejections. Two may
 // occur for one owner on the same edge; reserve two distinct history rows.
 history_inserts=0;
 if(ev_valid[c]&&ev_ready[c]&&iswrite[esel[c]]&&status[esel[c]]!=0)begin
  history_slot=retired_write_next[c];
  retired_write_identity[c*8+history_slot]<={request[esel[c]][151:136],request[esel[c]][127:0]};
  retired_write_valid[c*8+history_slot]<=1'b1;history_inserts=1;
 end
 if(rejected_write_valid&&rejected_write_owner==c)begin
  history_slot=retired_write_next[c]+history_inserts;
  retired_write_identity[c*8+history_slot]<=rejected_write_identity;
  retired_write_valid[c*8+history_slot]<=1'b1;history_inserts=history_inserts+1;
 end
 if(history_inserts!=0)retired_write_next[c]<=retired_write_next[c]+history_inserts;
 if(wr_valid[c]&&wr_ready[c]&&!retired_sink[c])begin
 regwr=wr_payload[c*322+:322];
 for(d=16;d<32;d=d+1)if(busy[d]&&owner[d]==c&&regwr[127:0]==request[d][127:0])begin
 nb=regwr[183:176];
 if(regwr[193:186]==6&&regwr[185]&&nb==0&&regwr[321:194]==0&&
    regwr[175:144]==inputbits[d]&&regwr[184]==(inputbits[d]==0))begin
 failed[d]<=1;status[d]<=6;ended[d]<=1;fill[d]<=0;
 end else if(nb>128||regwr[175:144]!=inputbits[d]||regwr[184]!=(inputbits[d]==0)||regwr[193:186]!=0||inputbits[d]+nb>totalbits[d]||regwr[185]!=(inputbits[d]+nb==totalbits[d]))begin
 failed[d]<=1;status[d]<=regwr[193:186]!=0?regwr[193:186]:8'd2;protocol_errors<=protocol_errors+1'b1;
 end else begin
 buffer[d]<=buffer[d]|(({896'b0,(regwr[321:194]&({128{1'b1}}>>(128-nb)))})<<fill[d]);
 fill[d]<=fill[d]+nb[10:0];inputbits[d]<=inputbits[d]+nb;ended[d]<=regwr[185];
 end
 end
 end
 end
 // External command and data are separately registered and held. A slot is
 // kept sent until BOTH handshakes and the DDR completion have occurred.
 if(ddr_valid&&ddr_ready)begin ddr_valid<=0;
 if(ddr_payload[39:32]==0)begin bus_read_bytes<=bus_read_bytes+64;owner_read_bus_bytes[command_owner]<=owner_read_bus_bytes[command_owner]+64;end
 end
 if(ddrw_valid&&ddrw_ready)begin
 ddrw_valid<=0;bus_write_bytes<=bus_write_bytes+64;owner_write_bus_bytes[data_owner]<=owner_write_bus_bytes[data_owner]+64;
 keep_bytes=0;for(c=0;c<64;c=c+1)if(ddrw_payload[544+c])keep_bytes=keep_bytes+1;
 owner_write_payload_bytes[data_owner]<=owner_write_payload_bytes[data_owner]+keep_bytes;
 end
 if((!ddr_valid||ddr_ready)&&(!ddrw_valid||ddrw_ready)&&!stop)begin
 q=-1;
 for(c=0;c<32;c=c+1)begin
 t=dma_rr+c;if(t>=32)t=t-32;
 if(q<0&&busy[t]&&!failed[t]&&!(cancel_valid&&request[t][95:0]==cancel_tag)&&!sent[t]&&!acknowledged[t]&&
 ((iswrite[t]&&(fill[t]>=512||(ended[t]&&fill[t]!=0)))||(!iswrite[t]&&totalbits[t]!=0&&outputbits[t]<totalbits[t])))q=t;
 end
 if(q>=0&&!wire_id_busy)begin
 sent[q]<=1;wireid[q]<=next_id;ddr_valid<=1;
 command_owner<=owner[q];
 ddr_payload<={request[q][31:0],32'd64,address[q],(iswrite[q]?8'd1:8'd0),next_id};
 if(iswrite[q])begin
 mk=64'hffffffffffffffff<<skip[q];
 if(fill[q]<512)mk=mk&(64'hffffffffffffffff>>(64-((fill[q]+7)>>3)));
 if(custom_line[q])mk=custom_keep[q];
 ddrw_payload<={8'b0,1'b1,mk,buffer[q][511:0],next_id};ddrw_valid<=1;
 data_owner<=owner[q];
 
 end
 next_id<=next_id==32'hffffffff ? 32'd1 : next_id+1'b1;dma_rr<=q==31?5'd0:q[4:0]+5'd1;
 end
 else if(q>=0&&wire_id_busy)next_id<=next_id==32'hffffffff ? 32'd1 : next_id+1'b1;
 end
 if(ddrr_valid)begin
 q=-1;for(c=0;c<32;c=c+1)if(busy[c]&&sent[c]&&wireid[c]==ddrr_payload[31:0])q=c;
 if(q<0)protocol_errors<=protocol_errors+1'b1;
 else begin
 sent[q]<=0;
 if(stop)busy[q]<=0;
 else if(failed[q])begin acknowledged[q]<=0;fill[q]<=0;end
 else if(ddrr_payload[616:609]!=0||!ddrr_payload[608])begin failed[q]<=1;status[q]<=5;end
 else if(iswrite[q])begin
 buffer[q]<=buffer[q]>>512;fill[q]<=fill[q]>512?fill[q]-11'd512:11'd0;skip[q]<=0;address[q]<=address[q]+64;
 end else begin
 nb=totalbits[q]-outputbits[q]-fill[q];amount=11'd512-{1'b0,skip[q],3'b0};if(nb<amount)amount=nb[10:0];
 buffer[q]<=buffer[q]|(({512'b0,ddrr_payload[543:32]}>>{skip[q],3'b0})<<fill[q]);fill[q]<=fill[q]+amount;
 acknowledged[q]<=fill[q]+amount>=128||fill[q]+amount>=totalbits[q]-outputbits[q];skip[q]<=0;address[q]<=address[q]+64;
 if((ddrr_payload[607:544]&(64'hffffffffffffffff>>(64-((amount+7)>>3))<<skip[q]))!=(64'hffffffffffffffff>>(64-((amount+7)>>3))<<skip[q]))begin failed[q]<=1;status[q]<=5;end
 end
 end
 end
 if(cancel_valid)for(c=0;c<32;c=c+1)if(busy[c]&&request[c][95:0]==cancel_tag)begin
 failed[c]<=1;status[c]<=6;acknowledged[c]<=0;fill[c]<=0;ended[c]<=1;
 end
 if(cancel_inc!=0)canceled_transactions<=canceled_transactions+cancel_inc;
 end
 end
endmodule

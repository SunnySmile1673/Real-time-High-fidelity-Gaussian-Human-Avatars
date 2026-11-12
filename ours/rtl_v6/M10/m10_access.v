// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_access #(parameter OWNERS=12)(
 input wire clk,rst_n,clear,input wire cancel_valid,input wire[95:0]cancel_tag,output reg cancel_busy,
 input wire[OWNERS-1:0]in_valid,output wire[OWNERS-1:0]in_ready,input wire[OWNERS*256-1:0]in_payload,
 output reg[OWNERS-1:0]dma_valid,input wire[OWNERS-1:0]dma_ready,output reg[OWNERS*256-1:0]dma_payload,output reg[OWNERS*32-1:0]dma_nbits,
 input wire[OWNERS-1:0]dma_event_valid,output reg[OWNERS-1:0]dma_event_ready,input wire[OWNERS*232-1:0]dma_event_payload,
 output wire[OWNERS-1:0]event_valid,input wire[OWNERS-1:0]event_ready,output wire[OWNERS*232-1:0]event_payload,
 output wire query_valid,input wire query_ready,output wire[255:0]query_payload,output wire[7:0]query_client,
 output wire rejected_write_valid,output wire[7:0]rejected_write_owner,output wire[143:0]rejected_write_identity,
 input wire result_valid,output wire result_ready,input wire[7:0]result_status,input wire result_wait,input wire[6:0]result_region,input wire[31:0]result_nbits,
 output wire acquire_valid,output wire[6:0]acquire_region,
 output reg complete_valid,input wire complete_ready,output reg[6:0]complete_region,output reg[231:0]complete_payload,output reg complete_write,
 input wire completion_valid,output wire completion_ready,input wire[231:0]completion_payload,
 output wire idle,output reg[31:0]protocol_errors
);
 wire[OWNERS-1:0]qv;reg[OWNERS-1:0]qr;wire[OWNERS*256-1:0]qp;
 genvar g;
 generate for(g=0;g<OWNERS;g=g+1)begin:queues
 wire[3:0]level;
 m10_fifo #(.W(256),.DEPTH(8)) requests(clk,rst_n,clear,in_valid[g]&&!clear,in_ready[g],in_payload[g*256+:256],qv[g],qr[g],qp[g*256+:256],level);
 end endgenerate
 reg[2:0]state;reg[7:0]owner,rr;reg[255:0]request;reg[6:0]region;reg[31:0]nbits;
 reg[7:0]queued_valid[0:OWNERS-1];reg[2:0]queue_wr[0:OWNERS-1],queue_rd[0:OWNERS-1];reg[95:0]queued_tag[0:OWNERS*8-1];
 reg[31:0]busy;reg[7:0]to[0:31];reg[6:0]tr[0:31];reg[255:0]tp[0:31];
 reg[OWNERS-1:0]error_valid;reg[231:0]error_payload[0:OWNERS-1];
 wire[OWNERS-1:0]cqv,cqr,cqi;wire[OWNERS*232-1:0]cqp;
 reg[OWNERS-1:0]cqpush;reg[OWNERS*232-1:0]cqdata;
 reg[OWNERS-1:0]event_lock,event_select;
 wire[OWNERS-1:0]select_error;
 generate for(g=0;g<OWNERS;g=g+1)begin:events
 wire[3:0]level;
 assign select_error[g]=event_lock[g]?event_select[g]:error_valid[g];
 assign event_valid[g]=select_error[g]?error_valid[g]:cqv[g];
 assign event_payload[g*232+:232]=select_error[g]?error_payload[g]:cqp[g*232+:232];
 assign cqr[g]=event_ready[g]&&!select_error[g];
 m10_fifo #(.W(232),.DEPTH(8)) completed(clk,rst_n,clear,cqpush[g],cqi[g],cqdata[g*232+:232],cqv[g],cqr[g],cqp[g*232+:232],level);
 end endgenerate
 function[7:0]client_id;input[7:0]channel;
 begin case(channel)0:client_id=1;1,5:client_id=2;2,8:client_id=6;3,10:client_id=8;4,12:client_id=9;6:client_id=4;7:client_id=5;9:client_id=7;default:client_id=0;endcase end endfunction
 integer i,j,k,chosen,free_slot,event_slot,event_owner;reg duplicate;
 reg completion_pending;reg[4:0]completing;reg[7:0]completion_owner;
 // A rejected address never creates a DMA slot. Export its exact data-token
 // identity so already-buffered producer words can retire without execution.
 assign rejected_write_valid=!clear&&request[135:128]==1&&
  ((state==2&&result_valid&&!result_wait&&result_status!=0)||
   (state==3&&cancel_valid&&request[95:0]==cancel_tag));
 assign rejected_write_owner=owner;
 assign rejected_write_identity={request[151:136],request[127:0]};
 assign query_valid=state==1&&!clear;assign query_payload=request;assign query_client=client_id(owner);
 assign result_ready=state==2;assign acquire_valid=state==3&&dma_valid[owner]&&dma_ready[owner]&&!clear;assign acquire_region=region;
 assign completion_ready=completion_pending&&cqi[completion_owner]&&!clear;
 assign idle=busy==0&&state==0&&!completion_pending&&!(|qv)&&!(|error_valid)&&!(|cqv);
 always @*begin
 cancel_busy=0;
 for(i=0;i<32;i=i+1)if(busy[i]&&tp[i][95:0]==cancel_tag)cancel_busy=1;
 for(i=0;i<OWNERS;i=i+1)for(k=0;k<8;k=k+1)if(queued_valid[i][k]&&queued_tag[i*8+k]==cancel_tag)cancel_busy=1;
 chosen=-1;free_slot=-1;event_slot=-1;event_owner=-1;duplicate=0;
 dma_valid=0;dma_payload=0;dma_nbits=0;dma_event_ready=0;
 complete_valid=0;complete_region=0;complete_payload=0;complete_write=0;cqpush=0;cqdata=0;
 for(i=0;i<32;i=i+1)if(!busy[i]&&free_slot<0)free_slot=i;
 for(i=0;i<OWNERS;i=i+1)begin
 j=rr+i;if(j>=OWNERS)j=j-OWNERS;
 if(chosen<0&&qv[j]&&!error_valid[j])chosen=j;
 end
 for(i=0;i<32;i=i+1)if(busy[i]&&to[i]==owner&&(tp[i][127:0]==request[127:0]||(tp[i][95:0]==request[95:0]&&tp[i][151:136]==request[151:136]&&tp[i][215:152]==request[215:152]&&tp[i][247:216]==request[247:216])))duplicate=1;
 if(state==3&&free_slot>=0&&!duplicate&&!clear&&!(cancel_valid&&request[95:0]==cancel_tag))begin
 dma_valid[owner]=1;dma_payload[owner*256+:256]=request;dma_nbits[owner*32+:32]=nbits;

 end

 if(!completion_pending&&!clear)begin
 for(i=0;i<OWNERS;i=i+1)if(dma_event_valid[i]&&event_owner<0)begin
 for(k=0;k<32;k=k+1)if(busy[k]&&to[k]==i&&tp[k][95:0]==dma_event_payload[i*232+:96]&&
 {16'b0,tp[k][151:136]}==dma_event_payload[i*232+96+:32]&&tp[k][215:152]==dma_event_payload[i*232+168+:64]&&tp[k][247:216]==dma_event_payload[i*232+136+:32])begin event_slot=k;event_owner=i;end
 end
 if(event_slot>=0)begin
 complete_valid=1;complete_region=tr[event_slot];complete_payload=dma_event_payload[event_owner*232+:232];complete_write=tp[event_slot][135:128]==1;
 dma_event_ready[event_owner]=complete_ready;
 end
 end
 if(completion_valid&&completion_pending&&!clear)begin cqpush[completion_owner]=1;cqdata[completion_owner*232+:232]=completion_payload;end
 end
 always @*begin
qr=0;
if(state==3&&free_slot>=0&&!duplicate&&!clear)qr[owner]=dma_ready[owner];
if(state==2&&result_valid&&!result_wait&&result_status!=0)qr[owner]=1;
 if(state==3&&cancel_valid&&request[95:0]==cancel_tag)qr[owner]=1;
end
always @(posedge clk)begin
 if(!rst_n||clear)begin state<=0;rr<=0;busy<=0;error_valid<=0;event_lock<=0;completion_pending<=0;protocol_errors<=0;
 for(i=0;i<OWNERS;i=i+1)begin queued_valid[i]<=0;queue_wr[i]<=0;queue_rd[i]<=0;end
 end
 else begin
 for(i=0;i<OWNERS;i=i+1)begin
 if(in_valid[i]&&in_ready[i])begin queued_valid[i][queue_wr[i]]<=1;queued_tag[i*8+queue_wr[i]]<=in_payload[i*256+:96];queue_wr[i]<=queue_wr[i]+1'b1;end
 if(qv[i]&&qr[i])begin queued_valid[i][queue_rd[i]]<=0;queue_rd[i]<=queue_rd[i]+1'b1;end
 if(event_valid[i])begin event_lock[i]<=!event_ready[i];event_select[i]<=select_error[i];end
 if(event_valid[i]&&event_ready[i]&&select_error[i])error_valid[i]<=0;
 end
 case(state)
 0:if(chosen>=0&&free_slot>=0)begin owner<=chosen;request<=qp[chosen*256+:256];state<=1;end
 1:if(query_valid&&query_ready)state<=2;
 2:if(result_valid)begin
 if(result_wait)begin rr<=owner==OWNERS-1?0:owner+1'b1;state<=0;end
 else if(result_status!=0)begin
 error_valid[owner]<=1;error_payload[owner]<={request[215:152],request[247:216],result_status,16'b0,request[151:136],request[95:0]};
 rr<=owner==OWNERS-1?0:owner+1'b1;state<=0;
 end else begin region<=result_region;nbits<=result_nbits;state<=3;end
 end
 3:if(cancel_valid&&request[95:0]==cancel_tag)begin
 error_valid[owner]<=1;error_payload[owner]<={request[215:152],request[247:216],8'd6,16'b0,request[151:136],request[95:0]};state<=0;rr<=owner==OWNERS-1?0:owner+1'b1;
 end else if(acquire_valid)begin
 busy[free_slot]<=1;to[free_slot]<=owner;tr[free_slot]<=region;tp[free_slot]<=request;
 rr<=owner==OWNERS-1?0:owner+1'b1;state<=0;
 end
 default:state<=0;
 endcase
 if(complete_valid&&complete_ready)begin completion_pending<=1;completing<=event_slot;completion_owner<=event_owner;end
 if(completion_valid&&completion_ready)begin busy[completing]<=0;completion_pending<=0;end
 end
 end
endmodule

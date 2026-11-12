// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_leases #(parameter ENTRIES=128)(
 input wire clk,rst_n,clear,
 input wire request_valid,output wire request_ready,input wire[255:0]request_payload,
 input wire write_valid,input wire write_ready,input wire[321:0]write_payload,
 input wire event_valid,input wire event_ready,input wire[231:0]event_payload,
 input wire release_valid,input wire[231:0]release_payload,
 input wire retire_valid,input wire[95:0]retire_tag,
 input wire query_valid,input wire[255:0]query_payload,output reg conflict,
 output reg[31:0]protocol_errors
);
 reg[ENTRIES-1:0]valid,active,first_seen,complete;
 reg[95:0]tag[0:ENTRIES-1];reg[31:0]txn[0:ENTRIES-1],length[0:ENTRIES-1];
 reg[63:0]descriptor[0:ENTRIES-1],start[0:ENTRIES-1];
 integer i,free_slot,write_slot,event_slot;reg[64:0]range_start,range_end;
 wire first_take=write_valid&&write_ready&&write_payload[143:128]==17&&write_slot>=0&&
  write_payload[175:144]==0&&write_payload[183:176]==128;
 wire last_take=write_valid&&write_ready&&write_payload[143:128]==17&&write_slot>=0&&
  write_payload[175:144]==128&&write_payload[183:176]==128&&write_payload[185]&&first_seen[write_slot];
 reg finish_pending;
 reg [7:0] finish_slot;
 reg [95:0] finish_tag;
 reg [127:0] finish_identity;
 wire [95:0] first_q;
 wire [64:0] finish_end={1'b0,first_q[95:32]}+({33'b0,first_q[31:0]}<<3);
 wire finish_live=finish_pending&&valid[finish_slot]&&{txn[finish_slot],tag[finish_slot]}==finish_identity;
 skegs_sram #(.WIDTH(96),.DEPTH(ENTRIES),.AW(8),.PW(64),.PD(128),.PA(7)) first_word(
  .clk(clk),.re(rst_n&&!clear&&last_take),.ra(write_slot[7:0]),.q(first_q),
  .we(rst_n&&!clear&&first_take),.wa(write_slot[7:0]),.d(write_payload[321:226]));
 assign request_ready=free_slot>=0;
 always @*begin
 free_slot=-1;write_slot=-1;event_slot=-1;conflict=0;
 for(i=0;i<ENTRIES;i=i+1)begin
 if(!valid[i]&&free_slot<0)free_slot=i;
 if(valid[i]&&tag[i]==write_payload[95:0]&&txn[i]==write_payload[127:96])write_slot=i;
 if(valid[i]&&tag[i]==event_payload[95:0]&&descriptor[i]==event_payload[231:168])event_slot=i;
 if(valid[i]&&active[i]&&query_valid&&query_payload[135:128]==1&&query_payload[215:152]<start[i]+length[i]&&start[i]<({1'b0,query_payload[215:152]}+query_payload[247:216]))conflict=1;
 end
 end
 always @(posedge clk)begin
 if(!rst_n||clear)begin valid<=0;active<=0;first_seen<=0;complete<=0;protocol_errors<=0;finish_pending<=0;end
 else begin
 if(request_valid&&request_ready)begin
 valid[free_slot]<=1;active[free_slot]<=0;first_seen[free_slot]<=0;complete[free_slot]<=0;
 tag[free_slot]<=request_payload[95:0];txn[free_slot]<=request_payload[127:96];descriptor[free_slot]<=request_payload[215:152];
 end
 finish_pending<=last_take;
 if(last_take)begin
  finish_slot<=write_slot;finish_tag<=write_payload[321:226];finish_identity<=write_payload[127:0];
 end
 if(first_take)first_seen[write_slot]<=1;
 if(finish_live)begin
  if(finish_end[64]||first_q[31:0]>32'h1fffffff||finish_tag!=tag[finish_slot])
   protocol_errors<=protocol_errors+1'b1;
  start[finish_slot]<=first_q[95:32];length[finish_slot]<=first_q[31:0]<<3;complete[finish_slot]<=1;
 end
 if(event_valid&&event_ready&&event_payload[127:96]==17&&event_slot>=0)begin
 if(event_payload[135:128]==0&&((finish_live&&event_slot==finish_slot)?(first_q[28:0]!=0):(complete[event_slot]&&length[event_slot]!=0)))active[event_slot]<=1;
 else begin valid[event_slot]<=0;active[event_slot]<=0;end
 end
 for(i=0;i<ENTRIES;i=i+1)begin
 if(release_valid&&release_payload[127:96]==17&&release_payload[135:128]==0&&tag[i]==release_payload[95:0]&&descriptor[i]==release_payload[231:168])begin valid[i]<=0;active[i]<=0;end
 if(retire_valid&&tag[i]==retire_tag)begin valid[i]<=0;active[i]<=0;end
 end
 end
 end
endmodule

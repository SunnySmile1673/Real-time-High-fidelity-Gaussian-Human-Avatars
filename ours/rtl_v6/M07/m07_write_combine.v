// Fixed V7 T3_Q500 production module; see external release documentation.
module m07_write_combine (
 input wire clk,rst_n,cancel,drain,
 input wire in_valid,output wire in_ready,input wire[63:0]in_addr,in_key,
 output wire out_valid,input wire out_ready,output reg[63:0]out_addr,
 output reg[127:0]out_data,output reg[7:0]out_nbits,
 output wire empty,output reg duplicate_error
);
 reg[127:0]payload[0:511];
 reg[50:0]tag[0:511];
 reg[1:0]mask[0:511];
 reg[9:0]line_count;reg slot_valid,drained;
 reg[8:0]slot_index,scan;reg[63:0]slot_addr,slot_key;
 reg[127:0]rd_data;reg[50:0]rd_tag;reg[1:0]rd_mask,scan_state;
 reg bp_valid;reg[8:0]bp_index;reg[127:0]bp_data;reg[50:0]bp_tag;reg[1:0]bp_mask;
 wire[8:0]lookup_index=scan_state==2?scan:slot_index;
 wire[127:0]old_data=bp_valid&&bp_index==lookup_index?bp_data:rd_data;
 wire[50:0]old_tag=bp_valid&&bp_index==lookup_index?bp_tag:rd_tag;
 wire[1:0]old_mask=bp_valid&&bp_index==lookup_index?bp_mask:rd_mask;
 wire same_tag=old_tag==slot_addr[63:13];
 wire duplicate=slot_valid&&same_tag&&(slot_addr[3]?old_mask[1]:old_mask[0]);
 wire pair=slot_valid&&same_tag&&(slot_addr[3]?old_mask==1:old_mask==2);
 wire evict=slot_valid&&old_mask!=0&&!same_tag;
 wire slot_output=slot_valid&&(pair||evict);
 wire scan_output=scan_state==2&&old_mask!=0;
 assign out_valid=(slot_output||scan_output)&&!cancel;
 wire process_slot=slot_valid&&(!slot_output||out_ready)&&!cancel;
 assign in_ready=!drain&&!cancel&&scan_state==0&&(!slot_valid||process_slot);
 assign empty=line_count==0&&!slot_valid&&scan_state==0;
 reg write_en;reg[8:0]write_index;reg[127:0]write_data;reg[50:0]write_tag;reg[1:0]write_mask;
 wire[127:0]new_pair=slot_addr[3]?{slot_key,old_data[63:0]}:{old_data[127:64],slot_key};
 wire read_en=(in_valid&&in_ready)||scan_state==1;
 wire[8:0]read_index=scan_state==1?scan:in_addr[12:4];
 always @*begin
  out_addr=0;out_data=0;out_nbits=64;
  write_en=0;write_index=slot_index;write_data=0;write_tag=slot_addr[63:13];write_mask=0;
  if(slot_output||scan_output)begin
   out_addr={old_tag,lookup_index,4'b0};
   if(pair&&!scan_output)begin out_nbits=128;out_data=new_pair;end
   else if(old_mask[0])out_data={64'b0,old_data[63:0]};
   else begin out_addr={old_tag,lookup_index,1'b1,3'b0};out_data={64'b0,old_data[127:64]};end
  end
  if(process_slot)begin
   write_en=1;
   if(!pair)begin
    write_data=slot_addr[3]?{slot_key,64'b0}:{64'b0,slot_key};write_mask=slot_addr[3]?2:1;
   end
  end
  if(scan_state==2&&(!scan_output||out_ready)&&!cancel)begin
   write_en=1;write_index=scan;write_data=0;write_mask=0;write_tag=old_tag;
  end
 end
 always @(posedge clk)begin
  if(read_en)begin rd_data<=payload[read_index];rd_tag<=tag[read_index];rd_mask<=mask[read_index];end
  if(write_en)begin payload[write_index]<=write_data;tag[write_index]<=write_tag;end
 end
 integer k;
 always @(posedge clk)begin
  if(!rst_n||cancel)begin
   line_count<=0;slot_valid<=0;bp_valid<=0;scan_state<=0;scan<=0;duplicate_error<=0;drained<=0;
   for(k=0;k<512;k=k+1)mask[k]<=0;
  end else begin
   if(write_en)begin
    mask[write_index]<=write_mask;bp_valid<=1;bp_index<=write_index;bp_data<=write_data;bp_tag<=write_tag;bp_mask<=write_mask;
   end
   if(process_slot)begin
    slot_valid<=0;
    if(old_mask==0)line_count<=line_count+1'b1;
    else if(pair)line_count<=line_count-1'b1;
    if(duplicate)duplicate_error<=1;
   end
   if(in_valid&&in_ready)begin slot_valid<=1;slot_index<=in_addr[12:4];slot_addr<=in_addr;slot_key<=in_key;drained<=0;end
   if(!drain)drained<=0;
   if(drain&&!drained&&!slot_valid&&scan_state==0)begin
    if(line_count==0)drained<=1;else begin scan<=0;scan_state<=1;end
   end
   if(scan_state==1)scan_state<=2;
   if(scan_state==2&&(!scan_output||out_ready))begin
    if(old_mask!=0)line_count<=line_count-1'b1;
    if(scan==511)begin scan_state<=0;drained<=1;end
    else begin scan<=scan+1'b1;scan_state<=1;end
   end
  end
 end
endmodule

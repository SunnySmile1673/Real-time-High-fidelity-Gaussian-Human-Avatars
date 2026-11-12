// Fixed V7 T3_Q500 production module; see external release documentation.
module m07_write_combine64(
 input clk,rst_n,cancel,drain,
 input in_valid,output in_ready,input [63:0] in_addr,in_key,
 output out_valid,input out_ready,output reg [63:0] out_addr,
 output reg [511:0] out_data,output reg [9:0] out_nbits,
 output empty,output reg duplicate_error);
 // Payload in hard macros; control tags and masks remain registers.
 reg [50:0] tag[0:127];reg [7:0] mask[0:127];
 reg [7:0] line_count;reg slot_valid,drained;reg [6:0] slot_index,scan;
 reg [63:0] slot_addr,slot_key;reg [1:0] scan_state;
 wire [511:0] rd_data;reg [50:0] rd_tag;reg [7:0] rd_mask;
 reg bp_valid;reg [6:0] bp_index;reg [511:0] bp_data;reg [50:0] bp_tag;reg [7:0] bp_mask;
 wire [6:0] lookup_index=scan_state==2?scan:slot_index;
 wire [511:0] old_data=bp_valid&&bp_index==lookup_index?bp_data:rd_data;
 wire [50:0] old_tag=bp_valid&&bp_index==lookup_index?bp_tag:rd_tag;
 wire [7:0] old_mask=bp_valid&&bp_index==lookup_index?bp_mask:rd_mask;
 wire same_tag=old_tag==slot_addr[63:13];
 wire duplicate=slot_valid&&same_tag&&old_mask[slot_addr[5:3]];
 wire evict=slot_valid&&old_mask!=0&&!same_tag;
 reg [511:0] new_data;reg [7:0] new_mask,run_mask;
 integer first_key,run_length,i;reg run_ended;
 always @*begin
  new_data=(same_tag&&old_mask!=0)?old_data:512'b0;
  new_mask=(same_tag&&old_mask!=0)?old_mask:8'b0;
  if(!duplicate)begin new_data[slot_addr[5:3]*64+:64]=slot_key;new_mask[slot_addr[5:3]]=1;end
  first_key=0;run_length=0;run_ended=0;run_mask=0;
  for(i=7;i>=0;i=i-1)if(old_mask[i])first_key=i;
  for(i=0;i<8;i=i+1)if(i>=first_key)begin
   if(old_mask[i]&&!run_ended)begin run_length=run_length+1;run_mask[i]=1;end
   else run_ended=1;
  end
 end
 wire full_line=slot_valid&&!evict&&!duplicate&&new_mask==8'hff;
 wire scan_output=scan_state==2&&old_mask!=0;
 assign out_valid=(full_line||evict||scan_output)&&!cancel;
 wire process_slot=slot_valid&&!evict&&(!full_line||out_ready)&&!cancel;
 assign in_ready=!drain&&!cancel&&scan_state==0&&(!slot_valid||process_slot);
 assign empty=line_count==0&&!slot_valid&&scan_state==0;
 reg write_en;reg [6:0] write_index;reg [511:0] write_data;reg [50:0] write_tag;reg [7:0] write_mask;
 wire read_en=(in_valid&&in_ready)||scan_state==1;
 wire [6:0] read_index=scan_state==1?scan:in_addr[12:6];
 always @*begin
  out_addr={old_tag,lookup_index,6'b0}+first_key*8;
  out_data=old_data>>(first_key*64);out_nbits=run_length*64;
  if(full_line)begin out_addr={slot_addr[63:6],6'b0};out_data=new_data;out_nbits=512;end
  write_en=0;write_index=slot_index;write_data=new_data;write_tag=slot_addr[63:13];write_mask=new_mask;
  if(process_slot)begin write_en=1;if(full_line)write_mask=0;end
  if((evict||scan_output)&&out_ready&&!cancel)begin
   write_en=1;write_index=lookup_index;write_data=old_data;write_tag=old_tag;write_mask=old_mask&~run_mask;
  end
 end
 always @(posedge clk)begin
  if(read_en)begin rd_tag<=tag[read_index];rd_mask<=mask[read_index];end
  if(write_en)begin tag[write_index]<=write_tag;end
 end
 skegs_sram #(.WIDTH(512),.DEPTH(128),.AW(7),.PW(64),.PD(128),.PA(7)) payload_sram(
 .clk(clk),.re(read_en),.ra(read_index),.q(rd_data),.we(write_en),.wa(write_index),.d(write_data));
 integer k;
 always @(posedge clk)begin
  if(!rst_n||cancel)begin
   line_count<=0;slot_valid<=0;bp_valid<=0;scan_state<=0;scan<=0;duplicate_error<=0;drained<=0;
   for(k=0;k<128;k=k+1)mask[k]<=0;
  end else begin
   if(write_en)begin mask[write_index]<=write_mask;bp_valid<=1;bp_index<=write_index;bp_data<=write_data;bp_tag<=write_tag;bp_mask<=write_mask;end
   if(process_slot)begin
    slot_valid<=0;
    if(old_mask==0&&write_mask!=0)line_count<=line_count+1'b1;
    else if(old_mask!=0&&write_mask==0)line_count<=line_count-1'b1;
    if(duplicate)duplicate_error<=1;
   end
   if(evict&&out_ready&&write_mask==0)line_count<=line_count-1'b1;
   if(in_valid&&in_ready)begin slot_valid<=1;slot_index<=in_addr[12:6];slot_addr<=in_addr;slot_key<=in_key;drained<=0;end
   if(!drain)drained<=0;
   if(drain&&!drained&&!slot_valid&&scan_state==0)begin
    if(line_count==0)drained<=1;else begin scan<=0;scan_state<=1;end
   end
   if(scan_state==1)scan_state<=2;
   if(scan_state==2&&(!scan_output||out_ready))begin
    if(scan_output&&write_mask==0)line_count<=line_count-1'b1;
    if(!scan_output||write_mask==0)begin
     if(scan==127)begin scan_state<=0;drained<=1;end
     else begin scan<=scan+1'b1;scan_state<=1;end
    end
   end
  end
 end
endmodule

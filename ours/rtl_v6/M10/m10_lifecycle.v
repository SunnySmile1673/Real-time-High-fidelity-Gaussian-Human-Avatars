// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_lifecycle #(parameter INITIAL_LOCAL=0)(
 input wire clk,rst_n,clear,input wire model_ready,
 input wire i0310_valid,output wire i0310_ready,input wire[409:0]i0310_payload,
 output wire i1003_valid,input wire i1003_ready,output wire[231:0]i1003_payload,
 input wire repair_valid,output wire repair_ready,input wire[511:0]repair_payload,
 output reg repair_result_valid,input wire repair_result_ready,output reg[231:0]repair_result_payload,
 output wire binding_valid,input wire binding_ready,output wire[95:0]binding_tag,output reg[15:0]binding_selector,
 input wire binding_result_valid,output wire binding_result_ready,input wire[7:0]binding_status,input wire[511:0]binding_record,
 output wire fence_valid,input wire fence_ready,output wire[95:0]fence_tag,output wire[1:0]fence_mode,
 input wire fence_result_valid,output wire fence_result_ready,input wire fence_drained,fence_visible,
 output wire cancel_valid,output wire[95:0]cancel_tag,input wire cancel_busy,input wire cancel_recorded,
 output reg cancel5_valid,input wire cancel5_ready,output reg[409:0]cancel5_payload,
 output reg cancel9_valid,input wire cancel9_ready,output reg[409:0]cancel9_payload,
 input wire notice_valid,output wire notice_ready,input wire[231:0]notice_payload,
 input wire fault_valid,output wire fault_ready,input wire[231:0]fault_payload,
 output reg host_valid,input wire host_ready,output reg[231:0]host_payload,
 input wire host_committed,input wire[231:0]host_commit_payload,
 output reg image_cfg_valid,input wire image_cfg_ready,output reg[511:0]image_cfg_payload,
 input wire image_done_valid,output wire image_done_ready,input wire[231:0]image_done_payload,
 output reg frame5_valid,input wire frame5_ready,output reg[409:0]frame5_payload,
 output reg frame9_valid,input wire frame9_ready,output reg[409:0]frame9_payload,
 output reg retire_valid,output reg[95:0]retire_tag,
 input wire[95:0]access_tag,output reg[1:0]access_anchor_mask,
 input wire[95:0]completion_tag,output reg[1:0]completion_anchor_mask,
 output wire[31:0]anchor_local0,anchor_local1,output wire[3:0]frame_occupied,
 output wire[5:0]pin_valid,output wire[575:0]pin_tags,
 output reg[31:0]next_delivery,output reg[31:0]protocol_errors
);
 localparam FREE=0,BUILDING=1,VALID=2,RETIRING=3,INVALID=4;
 reg[2:0]as[0:1];reg[31:0]ae[0:1],al[0:1],at[0:1];reg[15:0]ar[0:1];
 reg[3:0]cv,bound,failed,drained,repairing,upstream_ok,sort_ok,image_ok,reported,released;
 reg[31:0]ce[0:3],cl[0:3],ct[0:3],trigger[0:3],pixels[0:3];
 reg[63:0]image_base[0:3];reg[1:0]amask[0:3];reg[409:0]original[0:3];
 reg[7:0]state;reg[409:0]cmd;reg[1:0]frame;reg slot;
 reg[31:0]task_highwater;
 reg[3:0]bind_step;reg[63:0]net_base,world_base,geometry_base;reg[31:0]net_bytes,geometry_bytes;
 reg normal_valid;wire normal_ready;reg[231:0]normal_payload;
 reg cancel_event_valid;wire cancel_event_ready;reg[231:0]cancel_event;
 reg post_valid;wire post_ready;reg[231:0]post_payload;
 wire[2:0]merge_ready;
 m10_event_merge #(.INPUTS(3)) reports(clk,rst_n,clear,{post_valid,cancel_event_valid,normal_valid},merge_ready,{post_payload,cancel_event,normal_payload},i1003_valid,i1003_ready,i1003_payload);
 assign normal_ready=merge_ready[0];assign cancel_event_ready=merge_ready[1];assign post_ready=merge_ready[2];
 wire nv,kv;reg nr,kr;wire[409:0]np,kp;wire ns,ks;wire[3:0]nl;wire[1:0]kl;
 m10_fifo #(.W(410),.DEPTH(8)) normal_commands(clk,rst_n,clear,i0310_valid&&i0310_payload[7:0]!=9,ns,i0310_payload,nv,nr,np,nl);
 m10_fifo #(.W(410),.DEPTH(2)) cancellations(clk,rst_n,clear,i0310_valid&&i0310_payload[7:0]==9,ks,i0310_payload,kv,kr,kp,kl);
 assign i0310_ready=!clear&&(i0310_payload[7:0]==9?ks:ns);
 reg[3:0]cancel_state,cancel_work;reg[95:0]cancel_identity;reg[7:0]cancel_reason;
 reg[1:0]cancel_frame;reg cancel_has_frame;reg ack5,ack9;
 reg[2:0]fence_owner;reg fence_inflight;reg[1:0]host_state,host_frame;
 reg[1:0]anchor_notice;reg post_image;reg[231:0]committed_image;
 integer i,j,free_frame,found_frame,normal_frame,left_slot,right_slot,notice_frame,repair_frame,fault_frame;
 integer delta0,delta1;reg[1:0]dependencies;reg[31:0]combined_count;
 wire[95:0]cmd_tag={cmd[207:176],cmd[79:48],cmd[175:144]};
 assign anchor_local0=al[0];assign anchor_local1=al[1];assign frame_occupied=cv;
 genvar pin;
 generate for(pin=0;pin<4;pin=pin+1)begin:frame_pins
 assign pin_valid[pin]=cv[pin]&&(!failed[pin]||!drained[pin]);assign pin_tags[pin*96+:96]={ct[pin],cl[pin],ce[pin]};
 end for(pin=0;pin<2;pin=pin+1)begin:anchor_pins
 assign pin_valid[pin+4]=as[pin]!=FREE&&as[pin]!=INVALID;assign pin_tags[(pin+4)*96+:96]={at[pin],al[pin],ae[pin]};
 end endgenerate
 assign cancel_valid=cancel_state>=1&&cancel_state<=5;
 assign cancel_tag=cancel_identity;
 assign binding_valid=state==2;assign binding_tag=cmd_tag;assign binding_result_ready=state==3;
 assign fence_valid=!fence_inflight&&(cancel_state==4||state==9||host_state==1);
 assign fence_tag=cancel_state==4?cancel_identity:state==9?cmd_tag:{ct[host_frame],cl[host_frame],ce[host_frame]};
 assign fence_mode=cancel_state==4?2'd0:state==9&&cmd[7:0]==7?(cmd[377]?2'd1:2'd2):2'd0;
 assign fence_result_ready=fence_inflight;
 assign repair_ready=state==0&&cancel_state==0&&!repair_result_valid&&!normal_valid&&!post_valid;
 assign notice_ready=1'b1;assign image_done_ready=1'b1;
 assign fault_ready=cancel_state==0&&!host_valid&&!cancel_event_valid;
 function[231:0]event_for;
 input[95:0]identity;input[31:0]object;input[7:0]status;input[31:0]count;input[63:0]reference;
 begin event_for={reference,count,status,object,identity};end endfunction
 function[409:0]command_for;
 input[409:0]source;input[7:0]op;input[63:0]base;input[31:0]count;
 reg[409:0]c;
 begin c=source;c[7:0]=op;c[15:8]=1;c[345:282]=base;c[377:346]=count;
 if(op==13||op==9)c[409:378]=32'h4d350301;command_for=c;end endfunction
 always @*begin
 free_frame=-1;found_frame=-1;normal_frame=-1;left_slot=-1;right_slot=-1;notice_frame=-1;repair_frame=-1;fault_frame=-1;dependencies=0;
 for(i=0;i<4;i=i+1)begin
 if(!cv[i]&&free_frame<0)free_frame=i;
 if(cv[i]&&ce[i]==cmd[175:144]&&cl[i]==cmd[79:48]&&ct[i]==cmd[207:176])found_frame=i;
 if(cv[i]&&ce[i]==np[175:144]&&cl[i]==np[79:48]&&ct[i]==np[207:176])normal_frame=i;
 if(cv[i]&&{ct[i],cl[i],ce[i]}==notice_payload[95:0])notice_frame=i;
 if(cv[i]&&ce[i]==repair_payload[95:64]&&cl[i]==repair_payload[127:96]&&failed[i]&&drained[i])repair_frame=i;
 if(cv[i]&&{ct[i],cl[i],ce[i]}==fault_payload[95:0])fault_frame=i;
 end
 for(i=0;i<2;i=i+1)begin
 if(as[i]==VALID&&ae[i]==cmd[175:144]&&al[i]==cmd[239:208])left_slot=i;
 if(as[i]==VALID&&ae[i]==cmd[175:144]&&al[i]==cmd[271:240])right_slot=i;
 end
 if(cmd[280]&&left_slot>=0)dependencies[left_slot]=1;
 if(cmd[281]&&right_slot>=0)dependencies[right_slot]=1;
 access_anchor_mask=0;completion_anchor_mask=0;
 for(i=0;i<4;i=i+1)begin
 if(cv[i]&&!failed[i]&&{ct[i],cl[i],ce[i]}==access_tag)access_anchor_mask=amask[i];
 if(cv[i]&&!failed[i]&&{ct[i],cl[i],ce[i]}==completion_tag)completion_anchor_mask=amask[i];
 end
 nr=state==0&&nv&&!repair_valid&&!normal_valid&&cancel_state==0&&
 !(np[7:0]==7&&!np[377]&&!np[376]&&normal_frame<0&&free_frame<0&&np[207:176]>task_highwater)&&
 !(np[7:0]==6&&normal_frame<0&&free_frame<0&&np[207:176]>task_highwater);
 kr=cancel_state==0&&kv&&!cancel_event_valid&&!host_valid&&!fault_valid;
 case(bind_step)
 0:binding_selector=13;1:binding_selector=5;2:binding_selector=9;
 3:binding_selector=6;4:binding_selector=16'h0104;default:binding_selector=4;
 endcase
 end
 task normal_reply;
 input[31:0]object;input[7:0]status;input[31:0]count;input[63:0]reference;
 begin normal_valid<=1;normal_payload<=event_for(cmd_tag,object,status,count,reference);end
 endtask
 task anchor_update;
 input integer a;
 begin anchor_notice[a]<=1;end
 endtask
 integer f,a,chosen_cancel;reg[7:0]error;reg[95:0]id;reg[409:0]cc;
 always @(posedge clk)begin
 if(!rst_n||clear)begin
 cv<=0;bound<=0;failed<=0;drained<=0;repairing<=0;upstream_ok<=0;sort_ok<=0;image_ok<=0;reported<=0;released<=0;
 state<=0;normal_valid<=0;cancel_event_valid<=0;post_valid<=0;host_valid<=0;repair_result_valid<=0;
 cancel_state<=0;cancel_work<=0;cancel5_valid<=0;cancel9_valid<=0;frame5_valid<=0;frame9_valid<=0;image_cfg_valid<=0;
 fence_inflight<=0;host_state<=0;anchor_notice<=0;post_image<=0;retire_valid<=0;next_delivery<=INITIAL_LOCAL;protocol_errors<=0;task_highwater<=0;
 for(a=0;a<2;a=a+1)begin as[a]<=FREE;ar[a]<=0;ae[a]<=0;al[a]<=0;at[a]<=0;end
 end else begin
 delta0=0;delta1=0;retire_valid<=0;
 if(normal_valid&&normal_ready)normal_valid<=0;
 if(cancel_event_valid&&cancel_event_ready)cancel_event_valid<=0;
 if(post_valid&&post_ready)post_valid<=0;
 if(host_valid&&host_ready)host_valid<=0;
 if(repair_result_valid&&repair_result_ready)repair_result_valid<=0;
 if(cancel5_valid&&cancel5_ready)cancel5_valid<=0;
 if(cancel9_valid&&cancel9_ready)cancel9_valid<=0;
 if(frame5_valid&&frame5_ready)frame5_valid<=0;
 if(frame9_valid&&frame9_ready)frame9_valid<=0;
 if(image_cfg_valid&&image_cfg_ready)image_cfg_valid<=0;
 if(notice_valid&&notice_ready)begin
 if(notice_payload[135:128]==6&&notice_payload[167:136]==32'hffffffff&&notice_payload[95:0]==cancel_identity)begin
 if(notice_payload[127:96]==16)ack5<=1;
 if(notice_payload[127:96]==13)ack9<=1;
 end else if(notice_frame>=0&&notice_payload[127:96]==9&&notice_payload[135:128]==0)sort_ok[notice_frame]<=1;
 end
 if(image_done_valid&&image_done_ready)begin
 f=-1;for(a=0;a<4;a=a+1)if(cv[a]&&{ct[a],cl[a],ce[a]}==image_done_payload[95:0])f=a;
 if(f>=0&&!failed[f]&&image_done_payload[135:128]==0&&image_done_payload[167:136]==pixels[f]&&image_done_payload[231:168]==image_base[f])image_ok[f]<=1;
 end
 // HOST publication feedback, rather than pixel completion, advances order.
 if(host_committed)begin
 f=-1;for(a=0;a<4;a=a+1)if(cv[a]&&{ct[a],cl[a],ce[a]}==host_commit_payload[95:0])f=a;
 if(f>=0&&cl[f]==next_delivery&&reported[f]&&!failed[f])begin
 cv[f]<=0;next_delivery<=next_delivery+1'b1;post_image<=1;committed_image<=host_commit_payload;
 retire_valid<=1;retire_tag<=host_commit_payload[95:0];
 if(!released[f])begin
 if(amask[f][0])begin delta0=delta0-1;anchor_notice[0]<=1;end
 if(amask[f][1])begin delta1=delta1-1;anchor_notice[1]<=1;end
 released[f]<=1;
 end
 end else protocol_errors<=protocol_errors+1'b1;
 end
 if(!post_valid)begin
 if(post_image)begin post_valid<=1;post_payload<=committed_image;post_image<=0;end
 else if(anchor_notice[0])begin post_valid<=1;post_payload<=event_for({at[0],al[0],ae[0]},12,0,{ar[0],13'b0,as[0]},0);anchor_notice[0]<=0;end
 else if(anchor_notice[1])begin post_valid<=1;post_payload<=event_for({at[1],al[1],ae[1]},12,0,{ar[1],13'b0,as[1]},0);anchor_notice[1]<=0;end
 end
 if(repair_valid&&repair_ready)begin
 error=0;
 if(repair_payload[63:48]!=5||repair_frame<0||repair_payload[159:128]==32'hffffffff)error=2;
 else if(repair_payload[159:128]==ct[repair_frame]||repair_payload[159:128]<=task_highwater)error=2;
 if(error==0)begin
 ct[repair_frame]<=repair_payload[159:128];repairing[repair_frame]<=1;reported[repair_frame]<=0;
 task_highwater<=repair_payload[159:128];
 normal_valid<=1;normal_payload<=event_for(repair_payload[159:64],0,0,2,repair_payload[255:192]);
 end
 repair_result_valid<=1;repair_result_payload<=event_for(repair_payload[159:64],0,error,64,repair_payload[255:192]);
 end
 case(state)
 0:if(nv&&nr)begin cmd<=np;slot<=np[50];frame<=normal_frame>=0?normal_frame:free_frame;state<=1;end
 1:if(!normal_valid)begin
 if(!model_ready)begin normal_reply(0,2,0,0);state<=0;end
 else if((cmd[7:0]==6||(cmd[7:0]==7&&!cmd[377]&&!cmd[376]))&&
 (cmd[207:176]==32'hffffffff||(found_frame<0&&cmd[207:176]<=task_highwater)||(found_frame>=0&&failed[found_frame]&&!repairing[found_frame])))begin
 normal_reply(0,6,0,0);state<=0;
 end
 else case(cmd[7:0])
 6:begin
 if(cmd[49:48]!=0||(as[slot]!=FREE&&!(as[slot]==INVALID&&al[slot]==cmd[79:48])))begin normal_reply(12,2,0,0);state<=0;end
 else begin
 as[slot]<=BUILDING;ae[slot]<=cmd[175:144];al[slot]<=cmd[79:48];at[slot]<=cmd[207:176];
 if(cmd[207:176]>task_highwater)task_highwater<=cmd[207:176];
 cv[frame]<=1;ce[frame]<=cmd[175:144];cl[frame]<=cmd[79:48];ct[frame]<=cmd[207:176];trigger[frame]<=cmd[47:16];
 bound[frame]<=0;failed[frame]<=0;drained[frame]<=0;repairing[frame]<=0;released[frame]<=0;amask[frame]<=0;
 upstream_ok[frame]<=0;sort_ok[frame]<=0;image_ok[frame]<=0;reported[frame]<=0;
 normal_reply(12,0,1,0);state<=0;
 end
 end
 7:if(cmd[377]||cmd[376])begin
 if(found_frame<0||failed[found_frame])begin normal_reply(0,2,0,0);state<=0;end
 else if(cmd[377])state<=9;
 else state<=9;
 end else begin
 if((cmd[280]&&left_slot<0)||(cmd[281]&&right_slot<0))begin normal_reply(12,2,0,0);state<=0;end
 else if(found_frame>=0&&bound[found_frame]&&!repairing[found_frame])begin normal_reply(0,2,0,0);state<=0;end
 else begin
 cv[frame]<=1;ce[frame]<=cmd[175:144];cl[frame]<=cmd[79:48];ct[frame]<=cmd[207:176];trigger[frame]<=cmd[47:16];original[frame]<=cmd;
 if(cmd[207:176]>task_highwater)task_highwater<=cmd[207:176];
 failed[frame]<=0;drained[frame]<=0;repairing[frame]<=0;released[frame]<=0;amask[frame]<=dependencies;
 upstream_ok[frame]<=0;sort_ok[frame]<=0;image_ok[frame]<=0;reported[frame]<=0;
 if(dependencies[0])begin delta0=delta0+1;anchor_notice[0]<=1;end
 if(dependencies[1])begin delta1=delta1+1;anchor_notice[1]<=1;end
 bind_step<=0;state<=2;
 end
 end
 8:begin
 if(ae[slot]!=cmd[175:144]||al[slot]!=cmd[79:48]||at[slot]!=cmd[207:176])begin normal_reply(12,2,0,0);state<=0;end
 else begin as[slot]<=RETIRING;if(ar[slot]==0)state<=9;end
 end
 default:begin normal_reply(0,2,0,0);state<=0;end
 endcase
 end
 2:if(binding_valid&&binding_ready)state<=3;
 3:if(binding_result_valid&&binding_result_ready)begin
 if(binding_status!=0)begin failed[frame]<=1;normal_reply(0,binding_status,0,0);state<=0;end
 else case(bind_step)
 0:begin image_cfg_payload<=binding_record;image_cfg_payload[159:64]<=cmd_tag;image_cfg_valid<=1;
 image_base[frame]<=binding_record[255:192];pixels[frame]<=binding_record[335:320]*binding_record[351:336];state<=4;end
 1:begin frame5_payload<=command_for(cmd,13,binding_record[255:192],binding_record[447:416]);frame5_valid<=1;state<=4;end
 2:begin frame9_payload<=command_for(cmd,5,binding_record[255:192],binding_record[447:416]);frame9_valid<=1;state<=4;end
 3:begin world_base<=binding_record[255:192];bind_step<=4;state<=2;end
 4:begin geometry_base<=binding_record[255:192];geometry_bytes<=binding_record[287:256];if(cmd[281:280]==0)begin bind_step<=5;state<=2;end else state<=5;end
 default:begin net_base<=binding_record[255:192];net_bytes<=binding_record[287:256];state<=5;end
 endcase
 end
 4:if(!image_cfg_valid&&!frame5_valid&&!frame9_valid)begin bind_step<=bind_step+1'b1;state<=2;end
 5:if(!normal_valid)begin normal_reply(32'h1002,0,354,cmd[345:282]);state<=6;end
 6:if(!normal_valid)begin normal_reply(32'h1006,0,256,world_base);state<=7;end
 7:if(!normal_valid)begin normal_reply(32'h1104,0,geometry_bytes,geometry_base);state<=8;end
 8:if(!normal_valid)begin
 if(cmd[281:280]==0)normal_reply(32'h1004,0,net_bytes,net_base);
 bound[frame]<=1;state<=0;
 end
 9:begin end // fence arbiter below moves to 10 on acceptance
 10:begin end
 11:if(!normal_valid)begin
 if(cmd[7:0]==8)begin as[slot]<=FREE;normal_reply(12,0,0,0);end
 else if(cmd[376])begin upstream_ok[frame]<=1;normal_reply(7,0,1,0);end
 else begin as[slot]<=VALID;upstream_ok[frame]<=1;
 if(!amask[frame][slot])begin amask[frame][slot]<=1;if(slot==0)delta0=delta0+1;else delta1=delta1+1;end
 normal_reply(12,0,{ar[slot]+16'd1,13'b0,3'd2},0);
 end
 state<=0;
 end
 default:state<=0;
 endcase
 // Retiring is deliberately independent of the output-frame counter.
 if(state==1&&cmd[7:0]==8&&as[slot]==RETIRING&&ar[slot]==0)state<=9;
 if(!fence_inflight&&fence_valid&&fence_ready)begin
 fence_inflight<=1;
 if(cancel_state==4)begin fence_owner<=1;cancel_state<=5;end
 else if(state==9)begin fence_owner<=0;state<=10;end
 else begin fence_owner<=2;host_state<=2;end
 end
 if(fence_result_valid&&fence_result_ready)begin
 fence_inflight<=0;
 case(fence_owner)
 0:if(fence_drained&&(cmd[7:0]==8||fence_visible))state<=11;else state<=9;
 1:if(fence_drained)cancel_state<=6;else cancel_state<=4;
 2:begin
 if(fence_drained&&!failed[host_frame]&&upstream_ok[host_frame]&&sort_ok[host_frame]&&image_ok[host_frame]&&!host_valid)begin
 host_valid<=1;host_payload<=event_for({ct[host_frame],cl[host_frame],ce[host_frame]},13,0,pixels[host_frame],image_base[host_frame]);reported[host_frame]<=1;
 end
 host_state<=0;
 end
 endcase
 end
 if(host_state==0&&!host_valid&&cancel_state==0)for(f=0;f<4;f=f+1)if(cv[f]&&cl[f]==next_delivery&&upstream_ok[f]&&sort_ok[f]&&image_ok[f]&&!failed[f]&&!reported[f])begin host_frame<=f;host_state<=1;end
 // Fault acceptance and scope cancellation run independently of normal work.
 if(cancel_state==0&&((kv&&kr)||(fault_valid&&fault_ready)))begin
 id=(fault_valid&&fault_ready)?fault_payload[95:0]:{kp[207:176],kp[79:48],kp[175:144]};
 error=(fault_valid&&fault_ready)?fault_payload[135:128]:kp[353:346];if(error==0)error=6;
 f=-1;for(a=0;a<4;a=a+1)if(cv[a]&&{ct[a],cl[a],ce[a]}==id)f=a;
 cancel_identity<=id;cancel_reason<=error;cancel_has_frame<=f>=0;cancel_frame<=f;ack5<=0;ack9<=0;
 if(f>=0&&drained[f]&&failed[f])cancel_state<=0;
 else begin
 cancel_state<=1;
 if(f>=0)begin failed[f]<=1;drained[f]<=0;end
 for(a=0;a<2;a=a+1)if({at[a],al[a],ae[a]}==id&&as[a]!=FREE)begin
 as[a]<=INVALID;anchor_notice[a]<=1;
 for(f=0;f<4;f=f+1)if(cv[f]&&amask[f][a]&&!failed[f])begin failed[f]<=1;cancel_work[f]<=1;end
 end
 if(!host_valid)begin host_valid<=1;host_payload<=event_for(id,13,error,0,0);end
 if(!cancel_event_valid)begin cancel_event_valid<=1;cancel_event<=event_for(id,0,error,0,0);end
 end
 end
 case(cancel_state)
 1:if(!cancel5_valid&&!cancel9_valid)begin
 cc=0;cc[175:144]=cancel_identity[31:0];cc[79:48]=cancel_identity[63:32];cc[207:176]=cancel_identity[95:64];
 cancel5_payload<=command_for(cc,9,0,0);cancel9_payload<=command_for(cc,9,0,0);cancel5_valid<=1;cancel9_valid<=1;cancel_state<=2;
 end
 2:if(!cancel5_valid&&!cancel9_valid&&!(frame5_valid&&{frame5_payload[207:176],frame5_payload[79:48],frame5_payload[175:144]}==cancel_identity)&&!(frame9_valid&&{frame9_payload[207:176],frame9_payload[79:48],frame9_payload[175:144]}==cancel_identity)&&!(image_cfg_valid&&image_cfg_payload[159:64]==cancel_identity))cancel_state<=3;
 3:if(!cancel_busy&&cancel_recorded&&ack5&&ack9)cancel_state<=4;
 4,5:begin end
 6:if(!cancel_event_valid)begin
 cancel_event_valid<=1;cancel_event<=event_for(cancel_identity,0,6,1,0);
 if(cancel_has_frame)begin
 drained[cancel_frame]<=1;
 if(!released[cancel_frame])begin
 if(amask[cancel_frame][0])begin delta0=delta0-1;anchor_notice[0]<=1;end
 if(amask[cancel_frame][1])begin delta1=delta1-1;anchor_notice[1]<=1;end
 released[cancel_frame]<=1;
 end
 end
 cancel_state<=7;
 end
 7:if(!cancel_event_valid&&!host_valid)begin
 chosen_cancel=-1;for(f=0;f<4;f=f+1)if(cancel_work[f]&&chosen_cancel<0)chosen_cancel=f;
 if(chosen_cancel<0)cancel_state<=0;
 else begin
 cancel_work[chosen_cancel]<=0;cancel_identity<={ct[chosen_cancel],cl[chosen_cancel],ce[chosen_cancel]};cancel_has_frame<=1;cancel_frame<=chosen_cancel;ack5<=0;ack9<=0;cancel_state<=1;
 host_valid<=1;host_payload<=event_for({ct[chosen_cancel],cl[chosen_cancel],ce[chosen_cancel]},13,cancel_reason,0,0);
 cancel_event_valid<=1;cancel_event<=event_for({ct[chosen_cancel],cl[chosen_cancel],ce[chosen_cancel]},0,cancel_reason,0,0);
 end
 end
 default:;
 endcase
 if(state!=0&&cancel_state!=0&&cmd_tag==cancel_identity&&!normal_valid)begin normal_reply(0,6,0,0);state<=0;end
 if(delta0!=0)begin if((delta0<0&&ar[0]<-delta0)||(delta0>0&&ar[0]>65535-delta0))protocol_errors<=protocol_errors+1'b1;else ar[0]<=ar[0]+delta0;end
 if(delta1!=0)begin if((delta1<0&&ar[1]<-delta1)||(delta1>0&&ar[1]>65535-delta1))protocol_errors<=protocol_errors+1'b1;else ar[1]<=ar[1]+delta1;end
 end
 end
endmodule

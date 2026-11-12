// Fixed V7 T3_Q500 production module; see external release documentation.
module m03_temporal #(parameter INITIAL_LOCAL=0)(
 input wire clk,rst_n,flush_valid,input wire[31:0]flush_epoch,output reg flush_ack,
 input wire i0103_valid,output wire i0103_ready,input wire[320:0]i0103_payload,
 input wire i0203_valid,output wire i0203_ready,input wire[231:0]i0203_payload,
 input wire i0603_valid,output wire i0603_ready,input wire[231:0]i0603_payload,
 input wire i1003_valid,output wire i1003_ready,input wire[231:0]i1003_payload,
 output wire i0301_valid,input wire i0301_ready,output wire[409:0]i0301_payload,
 output wire i0302_valid,input wire i0302_ready,output wire[409:0]i0302_payload,
 output wire i0304_valid,input wire i0304_ready,output wire[409:0]i0304_payload,
 output wire i0306_valid,input wire i0306_ready,output wire[409:0]i0306_payload,
 output wire i0310_valid,input wire i0310_ready,output wire[409:0]i0310_payload,
 output reg[31:0]protocol_errors,output wire error_hold
);
 localparam FREE=0,BUILDING=1,VALID=2,RETIRING=3,INVALID=4;
 reg[31:0]epoch,next_local,next_task,delivered,watermark,eos_local;
 reg started,eos_seen,flushing,sequence_done;
 reg[7:0]desc_valid;reg[320:0]desc[0:7];
 reg[2:0]astate[0:1];reg[31:0]alocal[0:1],atask[0:1];
 reg[63:0]asource[0:1],ageometry[0:1];reg[15:0]arefs[0:1];
 reg[3:0]rb,rf,rd,rrelease,rretry,rcancel;
 reg[31:0]rl[0:3],rt[0:3],retry_task[0:3];reg[320:0]rdesc[0:3];reg[7:0]rerror[0:3];
 reg active,afailed,adrained,aretry,acancel,apermission_release;
 reg[31:0]failed_target,failed_task,failed_trigger,active_retry_task;reg[320:0]failed_desc;reg[7:0]aerror;
 reg[4:0]pending;reg[409:0]cp[0:4];reg[5:0]state;
 reg[31:0]target,trigger,task_id,left_id,right_id;reg[7:0]operation;
 reg[2:0]wl,wr;reg[1:0]amask;reg[320:0]job;
 reg slot,repair_job,repair_render;reg[1:0]repair_index;
 reg[63:0]pose_base,network_base,world_base,geometry_base;reg[3:0]context_ready;
 reg bone_done,world_done,allocated,committed,released_slot,world_final;
 integer i,j,cur,la,ra,free_render,retry_slot,cancel_slot,release_slot,failed_input;
 reg[31:0]right_local;reg[4:0]accept;reg incoming_error;
 wire stop=flush_valid||flushing;wire[95:0]job_tag={task_id,target,epoch};
 assign error_hold=afailed||(|rf);
 assign i0203_ready=1'b1;assign i0603_ready=1'b1;assign i1003_ready=1'b1;
 assign i0103_ready=!stop&&(!desc_valid[i0103_payload[2:0]]||failed_input>=0);
 assign i0301_valid=pending[0]&&!stop;assign i0302_valid=pending[1]&&!stop;assign i0304_valid=pending[2]&&!stop;
 assign i0306_valid=pending[3]&&!stop;assign i0310_valid=pending[4]&&!stop;
 assign i0301_payload=cp[0];assign i0302_payload=cp[1];assign i0304_payload=cp[2];assign i0306_payload=cp[3];assign i0310_payload=cp[4];
 function[409:0]command;
 input[7:0]op;input[320:0]d;input[31:0]t,tr,tid,l,r,count;input[2:0]lw,rw;input[1:0]mask;input[63:0]base;
 begin command={d[320:289],count,base,mask,rw,lw,t[1:0],r,l,tid,d[127:96],d[95:32],t,tr,(op==3||op==5?8'd1:8'd0),op};end
 endfunction
 function anchors_ready;
 input[31:0]t;integer k;reg left_ok,right_ok;reg[31:0]l,r;
 begin l={t[31:2],2'b0};r=l+4;left_ok=0;right_ok=0;
 for(k=0;k<2;k=k+1)begin if(astate[k]==VALID&&alocal[k]==l)left_ok=1;if(astate[k]==VALID&&alocal[k]==r)right_ok=1;end
 anchors_ready=left_ok&&(right_ok||(eos_seen&&r>eos_local));end
 endfunction
 function error_matches;
 input[231:0]e;integer k;reg m;
 begin m=active&&e[95:0]==job_tag;for(k=0;k<4;k=k+1)if(rb[k]&&e[95:32]=={rt[k],rl[k]}&&e[31:0]==epoch)m=1;
 error_matches=e[31:0]==epoch&&e[135:128]!=0&&m&&!(e[127:96]==0&&e[135:128]==6&&e[167:136]==1);end
 endfunction
 always @*begin
 cur=-1;la=-1;ra=-1;free_render=-1;retry_slot=-1;cancel_slot=-1;release_slot=-1;failed_input=-1;
 right_local={next_local[31:2],2'b0}+4;
 accept=pending&{i0310_ready,i0306_ready,i0304_ready,i0302_ready,i0301_ready};
 for(i=0;i<8;i=i+1)if(desc_valid[i]&&desc[i][31:0]==next_local)cur=i;
 for(i=0;i<2;i=i+1)begin
 if(astate[i]==VALID&&alocal[i]=={next_local[31:2],2'b0})la=i;
 if(astate[i]==VALID&&alocal[i]==right_local)ra=i;
 end
 for(i=0;i<4;i=i+1)begin
 if(!rb[i]&&!rrelease[i]&&free_render<0)free_render=i;
 if(rretry[i]&&rd[i]&&retry_slot<0&&(rl[i][1:0]==0||anchors_ready(rl[i])))retry_slot=i;
 if(rcancel[i]&&cancel_slot<0)cancel_slot=i;
 if(rrelease[i]&&release_slot<0)release_slot=i;
 if(rf[i]&&rd[i]&&rl[i]==i0103_payload[31:0])failed_input=i;
 end
 if(afailed&&adrained&&failed_target==i0103_payload[31:0])failed_input=4;
 incoming_error=(i0203_valid&&error_matches(i0203_payload))||(i0603_valid&&error_matches(i0603_payload))||(i1003_valid&&error_matches(i1003_payload));
 end
 task fail_job;
 input[231:0]e;integer k;
 begin
 if(active&&e[95:0]==job_tag)begin
 if(repair_job&&repair_render)begin
 rf[repair_index]<=1;rd[repair_index]<=0;rcancel[repair_index]<=1;rerror[repair_index]<=e[135:128];
 end else begin
 afailed<=1;adrained<=0;failed_target<=target;failed_task<=task_id;failed_trigger<=trigger;failed_desc<=job;aerror<=e[135:128];acancel<=1;
 end
 active<=0;state<=15;
 end
 for(k=0;k<4;k=k+1)if(rb[k]&&e[95:32]=={rt[k],rl[k]}&&e[31:0]==epoch&&!rf[k])begin rf[k]<=1;rd[k]<=0;rcancel[k]<=1;rerror[k]<=e[135:128];end
 end endtask
 task start_job;
 input[320:0]d;input[31:0]t,tr,tid;input is_repair,is_render;input[1:0]repair_slot;
 reg eos_path;
 begin
 eos_path=eos_seen&&({t[31:2],2'b0}+4)>eos_local;
 job<=d;target<=t;trigger<=tr;task_id<=tid;active<=1;repair_job<=is_repair;repair_render<=is_render;repair_index<=repair_slot;
 operation<=t[1:0]==0?0:(eos_path?2:1);left_id<={t[31:2],2'b0};right_id<={t[31:2],2'b0}+4;
 wl<=t[1:0]==0||eos_path?4:4-{1'b0,t[1:0]};wr<=t[1:0]==0||eos_path?0:{1'b0,t[1:0]};amask<=t[1:0]==0?0:(eos_path?1:3);
 bone_done<=0;world_done<=0;context_ready<=0;allocated<=0;committed<=0;world_final<=0;state<=t[1:0]==0?1:3;
 end endtask
 always @(posedge clk)begin
 if(!rst_n)begin
 epoch<=0;next_local<=INITIAL_LOCAL;next_task<=1;delivered<=INITIAL_LOCAL;watermark<=INITIAL_LOCAL;eos_seen<=0;started<=0;flushing<=0;flush_ack<=0;sequence_done<=0;
 desc_valid<=0;rb<=0;rf<=0;rd<=0;rrelease<=0;rretry<=0;rcancel<=0;pending<=0;state<=0;
 active<=0;afailed<=0;adrained<=0;aretry<=0;acancel<=0;apermission_release<=0;protocol_errors<=0;
 for(j=0;j<2;j=j+1)begin astate[j]<=FREE;arefs[j]<=0;alocal[j]<=0;atask[j]<=0;end
 end else begin
 flush_ack<=0;pending<=pending&~accept;
 if(flush_valid&&!flushing)begin
 flushing<=1;pending<=0;desc_valid<=0;rb<=0;rf<=0;rrelease<=0;rretry<=0;rcancel<=0;active<=0;afailed<=0;aretry<=0;acancel<=0;apermission_release<=0;state<=0;
 end
 if(flushing&&i1003_valid&&i1003_payload[31:0]==flush_epoch&&i1003_payload[127:96]==0&&i1003_payload[135:128]==0&&i1003_payload[167:136]==3)begin
 flushing<=0;flush_ack<=1;epoch<=flush_epoch;next_local<=INITIAL_LOCAL;next_task<=1;delivered<=INITIAL_LOCAL;started<=0;eos_seen<=0;sequence_done<=0;
 for(j=0;j<2;j=j+1)begin astate[j]<=FREE;arefs[j]<=0;end
 end
 if(!stop)begin
 if(i0103_valid&&i0103_ready)begin
 if(started&&i0103_payload[127:96]!=epoch)protocol_errors<=protocol_errors+1'b1;
 else begin
 if(!started)begin started<=1;epoch<=i0103_payload[127:96];end
 if(failed_input==4)failed_desc<=i0103_payload;
 else if(failed_input>=0)rdesc[failed_input]<=i0103_payload;
 else begin desc[i0103_payload[2:0]]<=i0103_payload;desc_valid[i0103_payload[2:0]]<=1;end
 if(i0103_payload[287:256]>watermark)watermark<=i0103_payload[287:256];
 if(i0103_payload[288])begin eos_seen<=1;eos_local<=i0103_payload[287:256];end
 end
 end
 if(i0203_valid&&active&&i0203_payload[95:0]==job_tag&&i0203_payload[135:128]==0&&i0203_payload[127:96]==5)bone_done<=1;
 if(i0603_valid&&active&&i0603_payload[95:0]==job_tag&&i0603_payload[135:128]==0&&i0603_payload[127:96]==7)world_done<=1;
 if(i1003_valid&&i1003_payload[31:0]==epoch)begin
 if(i1003_payload[127:96]==12&&i1003_payload[135:128]==0)for(j=0;j<2;j=j+1)begin
 if(i1003_payload[95:32]=={atask[j],alocal[j]}||(state==2&&target[2]==j&&i1003_payload[95:32]=={task_id,target}))begin
 astate[j]<=i1003_payload[138:136];arefs[j]<=i1003_payload[167:152];
 if(state==2&&i1003_payload[95:32]=={task_id,target}&&i1003_payload[138:136]==BUILDING)begin allocated<=1;alocal[j]<=target;atask[j]<=task_id;asource[j]<=job[95:32];end
 if(i1003_payload[95:32]=={task_id,target}&&i1003_payload[138:136]==VALID)begin committed<=1;ageometry[j]<=geometry_base;end
 if(state==20&&j==slot&&i1003_payload[138:136]==FREE)released_slot<=1;
 end
 end
 if(i1003_payload[95:0]==job_tag&&active&&i1003_payload[135:128]==0)case(i1003_payload[127:96])
 32'h1002:begin pose_base<=i1003_payload[231:168];context_ready[0]<=1;end
 32'h1004:begin network_base<=i1003_payload[231:168];context_ready[1]<=1;end
 32'h1006:begin world_base<=i1003_payload[231:168];context_ready[2]<=1;end
 32'h1104:begin geometry_base<=i1003_payload[231:168];context_ready[3]<=1;end
 7:world_final<=1;default:;
 endcase
 if(i1003_payload[127:96]==0&&i1003_payload[135:128]==6&&i1003_payload[167:136]==1)begin
 if(afailed&&i1003_payload[95:32]=={failed_task,failed_target})begin adrained<=1;apermission_release<=1;end
 for(j=0;j<4;j=j+1)if(rf[j]&&i1003_payload[95:32]=={rt[j],rl[j]})begin rd[j]<=1;rrelease[j]<=1;end
 end
 if(i1003_payload[127:96]==0&&i1003_payload[135:128]==0&&i1003_payload[167:136]==2)begin
 if(i1003_payload[95:64]>=next_task&&i1003_payload[95:64]!=32'hffffffff)begin
 if(afailed&&adrained&&i1003_payload[63:32]==failed_target&&i1003_payload[95:64]!=failed_task)begin aretry<=1;active_retry_task<=i1003_payload[95:64];end
 for(j=0;j<4;j=j+1)if(rf[j]&&rd[j]&&i1003_payload[63:32]==rl[j]&&i1003_payload[95:64]!=rt[j])begin rretry[j]<=1;retry_task[j]<=i1003_payload[95:64];end
 end else protocol_errors<=protocol_errors+1'b1;
 end
 if(i1003_payload[127:96]==13&&i1003_payload[135:128]==0)begin
 i=-1;for(j=0;j<4;j=j+1)if(rb[j]&&!rf[j]&&i1003_payload[95:32]=={rt[j],rl[j]})i=j;
 if(i>=0&&i1003_payload[63:32]==delivered)begin rb[i]<=0;rrelease[i]<=1;delivered<=delivered+1'b1;end
 else protocol_errors<=protocol_errors+1'b1;
 end
 end
 if(i0203_valid&&error_matches(i0203_payload))fail_job(i0203_payload);
 if(i0603_valid&&error_matches(i0603_payload))fail_job(i0603_payload);
 if(i1003_valid&&error_matches(i1003_payload))fail_job(i1003_payload);
 if(pending==0&&!incoming_error)begin
 if(acancel)begin cp[4]<=command(9,failed_desc,failed_target,failed_trigger,failed_task,0,0,aerror,4,0,0,0);pending<=16;acancel<=0;end
 else if(cancel_slot>=0)begin cp[4]<=command(9,rdesc[cancel_slot],rl[cancel_slot],rl[cancel_slot],rt[cancel_slot],0,0,rerror[cancel_slot],4,0,0,0);pending<=16;rcancel[cancel_slot]<=0;end
 else if(release_slot>=0)begin cp[0]<=command(9,rdesc[release_slot],rl[release_slot],rl[release_slot],rt[release_slot],0,0,0,4,0,0,0);pending<=1;rrelease[release_slot]<=0;end
 else if(apermission_release)begin cp[0]<=command(9,failed_desc,failed_target,failed_trigger,failed_task,0,0,0,4,0,0,0);pending<=1;apermission_release<=0;end
 else case(state)
 0,15:begin
 if(aretry&&adrained&&(failed_target[1:0]==0||anchors_ready(failed_target)))begin
 start_job(failed_desc,failed_target,failed_trigger,active_retry_task,1,0,0);next_task<=active_retry_task+1'b1;aretry<=0;afailed<=0;
 end else if(retry_slot>=0)begin
 start_job(rdesc[retry_slot],rl[retry_slot],rl[retry_slot],retry_task[retry_slot],1,1,retry_slot);next_task<=retry_task[retry_slot]+1'b1;
 rt[retry_slot]<=retry_task[retry_slot];rretry[retry_slot]<=0;rf[retry_slot]<=0;rd[retry_slot]<=0;
 end else if(!error_hold&&!sequence_done&&cur>=0&&free_render>=0)begin
 if(next_task==32'hffffffff)protocol_errors<=protocol_errors+1'b1;
 else if(next_local[1:0]==0&&la>=0)begin
 target<=next_local;trigger<=next_local;task_id<=atask[la];job<=desc[cur];geometry_base<=ageometry[la];repair_job<=0;repair_render<=0;active<=1;operation<=0;
 left_id<=next_local;right_id<=next_local+4;state<=7;
 end else if(next_local[1:0]==0||(la>=0&&ra<0&&!(eos_seen&&right_local>eos_local)&&right_local<=watermark&&desc_valid[right_local[2:0]]&&desc[right_local[2:0]][31:0]==right_local))begin
 slot<=next_local[1:0]==0?next_local[2]:right_local[2];
 if(astate[next_local[1:0]==0?next_local[2]:right_local[2]]!=FREE)begin released_slot<=0;state<=19;end
 else begin start_job(next_local[1:0]==0?desc[cur]:desc[right_local[2:0]],next_local[1:0]==0?next_local:right_local,next_local,next_task,0,0,0);next_task<=next_task+1'b1;end
 end else if(next_local[1:0]!=0&&la<0&&desc_valid[{next_local[2],2'b0}]&&
   desc[{next_local[2],2'b0}][31:0]=={next_local[31:2],2'b0})begin
 // A reset sequence may start at a PRED frame. Build its left anchor from
 // the actual queued FULL input, exactly as the existing right warm-up.
 // No render or next_local advance is issued for either warm-up anchor.
 slot<=next_local[2];
 if(astate[next_local[2]]!=FREE)begin released_slot<=0;state<=19;end
 else begin start_job(desc[{next_local[2],2'b0}],{next_local[31:2],2'b0},next_local,next_task,0,0,0);next_task<=next_task+1'b1;end
 end else if(next_local[1:0]!=0&&la>=0&&(ra>=0||(eos_seen&&right_local>eos_local)))begin start_job(desc[cur],next_local,next_local,next_task,0,0,0);next_task<=next_task+1'b1;end
 end
 end
 1:begin cp[4]<=command(6,job,target,trigger,task_id,left_id,right_id,20000,4,0,0,job[191:128]);pending<=16;state<=2;end
 2:if(allocated)state<=3;
 3:begin cp[4]<=command(7,job,target,trigger,task_id,left_id,right_id,20000,wl,wr,amask,job[191:128]);pending<=16;state<=4;end
 4:if(context_ready[0]&&context_ready[2]&&context_ready[3]&&(operation!=0||context_ready[1]))begin
 cp[0]<=command(operation,job,target,trigger,task_id,left_id,right_id,20000,wl,wr,amask,pose_base);
 // I0302 count is the fixed 55-bone contract, not the Gaussian count.
 cp[1]<=command(operation,job,target,trigger,task_id,left_id,right_id,55,wl,wr,amask,pose_base);
 // The FULL network descriptor contains 300 records.  Geometry and M06
 // retain the N=20000 meaning on their separate command paths.
 if(operation==0)cp[2]<=command(0,job,target,trigger,task_id,left_id,right_id,300,4,0,0,network_base);
 pending<=operation==0?7:3;state<=5;
 end
 5:if(bone_done)begin cp[3]<=command(operation,job,target,trigger,task_id,left_id,right_id,20000,wl,wr,amask,world_base);pending<=8;state<=6;end
 6:if(target==trigger||(repair_job&&repair_render))state<=7;else state<=9;
 // M04 shares one read transport. Do not let an unready WORLD read
 // block the FULL network that supplies M06 COEFF.
 7:if(world_done)begin
 cp[0]<=command(3,job,target,trigger,task_id,left_id,right_id,20000,4,0,0,geometry_base);cp[2]<=command(3,job,target,trigger,task_id,left_id,right_id,20000,4,0,0,geometry_base);pending<=5;
 if(operation==0&&astate[target[2]]==VALID&&alocal[target[2]]==target&&atask[target[2]]==task_id)state<=12;else state<=9;
 end
 9:if(world_done)begin cp[4]<=command(7,job,target,trigger,task_id,left_id,right_id,operation==0?32'h80000000:32'h40000000,wl,wr,amask,0);pending<=16;state<=10;end
 10:if((operation==0&&committed)||(operation!=0&&world_final))begin
 if(target!=trigger&&!(repair_job&&repair_render))begin active<=0;state<=0;end else state<=12;
 end
 12:if(free_render>=0||(repair_job&&repair_render))begin
 i=repair_job&&repair_render?repair_index:free_render;
 cp[0]<=command(5,job,target,trigger,task_id,left_id,right_id,20000,4,0,0,geometry_base);pending<=1;
 rb[i]<=1;rl[i]<=target;rt[i]<=task_id;rdesc[i]<=job;rf[i]<=0;rd[i]<=0;
 if(!repair_job||target==next_local)begin
 if(desc_valid[target[2:0]]&&desc[target[2:0]][31:0]==target)desc_valid[target[2:0]]<=0;
 if(next_local==32'hffffffff)sequence_done<=1;else next_local<=next_local+1'b1;
 end
 active<=0;state<=0;
 end
 19:begin
 cp[4]<=command(8,{32'b0,1'b0,watermark,128'b0,epoch,asource[slot],alocal[slot]},alocal[slot],next_local,atask[slot],0,0,0,4,0,0,0);pending<=16;state<=20;
 end
 20:if(released_slot)state<=0;
 default:state<=0;
 endcase
 end
 end
 end
 end
endmodule

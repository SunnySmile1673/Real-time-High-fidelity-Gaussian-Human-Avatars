// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_mode(
 input wire clk,rst_n,clear,
 input wire i0510e_valid,output wire i0510e_ready,input wire[231:0]i0510e_payload,
 input wire i0910e_valid,output wire i0910e_ready,input wire[231:0]i0910e_payload,
 output reg i1005c_valid,input wire i1005c_ready,output reg[409:0]i1005c_payload,
 output reg i1009c_valid,input wire i1009c_ready,output reg[409:0]i1009c_payload,
 output wire context_valid,input wire context_ready,output wire[95:0]context_tag,
 input wire context_result_valid,output wire context_result_ready,input wire[7:0]context_status,input wire[63:0]context_base,input wire[31:0]context_count,
 output reg fault_valid,input wire fault_ready,output reg[231:0]fault_payload,
 output reg status_valid,input wire status_ready,output reg[231:0]status_payload,
 output reg notice_valid,input wire notice_ready,output reg[231:0]notice_payload,
 output wire mode_idle,output reg[63:0]drain_cycles,pre_cycles
);
 wire v5,v9;reg r5,r9;wire[231:0]p5,p9;wire[3:0]l5,l9;
 m10_fifo #(.W(232),.DEPTH(8)) q5(clk,rst_n,clear,i0510e_valid,i0510e_ready,i0510e_payload,v5,r5,p5,l5);
 m10_fifo #(.W(232),.DEPTH(8)) q9(clk,rst_n,clear,i0910e_valid,i0910e_ready,i0910e_payload,v9,r9,p9,l9);
 reg[3:0]state;reg[95:0]tag;reg empty_seen,lanes_seen;reg[63:0]resume_base;reg[31:0]resume_count;
 wire match5=p5[95:0]==tag,match9=p9[95:0]==tag;
 wire notice5=p5[135:128]==6&&p5[167:136]==32'hffffffff;
 wire notice9=(p9[135:128]==6&&p9[167:136]==32'hffffffff)||(p9[135:128]==0&&(p9[127:96]==9||p9[127:96]==17));
 assign context_valid=state==1;assign context_tag=tag;assign context_result_ready=state==2;
 assign mode_idle=state==0;
 function[409:0]command;
 input[7:0]op;input[95:0]identity;input[63:0]base;input[31:0]count;
 reg[409:0]c;
 begin c=0;c[7:0]=op;c[15:8]=op==12?0:1;c[47:16]=identity[63:32];c[79:48]=identity[63:32];
 c[175:144]=identity[31:0];c[207:176]=identity[95:64];c[345:282]=base;c[377:346]=count;c[409:378]=op==12 ? 32'h4d350201:32'h4d350301;command=c;end
 endfunction
 always @*begin
 r5=0;r9=0;
 if(!fault_valid)begin
 if(v9&&notice9)r9=!notice_valid;
 else if(v5&&notice5)r5=!notice_valid;
 else if(v9&&(p9[135:128]!=0||p9[127:96]!=16))r9=1;
 else if(v5&&p5[135:128]!=0)r5=1;
 else begin
 if(state==0&&v5)r5=1;
 if((state==3||state==4)&&v5&&p5[167:136]==2)r5=1;
 if((state==3||state==4)&&v9)r9=1;
 if(state==6&&v5)r5=1;
 end
 end
 end
 task fault;
 input[231:0]event_data;input[7:0]code;
 begin fault_valid<=1;fault_payload<=event_data;fault_payload[135:128]<=code;end
 endtask
 task notify;
 input[31:0]phase;
 begin status_valid<=1;status_payload<={64'b0,phase,8'b0,32'd16,tag};end
 endtask
 always @(posedge clk)begin
 if(!rst_n||clear)begin state<=0;i1005c_valid<=0;i1009c_valid<=0;fault_valid<=0;notice_valid<=0;status_valid<=0;empty_seen<=0;lanes_seen<=0;drain_cycles<=0;pre_cycles<=0;end
 else begin
 if(fault_valid&&fault_ready)fault_valid<=0;
 if(notice_valid&&notice_ready)notice_valid<=0;
 if(status_valid&&status_ready)status_valid<=0;
 if(i1005c_valid&&i1005c_ready)i1005c_valid<=0;
 if(i1009c_valid&&i1009c_ready)i1009c_valid<=0;
 if(state>=3&&state<=4)drain_cycles<=drain_cycles+1'b1;
 if(state==6)pre_cycles<=pre_cycles+1'b1;
 if(v9&&r9&&notice9)begin notice_valid<=1;notice_payload<=p9;end
 if(v5&&r5&&notice5)begin notice_valid<=1;notice_payload<=p5;end
 if(v9&&r9&&!notice9&&(p9[135:128]!=0||p9[127:96]!=16))fault(p9,p9[135:128]!=0?p9[135:128]:8'd2);
 if(v5&&r5&&!notice5&&p5[135:128]!=0)begin
 fault(p5,p5[135:128]);
 if(state!=0&&match5)begin state<=7;resume_base<=0;resume_count<=0;end
 end else case(state)
 0:if(v5&&r5&&!notice5)begin
 if(p5[127:96]!=16||p5[167:136]!=0)fault(p5,2);
 else begin tag<=p5[95:0];empty_seen<=0;lanes_seen<=0;state<=1;end
 end
 1:if(context_valid&&context_ready)state<=2;
 2:if(context_result_valid&&context_result_ready)begin
 if(context_status!=0)begin fault({64'b0,32'b0,context_status,32'd16,tag},context_status);state<=0;end
 else begin resume_base<=context_base;resume_count<=context_count;i1009c_payload<=command(10,tag,0,0);i1009c_valid<=1;state<=3;end
 end
 3:if(!i1009c_valid)begin state<=4;if(!status_valid)notify(1);end
 4:if(empty_seen&&lanes_seen&&!status_valid)begin i1005c_payload<=command(12,tag,0,0);i1005c_valid<=1;state<=5;end
 5:if(!i1005c_valid&&!status_valid)begin state<=6;notify(2);end
 6:if(v5&&r5&&!notice5)begin
 if(!match5||p5[127:96]!=16||p5[167:136]!=1)fault(p5,2);
 else state<=7;
 end
 7:if(!i1005c_valid&&!i1009c_valid&&!status_valid)begin
 i1005c_payload<=command(13,tag,resume_base,resume_count);i1005c_valid<=1;
 i1009c_payload<=command(11,tag,0,0);i1009c_valid<=1;state<=8;notify(3);
 end
 8:if(!i1005c_valid&&!i1009c_valid&&!status_valid)begin state<=0;notify(0);end
 default:state<=0;
 endcase
 if((state==3||state==4)&&v5&&r5&&p5[135:128]==0)begin
 if(!match5||p5[127:96]!=16||p5[167:136]!=2)fault(p5,2);else empty_seen<=1;
 end
 if((state==3||state==4)&&v9&&r9&&p9[135:128]==0&&p9[127:96]==16)begin
 if(!match9||p9[167:136]!=3)fault(p9,2);else lanes_seen<=1;
 end
 end
 end
endmodule

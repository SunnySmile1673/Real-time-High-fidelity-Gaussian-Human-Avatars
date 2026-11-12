// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_frame_ingress (
 input wire clk,rst_n,flush_valid,drain_complete,model_ready,input wire[31:0]expected_model,input wire [31:0]flush_epoch,output reg flush_ack,
 input wire input_slot_valid,input wire[2:0]input_slot,
 input wire ih10c_valid,output wire ih10c_ready,input wire[167:0]ih10c_payload,
 input wire ih10_valid,output wire ih10_ready,input wire[184:0]ih10_payload,
 output reg request_valid,input wire request_ready,output reg[255:0]request_payload,
 output wire write_valid,input wire write_ready,output wire[321:0]write_payload,
 input wire event_valid,output wire event_ready,input wire[231:0]event_payload,
 output reg descriptor_valid,input wire descriptor_ready,output reg[320:0]descriptor_payload,
 output reg status_valid,input wire status_ready,output reg[231:0]status_payload
);
 reg[5:0]recv_word,send_word;reg[2:0]slot;reg slot_writable;
 wire[127:0]send_buffer;reg[31:0]dimensions;
 reg[167:0]ext;reg[3:0]state;reg[7:0]failure;reg[511:0]header;
 reg[31:0]model;reg model_valid;
 reg[15:0]expected_keep;integer i,nb;reg[127:0]word;
 assign ih10c_ready=state==0&&!flush_valid;
 assign ih10_ready=state==1&&!flush_valid;
 assign write_valid=state==4&&!flush_valid;
 assign write_payload={send_buffer,8'b0,(send_word==29),(send_word==0),(send_word==29?8'd112:8'd128),{19'b0,send_word,7'b0},16'd1,ext[31:0],32'b0,header[159:128],ext[167:136]};
 assign event_ready=(state==4||state==5)&&!status_valid&&!descriptor_valid;
 wire first_send=state==3&&request_valid&&request_ready;
 wire next_send=state==4&&!(event_valid&&event_ready)&&write_valid&&write_ready&&send_word!=29;
 wire [5:0] send_address=first_send?6'd0:send_word+6'd1;
 skegs_sram #(.WIDTH(128),.DEPTH(512),.AW(9)) host_packet_mem(
  .clk(clk),.re(rst_n&&!flush_valid&&(first_send||next_send)),.ra({slot,send_address}),.q(send_buffer),
  .we(rst_n&&state==1&&ih10_valid&&ih10_ready&&slot_writable),.wa({slot,recv_word}),.d(word));
 always @*begin
 expected_keep=recv_word==29?16'h3fff:16'hffff;
 word=ih10_payload[159:32];
 end
 always @(posedge clk)begin
 if(!rst_n)begin
 state<=0;request_valid<=0;descriptor_valid<=0;status_valid<=0;flush_ack<=0;
 model_valid<=0;recv_word<=0;send_word<=0;failure<=0;
 end else begin
 flush_ack<=0;
 if(status_valid&&status_ready)status_valid<=0;
 if(descriptor_valid&&descriptor_ready)begin descriptor_valid<=0;state<=0;end
 if(flush_valid)begin
 request_valid<=0;descriptor_valid<=0;status_valid<=0;
 if(state<3||state==6)begin state<=0;flush_ack<=1;end
 // Once DMA was issued, the parent supplies its global drain fence by event.
 else if(event_valid||drain_complete)begin state<=0;flush_ack<=1;end
 end else case(state)
 0:if(ih10c_valid&&ih10c_ready)begin
 ext<=ih10c_payload;recv_word<=0;failure<=0;header<=0;state<=1;slot<=input_slot;slot_writable<=input_slot_valid;
 if(!input_slot_valid||ih10c_payload[39:32]!=1||ih10c_payload[135:104]!=478||ih10c_payload[45:40]!=0)failure<=2;
 end
 1:if(ih10_valid&&ih10_ready)begin
 if(recv_word==29)dimensions<=word[111:80];
 if(recv_word<4)header[recv_word*128+:128]<=word;
 if(ih10_payload[31:0]!=ext[31:0]||ih10_payload[175:160]!=expected_keep||ih10_payload[184:177]!=0||ih10_payload[176]!=(recv_word==29)||(recv_word==29&&word[127:112]!=0))failure<=2;
 if(recv_word>=4)for(i=0;i<8;i=i+1)begin
 if((recv_word<29||i<5)&&word[i*16+10+:5]==31)failure<=3;
 end
 if(recv_word==29||ih10_payload[176])state<=2;else recv_word<=recv_word+1'b1;
 end
 2:begin
 // 0x31464d41 = "AMF1", version 1, 64-byte header, one model.
 if(!model_ready||header[95:64]!=expected_model||failure!=0||header[31:0]!=32'h31464d41||header[47:32]!=1||header[63:48]!=64||header[287:257]!=0||header[511:288]!=0||
 (model_valid&&header[95:64]!=model)||header[255:224]<header[159:128]||dimensions[15:0]==0||dimensions[31:16]==0||
 (({16'b0,dimensions[15:0]}+15)>>4)*(({16'b0,dimensions[31:16]}+15)>>4)>16384)begin
 status_valid<=1;status_payload<={ext[103:40],32'd478,(failure!=0?failure:8'd2),32'd1,32'b0,header[159:128],ext[167:136]};state<=6;
 end else begin
 model<=header[95:64];model_valid<=1;
 request_payload<={8'd0,32'd478,ext[103:40],16'd1,8'd1,ext[31:0],32'b0,header[159:128],ext[167:136]};request_valid<=1;state<=3;
 end
 end
 3:if(request_valid&&request_ready)begin request_valid<=0;send_word<=0;state<=4;end
 4:if(event_valid&&event_ready)begin status_valid<=1;status_payload<=event_payload;state<=6;end
 else if(write_valid&&write_ready)begin if(send_word==29)state<=5;else begin send_word<=send_word+1'b1;end end
 5:if(event_valid&&event_ready)begin
 if(event_payload[135:128]!=0)begin status_valid<=1;status_payload<=event_payload;state<=6;end
 else begin
 descriptor_payload<={header[127:96],header[256],header[255:224],(ext[103:40]+64'd418),(ext[103:40]+64'd64),ext[167:136],header[223:160],header[159:128]};
 descriptor_valid<=1;state<=7;
 end
 end
 6:if(!status_valid)state<=0;
 default:;
 endcase
 end
 end
endmodule

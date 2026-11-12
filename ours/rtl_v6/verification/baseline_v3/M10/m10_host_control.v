// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_host_control(
 input wire clk,rst_n,flush_valid,
 input wire c_valid,output wire c_ready,input wire[167:0]c_payload,
 input wire d_valid,output wire d_ready,input wire[184:0]d_payload,
 output reg apply_valid,input wire apply_ready,output reg[511:0]apply_payload,
 input wire result_valid,output wire result_ready,input wire[231:0]result_payload,
 output reg event_valid,input wire event_ready,output reg[231:0]event_payload
);
 reg[2:0]state;reg[1:0]word_index;reg[5:0]byte_index;
 reg[511:0]record;reg[167:0]control;reg[31:0]crc;reg[7:0]error;
 reg[31:0]next_crc;integer bit_index;
 assign c_ready=state==0&&!flush_valid;
 assign d_ready=state==1&&!flush_valid;
 assign result_ready=state==4&&!event_valid;
 always @*begin
 next_crc=crc^{24'b0,record[byte_index*8+:8]};
 for(bit_index=0;bit_index<8;bit_index=bit_index+1)
 next_crc=next_crc[0]?(next_crc>>1)^32'hedb88320:next_crc>>1;
 end
 always @(posedge clk)begin
 if(!rst_n||flush_valid)begin
 state<=0;apply_valid<=0;event_valid<=0;word_index<=0;byte_index<=0;error<=0;crc<=32'hffffffff;
 end else begin
 if(event_valid&&event_ready)begin event_valid<=0;state<=0;end
 case(state)
 0:if(c_valid&&c_ready)begin
 control<=c_payload;word_index<=0;record<=0;error<=0;state<=1;
 if(c_payload[39:32]!=2||c_payload[135:104]!=64||c_payload[43:40]!=0)error<=2;
 end
 1:if(d_valid&&d_ready)begin
 record[word_index*128+:128]<=d_payload[159:32];
 if(d_payload[31:0]!=control[31:0]||d_payload[175:160]!=16'hffff||d_payload[176]!=(word_index==3)||d_payload[184:177]!=0)error<=2;
 if(word_index==3||d_payload[176])begin state<=2;crc<=32'hffffffff;byte_index<=0;end
 else word_index<=word_index+1'b1;
 end
 2:begin
 crc<=next_crc;
 if(byte_index==59)begin
 if(error!=0||record[31:0]!=32'h31434d41||record[47:32]!=1||record[95:64]!=control[167:136]||(~next_crc)!=record[511:480])begin
 event_valid<=1;event_payload<={control[103:40],32'd64,8'd2,16'hffff,record[63:48],control[31:0],record[127:96],control[167:136]};state<=5;
 end else begin apply_payload<=record;apply_valid<=1;state<=3;end
 end else byte_index<=byte_index+1'b1;
 end
 3:if(apply_valid&&apply_ready)begin apply_valid<=0;state<=4;end
 4:if(result_valid&&result_ready)begin
 event_valid<=1;event_payload<=result_payload;event_payload[127:96]<={16'hffff,record[63:48]};state<=5;
 end
 default:;
 endcase
 end
 end
endmodule

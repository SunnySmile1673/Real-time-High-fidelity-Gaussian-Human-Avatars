// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_upload(
 input wire clk,rst_n,clear,input wire c_valid,output wire c_ready,input wire[167:0]c_payload,
 input wire d_valid,output wire d_ready,input wire[184:0]d_payload,
 output wire request_valid,input wire request_ready,output wire[255:0]request_payload,
 output wire write_valid,input wire write_ready,output wire[321:0]write_payload,
 input wire event_valid,output wire event_ready,input wire[231:0]event_payload,
 output wire status_valid,input wire status_ready,output wire[231:0]status_payload
);
 reg[1:0]state;reg[167:0]command;reg[31:0]offset;reg bad;
 reg saved_valid;reg[231:0]saved_event;
 wire[31:0]remain=command[135:104]-offset;wire[7:0]nb=remain>=16?8'd128:remain[7:0]<<3;
 wire last=remain<=16;wire[15:0]keep=remain>=16?16'hffff:16'hffff>>(16-remain);
 wire malformed=d_payload[31:0]!=command[31:0]||d_payload[175:160]!=keep||d_payload[176]!=last||d_payload[184:177]!=0||((d_payload[159:32]>>nb)!=0);
 assign c_ready=state==0;assign d_ready=state==2&&(bad||write_ready);
 assign request_valid=state==1;assign request_payload={8'b0,command[135:104],command[103:40],16'd63,8'd1,command[31:0],32'hffffffff,32'hffffffff,command[167:136]};
 assign write_valid=state==2&&d_valid&&!bad;
 assign write_payload={d_payload[159:32],(bad||malformed?8'd2:8'b0),last,(offset==0),nb,offset<<3,16'd63,command[31:0],32'hffffffff,32'hffffffff,command[167:136]};
 assign event_ready=!saved_valid;assign status_valid=state==3&&saved_valid;assign status_payload=saved_event;
 always @(posedge clk)begin
 if(!rst_n||clear)begin state<=0;offset<=0;bad<=0;saved_valid<=0;end
 else begin
 if(event_valid&&event_ready)begin saved_valid<=1;saved_event<=event_payload;if(event_payload[135:128]!=0)bad<=1;end
 case(state)
 0:if(c_valid&&c_ready)begin command<=c_payload;offset<=0;bad<=c_payload[39:32]!=0;state<=1;end
 1:if(request_valid&&request_ready)state<=2;
 2:if(d_valid&&d_ready)begin if(malformed)bad<=1;if(last)state<=3;else offset<=offset+16;end
 3:if(status_valid&&status_ready)begin saved_valid<=0;state<=0;end
 endcase
 end
 end
endmodule

// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_m07_bridge(
 input wire clk,rst_n,clear,
 input wire trigger_valid,output wire trigger_ready,input wire[95:0]trigger_tag,
 output reg binding_valid,input wire binding_ready,output reg[95:0]binding_tag,
 input wire binding_result_valid,output wire binding_result_ready,
 input wire[7:0]binding_status,input wire[511:0]binding_record,
 output reg check_valid,input wire check_ready,output reg[255:0]check_payload,
 output reg[7:0]check_client,input wire check_result_valid,output wire check_result_ready,
 input wire[7:0]check_status,input wire check_wait,
 output reg request_valid,input wire request_ready,output reg[255:0]request_payload,
 output reg write_valid,input wire write_ready,output reg[321:0]write_payload,
 input wire data_valid,output wire data_ready,input wire[321:0]data_payload,
 input wire event_valid,output wire event_ready,input wire[231:0]event_payload,
 output reg m07_cfg_valid,input wire m07_cfg_ready,output reg[447:0]m07_cfg_payload,
 input wire m07_sealed_valid,output wire m07_sealed_ready,input wire[231:0]m07_sealed_payload,
 output reg m08_sort_valid,input wire m08_sort_ready,output reg[231:0]m08_sort_payload,
 output reg[31:0]protocol_errors
);
 localparam IDLE=0,BIND_REQ=1,BIND_WAIT=2,RD_REQ=3,RD_DATA=4,
  CHECK_REQ=5,CHECK_WAIT=6,CFG=7,SEALED=8,WR_REQ=9,WR_DATA=10,
  WR_EVENT=11,PUBLISH=12,FAIL_PUBLISH=13;
 localparam[31:0] ABI=32'h4d370801;
 reg[3:0]state;reg[95:0]tag;reg[511:0]record;
 reg[1535:0]description;reg[3:0]beat_index;reg[2:0]check_index;
 reg[31:0]txn_seq,npoints,ntiles,references;
 reg[15:0]width,height;reg[63:0]screen_base,desc_base;
 reg[31:0]desc_capacity;reg read_event_seen,read_data_seen;
 reg[7:0]failure;reg[64:0]wide_value;
 wire[63:0]count_base=description[192+:64];
 wire[63:0]count_capacity=description[256+:64];
 wire[63:0]offset_base=description[320+:64];
 wire[63:0]offset_capacity=description[384+:64];
 wire[63:0]key_base=description[448+:64];
 wire[63:0]key_capacity=description[512+:64];
 wire bridge_event=event_valid&&event_payload[95:0]==tag&&event_payload[127:96]==9&&
  event_payload[231:168]==desc_base&&event_payload[167:136]==192;
 wire bridge_data=data_valid&&data_payload[95:0]==tag&&data_payload[127:96]==txn_seq&&
  data_payload[143:128]==9;
 assign trigger_ready=state==IDLE;
 assign binding_result_ready=state==BIND_WAIT;
 assign check_result_ready=state==CHECK_WAIT;
 assign data_ready=state==RD_DATA&&bridge_data;
 assign event_ready=(state==RD_DATA||state==WR_EVENT)&&bridge_event;
 assign m07_sealed_ready=state==SEALED&&!m08_sort_valid;

 function[255:0] memory_request;
  input[7:0]op;input[15:0]object_id;input[63:0]address;input[31:0]bytes;
  begin memory_request={8'd7,bytes,address,object_id,op,txn_seq,tag};end
 endfunction
 function[231:0] result_event;
  input[7:0]status;input[31:0]count;input[63:0]reference;
  begin result_event={reference,count,status,32'd9,tag};end
 endfunction
 function[255:0] range_request;
  input[7:0]op;input[15:0]object_id;input[63:0]address;input[31:0]bytes;
  begin range_request={8'd7,bytes,address,object_id,op,32'hb7000000|txn_seq[23:0],tag};end
 endfunction
 integer i;
 always @(posedge clk)begin
  if(!rst_n||clear)begin
   state<=IDLE;binding_valid<=0;check_valid<=0;request_valid<=0;write_valid<=0;
   m07_cfg_valid<=0;m08_sort_valid<=0;txn_seq<=1;protocol_errors<=0;
   read_event_seen<=0;read_data_seen<=0;failure<=0;
  end else begin
   if(m08_sort_valid&&m08_sort_ready)m08_sort_valid<=0;
   case(state)
    IDLE:if(trigger_valid&&trigger_ready)begin
     tag<=trigger_tag;failure<=0;binding_tag<=trigger_tag;binding_valid<=1;state<=BIND_REQ;
    end
    BIND_REQ:if(binding_valid&&binding_ready)begin binding_valid<=0;state<=BIND_WAIT;end
    BIND_WAIT:if(binding_result_valid)begin
     // Missing selector 7 means this frame did not opt in to the bridge.
     if(binding_status!=0)state<=IDLE;
     else begin
      record<=binding_record;desc_base<=binding_record[255:192];desc_capacity<=binding_record[287:256];
      npoints<=binding_record[319:288];width<=binding_record[335:320];height<=binding_record[351:336];
      screen_base<=binding_record[415:352];txn_seq<=txn_seq+1'b1;beat_index<=0;
      read_event_seen<=0;read_data_seen<=0;state<=RD_REQ;
     end
    end
    RD_REQ:begin
     if(!request_valid)begin request_payload<=memory_request(0,9,desc_base,192);request_valid<=1;end
     else if(request_ready)begin request_valid<=0;state<=RD_DATA;end
    end
    RD_DATA:begin
     if(data_valid&&bridge_data&&data_ready)begin
      if(data_payload[193:186]!=0||data_payload[183:176]!=128||data_payload[175:144]!={21'b0,beat_index,7'b0})begin
       failure<=2;state<=FAIL_PUBLISH;
      end else begin
       description[beat_index*128+:128]<=data_payload[321:194];
       if(data_payload[185])read_data_seen<=1;else beat_index<=beat_index+1'b1;
      end
     end
     if(event_valid&&bridge_event&&event_ready)begin
      if(event_payload[135:128]!=0)begin failure<=event_payload[135:128];state<=FAIL_PUBLISH;end
      else read_event_seen<=1;
     end
     if((read_data_seen||(data_valid&&bridge_data&&data_ready&&data_payload[185]))&&
        (read_event_seen||(event_valid&&bridge_event&&event_ready&&event_payload[135:128]==0)))begin
      wide_value=({49'b0,width}+65'd15)>>4;
      ntiles<=wide_value[31:0]*(({16'b0,height}+32'd15)>>4);
      if(record[447:416]!=ABI||desc_capacity!=192||desc_base[3:0]!=0||width==0||height==0||
         record[319:288]>32'd20000)begin failure<=2;state<=FAIL_PUBLISH;end
      else begin check_index<=0;state<=CHECK_REQ;end
     end
    end
    CHECK_REQ:begin
     if(!check_valid)begin
      check_client<=7;
      case(check_index)
       0:check_payload<=range_request(0,8,screen_base,(npoints<<5)+(npoints<<4));
       1:check_payload<=range_request(1,10,count_base,ntiles<<2);
       2:check_payload<=range_request(1,10,offset_base,(ntiles+1'b1)<<2);
       3:check_payload<=range_request(1,9,key_base,key_capacity[31:0]);
       default:check_payload<=range_request(1,9,desc_base,192);
      endcase
      check_valid<=1;
     end else if(check_ready)begin check_valid<=0;state<=CHECK_WAIT;end
    end
    CHECK_WAIT:if(check_result_valid)begin
     if(check_wait)state<=CHECK_REQ;
     else if(check_status!=0)begin failure<=check_status;state<=FAIL_PUBLISH;end
     else if(check_index==4)begin
      if(key_capacity[63:35]!=0||key_capacity[2:0]!=0||description[1535:1280]!=0||
         count_capacity<({32'b0,ntiles}<<2)||offset_capacity<(({32'b0,ntiles}+1)<<2))begin
       failure<=4;state<=FAIL_PUBLISH;
      end else begin
       m07_cfg_payload<={key_capacity[34:3],offset_base,count_base,key_base,screen_base,height,width,npoints,tag};
       m07_cfg_valid<=1;state<=CFG;
      end
     end else begin check_index<=check_index+1'b1;state<=CHECK_REQ;end
    end
    CFG:if(m07_cfg_valid&&m07_cfg_ready)begin m07_cfg_valid<=0;state<=SEALED;end
    SEALED:if(m07_sealed_valid&&m07_sealed_ready)begin
     if(m07_sealed_payload[95:0]!=tag||m07_sealed_payload[127:96]!=9||
        m07_sealed_payload[231:168]!=key_base)begin failure<=2;protocol_errors<=protocol_errors+1'b1;state<=FAIL_PUBLISH;end
     else if(m07_sealed_payload[135:128]!=0)begin
      // M08 always receives the adapted SORT-descriptor reference, including
      // failures.  Preserve the real M07 status but never expose key_base as
      // if it were a descriptor address.
      m08_sort_payload<=result_event(m07_sealed_payload[135:128],0,desc_base);
      m08_sort_valid<=1;state<=PUBLISH;
     end else if(m07_sealed_payload[167:136]>(key_capacity>>3))begin failure<=4;state<=FAIL_PUBLISH;end
     else begin
      references<=m07_sealed_payload[167:136];
      description[31:0]<=tag[31:0];description[63:32]<=tag[63:32];description[95:64]<=tag[95:64];
      description[127:96]<=ntiles;description[159:128]<=m07_sealed_payload[167:136];description[191:160]<=npoints;
      txn_seq<=txn_seq+1'b1;state<=WR_REQ;
     end
    end
    WR_REQ:begin
     if(!request_valid)begin request_payload<=memory_request(1,9,desc_base,192);request_valid<=1;end
     else if(request_ready)begin
      request_valid<=0;beat_index<=0;
      write_payload<={description[0+:128],8'b0,1'b0,1'b1,8'd128,32'd0,16'd9,txn_seq,tag};
      write_valid<=1;state<=WR_DATA;
     end
    end
    WR_DATA:begin
     if(write_valid&&write_ready)begin
      if(beat_index==11)begin write_valid<=0;state<=WR_EVENT;end
      else begin
       beat_index<=beat_index+1'b1;
       write_payload<={description[(beat_index+1'b1)*128+:128],8'b0,beat_index==10,1'b0,8'd128,
        {21'b0,beat_index+1'b1,7'b0},16'd9,txn_seq,tag};
      end
     end
    end
    WR_EVENT:if(event_valid&&bridge_event&&event_ready)begin
     if(event_payload[135:128]!=0)begin failure<=event_payload[135:128];state<=FAIL_PUBLISH;end
     else begin m08_sort_payload<=result_event(0,references,desc_base);m08_sort_valid<=1;state<=PUBLISH;end
    end
    FAIL_PUBLISH:if(!m08_sort_valid)begin m08_sort_payload<=result_event(failure,0,desc_base);m08_sort_valid<=1;state<=PUBLISH;end
    PUBLISH:if(m08_sort_valid&&m08_sort_ready)state<=IDLE;
    default:state<=IDLE;
   endcase
  end
 end
endmodule

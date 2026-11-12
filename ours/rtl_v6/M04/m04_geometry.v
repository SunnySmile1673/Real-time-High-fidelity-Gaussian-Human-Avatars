// Fixed V7 T3_Q500 production module; see external release documentation.
module m04_geometry(input wire clk,rst_n,start,cancel,input wire [63:0] world_base,camera_base,screen_base,kernel_base,
 input wire [31:0] count,output reg busy,done,error,output reg [7:0] error_status,
 output reg [15:0] error_object,output reg [31:0] error_index,output reg [63:0] error_ref,
 output reg req_valid,input wire req_ready,output reg [63:0] req_addr,output reg [31:0] req_bytes,output reg [15:0] req_object,
 input wire data_valid,input wire [127:0] data,input wire [31:0] data_offset,input wire data_last,
 output wire block_ready,input wire grant,output reg block_done,
 output reg write_valid,input wire write_ready,output wire [63:0] write_addr,output wire [15:0] write_object,output wire [31:0] write_bits,
 output wire write_data_valid,output wire [127:0] write_data,input wire [31:0] write_offset,input wire write_take,write_done,
 output wire [63:0] mul_valid,add_valid,output wire [2047:0] mul_a,mul_b,add_a,add_b,
 input wire [2047:0] mul_y,add_y);
 localparam IDLE=0,CAM_REQ=1,CAM_WAIT=2,SETUP_READY=3,SETUP_WAIT=4,
  WORLD_REQ=5,WORLD_WAIT=6,GEO_READY=7,GEO_WAIT=8,STORE=9,WRITE_REQ=10,OUTPUT=11,WAIT_ACK=12,FAIL=13;
 reg [3:0] state;reg [63:0] wb,cb,sb,kb;reg kernel_phase;reg [31:0] n,first;reg [3:0] batch_count;
 reg [479:0] cam;reg [127:0] limits;reg [1663:0] worlds;reg data_bad,opened;
 reg [7:0] starts;wire [7:0] engine_busy,engine_done,engine_error,engine_overflow;reg [7:0] completed;
 wire [127:0] kernel_record[0:7];reg [127:0] kernel_saved[0:7];
 wire [383:0] record[0:7];reg [383:0] saved[0:7];wire [127:0] computed[0:7];
 integer k,b,select_record;reg [8:0] record_bit;reg [383:0] selected_record;reg [127:0] outword;reg [31:0] rel;
 assign block_ready=state==SETUP_READY||state==GEO_READY;
 assign write_object=kernel_phase?16'd14:16'd8;
 assign write_addr=kernel_phase?kb:sb;assign write_bits=n*(kernel_phase?128:384);
 assign write_data_valid=state==OUTPUT;assign write_data=outword;
 always @*begin
  rel=write_offset-first*(kernel_phase?128:384);outword=0;record_bit=0;selected_record=0;
  if(kernel_phase)begin if(rel<batch_count*128)outword=kernel_saved[rel/128];end
  // rel is unsigned. Only [0, batch_count*384) is observable; batch_count <= 8.
  // Decode eight constant intervals: no general divider/remainder network.
  else if(rel<batch_count*384)begin
   for(select_record=0;select_record<8;select_record=select_record+1)
    if(rel>=select_record*384 && rel<(select_record+1)*384)begin
     record_bit=rel-select_record*384;
     selected_record=saved[select_record];
    end
   outword=selected_record[record_bit +: 128];
  end
 end
 genvar g;
 generate for(g=0;g<8;g=g+1)begin:engine
  wire [15:0] gid16=first[15:0]+g;
  m04_geometry_engine e(.clk(clk),.rst_n(rst_n&&!cancel),.start(starts[g]),.setup(state==SETUP_WAIT),
   .world(worlds[g*208 +: 208]),.camera(cam[399:0]),.limits(limits),.width(cam[463:448]),.height(cam[479:464]),.gid(gid16),
   .busy(engine_busy[g]),.done(engine_done[g]),.screen(record[g]),.kernel(kernel_record[g]),.numeric_error(engine_error[g]),.encoding_overflow(engine_overflow[g]),.computed_limits(computed[g]),
   .mul_valid(mul_valid[g*8 +: 8]),.add_valid(add_valid[g*8 +: 8]),
   .mul_a(mul_a[g*256 +: 256]),.mul_b(mul_b[g*256 +: 256]),.add_a(add_a[g*256 +: 256]),.add_b(add_b[g*256 +: 256]),
   .mul_y(mul_y[g*256 +: 256]),.add_y(add_y[g*256 +: 256]));
 end endgenerate
 task fail;input [7:0] code;begin
  error<=1;error_status<=code;state<=FAIL;req_valid<=0;error_index<=first;
  if(state==SETUP_READY||state==SETUP_WAIT)begin error_object<=2;error_ref<=cb;error_index<=32'hffffffff;end
  else if(state==GEO_READY)begin error_object<=7;error_ref<=wb+first*26;end
  else begin error_object<=kernel_phase?14:8;error_ref<=kernel_phase?kb+first*16:sb+first*48;end
 end endtask
 always @(posedge clk)begin
  if(!rst_n||cancel)begin busy<=0;done<=0;error<=0;req_valid<=0;write_valid<=0;state<=IDLE;starts<=0;block_done<=0;end
  else begin
   done<=0;starts<=0;block_done<=0;
   if(req_valid&&req_ready)req_valid<=0;
   if(write_valid&&write_ready)write_valid<=0;
   if(data_valid&&(state==CAM_WAIT||state==WORLD_WAIT))begin
    for(k=0;k<8;k=k+1)
     if((state==WORLD_WAIT||(data_offset/16+k)<28)&&data[k*16+10 +: 5]==31)data_bad<=1;
   end
   case(state)
    IDLE:if(start)begin
     wb<=world_base;cb<=camera_base;sb<=screen_base;kb<=kernel_base;kernel_phase<=1;n<=count;first<=0;opened<=0;busy<=1;error<=0;
     if(count==0)begin batch_count<=0;state<=WRITE_REQ;end
     else if(count>20000)fail(1);else state<=CAM_REQ;
    end
    CAM_REQ:begin req_addr<=cb;req_bytes<=60;req_object<=2;req_valid<=1;data_bad<=0;cam<=0;state<=CAM_WAIT;end
    CAM_WAIT:begin
     if(data_valid)for(k=0;k<128;k=k+1)if(data_offset+k<480)cam[data_offset+k]<=data[k];
     if(data_valid&&data_last)state<=SETUP_READY;
    end
    SETUP_READY:begin
     if(data_bad)fail(3);
     else if(cam[463:448]==0||cam[479:464]==0||cam[271:256]==0||cam[335:320]==0||cam[271]||cam[335])fail(1);
     else if(grant)begin starts<=1;state<=SETUP_WAIT;end
    end
    SETUP_WAIT:if(engine_done[0])begin
     block_done<=1;if(engine_error[0])fail(3);else begin limits<=computed[0];state<=WORLD_REQ;end
    end
    WORLD_REQ:begin
     batch_count<=n-first>=8?8:n-first;worlds<=0;data_bad<=0;
     req_addr<=wb+first*26;req_bytes<=(n-first>=8?8:n-first)*26;req_object<=7;req_valid<=1;state<=WORLD_WAIT;
    end
    WORLD_WAIT:begin
     if(data_valid)for(k=0;k<128;k=k+1)if(data_offset+k<1664)worlds[data_offset+k]<=data[k];
     if(data_valid&&data_last)state<=GEO_READY;
    end
    GEO_READY:if(data_bad)fail(3);else if(grant)begin
     starts<=(9'd1<<batch_count)-1'b1;completed<=0;state<=GEO_WAIT;
    end
    GEO_WAIT:begin
     completed<=completed|engine_done;
     for(k=0;k<8;k=k+1)if(engine_done[k])begin saved[k]<=record[k];kernel_saved[k]<=kernel_record[k];end
     if(((completed|engine_done)&((9'd1<<batch_count)-1'b1))==((9'd1<<batch_count)-1'b1))state<=STORE;
    end
    STORE:begin
     block_done<=1;
     if((engine_error&((9'd1<<batch_count)-1'b1))!=0)fail(3);
     else if((engine_overflow&((9'd1<<batch_count)-1'b1))!=0)fail(1);
     else if(!opened)state<=WRITE_REQ;else state<=OUTPUT;
    end
    WRITE_REQ:begin write_valid<=1;state<=OUTPUT;opened<=1;end
    OUTPUT:if(write_take&&write_offset+128>=(first+batch_count)*(kernel_phase?128:384))begin
     first<=first+batch_count;
     if(first+batch_count==n)state<=WAIT_ACK;else state<=WORLD_REQ;
    end
    WAIT_ACK:if(write_done)begin
     if(kernel_phase)begin
      // Publish KERNEL first, then SCREEN. Both are whole-object writes.
      // Replay the unchanged WORLD/camera through the same arithmetic: no
      // full-frame buffer, extra lanes, or simultaneous write contexts.
      kernel_phase<=0;first<=0;opened<=0;
      if(n==0)state<=WRITE_REQ;else state<=WORLD_REQ;
     end else begin done<=1;busy<=0;state<=IDLE;end
    end
    FAIL:busy<=0;
    default:;
   endcase
  end
 end
endmodule

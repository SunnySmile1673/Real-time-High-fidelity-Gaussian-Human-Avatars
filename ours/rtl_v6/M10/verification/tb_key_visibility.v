`timescale 1ns/1ps
module tb_key_visibility;
reg clk=0;always #1 clk=~clk;
reg rst_n=0,flush_valid=0;reg[31:0]flush_epoch=12;
reg cancel_valid=0;reg[95:0]cancel_tag={32'd101,32'd1,32'd11};wire cancel_recorded;
reg[5:0]pin_valid=0;reg[575:0]pin_tags=0;reg[31:0]cfg_task=101,query_task=101;
reg[15:0]cfg_object=7;reg[7:0]cfg_writer=6;reg[95:0]image_tag=0;reg[63:0]image_base=0;reg[31:0]image_bytes=0;wire image_allowed;
reg cfg_valid=0;wire cfg_ready;reg[511:0]cfg_payload=0;wire cfg_result_valid;reg cfg_result_ready=1;wire[231:0]cfg_result_payload;
reg query_valid=0;wire query_ready;reg[255:0]query_payload=0;reg[7:0]query_client=6;
wire result_valid;reg result_ready=0;wire[7:0]result_status;wire result_wait;wire[6:0]result_region;wire[31:0]result_nbits;
reg acquire_valid=0;reg[6:0]acquire_region=0;reg complete_valid=0;wire complete_ready;reg[6:0]complete_region=0;reg[231:0]complete_payload=0;reg complete_write=1;
wire completion_valid;reg completion_ready=1;wire[231:0]completion_payload;wire model_sealed;wire[31:0]model_id;wire idle;wire[31:0]protocol_errors;
m10_regions #(.KEY_READY_ENABLE(1),.KEY_WORDS(104)) dut(.image_lookup_tag(image_tag),.image_lookup_base(image_base),.image_lookup_bytes(image_bytes),.image_lookup_valid(image_allowed),.cancel_valid(cancel_valid),.cancel_tag(cancel_tag),.cancel_recorded(cancel_recorded),.pin_valid(pin_valid),.pin_tags(pin_tags),.query_lease_conflict(1'b0),.retire_valid(1'b0),.retire_tag(96'b0),.clk(clk),.rst_n(rst_n),.flush_valid(flush_valid),.flush_epoch(flush_epoch),
.cfg_valid(cfg_valid),.cfg_ready(cfg_ready),.cfg_payload(cfg_payload),.cfg_result_valid(cfg_result_valid),.cfg_result_ready(cfg_result_ready),.cfg_result_payload(cfg_result_payload),
.query_valid(query_valid),.query_ready(query_ready),.query_payload(query_payload),.query_client(query_client),.result_valid(result_valid),.result_ready(result_ready),.result_status(result_status),.result_wait(result_wait),.result_region(result_region),.result_nbits(result_nbits),
.acquire_valid(acquire_valid),.acquire_region(acquire_region),.complete_valid(complete_valid),.complete_ready(complete_ready),.complete_region(complete_region),.complete_payload(complete_payload),.complete_write(complete_write),
.completion_valid(completion_valid),.completion_ready(completion_ready),.completion_payload(completion_payload),.fence_valid(1'b0),.fence_ready(),.fence_tag(96'b0),.fence_mode(2'b0),.fence_result_valid(),.fence_result_ready(1'b1),.fence_drained(),.fence_visible(),.query_anchor_mask(2'b0),.anchor_local0(32'b0),.anchor_local1(32'b0),.model_sealed(model_sealed),.model_id(model_id),.idle(idle),.protocol_errors(protocol_errors));
integer cycle=0,cases=0,events=0;reg[7:0]last_cfg_status;
always @(posedge clk)if(rst_n)begin
 cycle=cycle+1;if(cycle>20000)begin $display("FAIL regions timeout state=%d",dut.state);$finish;end
 if(cfg_result_valid&&cfg_result_ready)begin events=events+1;last_cfg_status=cfg_result_payload[135:128];end
end
 task configure;input[15:0]kind;input[63:0]base;input[31:0]capacity;input[7:0]flags;input[7:0]expected;
 integer old_events;
 begin
 old_events=events;@(negedge clk);cfg_payload=0;cfg_payload[31:0]=32'h31434d41;cfg_payload[47:32]=1;cfg_payload[63:48]=kind;
 cfg_payload[95:64]=11;cfg_payload[127:96]=1;cfg_payload[159:128]=cfg_task;cfg_payload[175:160]=cfg_object;cfg_payload[183:176]=flags;cfg_payload[191:184]=cfg_writer;
 cfg_payload[255:192]=base;cfg_payload[287:256]=capacity;cfg_payload[335:320]=cfg_object==15?8:cfg_object==17?32:416;cfg_payload[351:336]=cfg_object==15?capacity/8:cfg_object==17?capacity/32:2;
 cfg_payload[383:352]=123;cfg_payload[415:384]=32'h0104060a;cfg_payload[447:416]=32'h4d350201;cfg_payload[479:448]=32'h00020001;
 cfg_valid=1;@(posedge clk);while(!cfg_ready)@(posedge clk);@(negedge clk);cfg_valid=0;
 while(events==old_events)@(negedge clk);if(last_cfg_status!==expected)begin $display("FAIL config status expected=%d actual=%d",expected,last_cfg_status);$finish;end
 cases=cases+1;
 end endtask
 task query;input[7:0]op;input[63:0]addr;input[31:0]bytes;input[7:0]expected;input wait_expected;
 begin
 @(negedge clk);query_payload={8'b0,bytes,addr,cfg_object,op,32'd1,query_task,32'd1,32'd11};query_valid=1;
 @(posedge clk);while(!query_ready)@(posedge clk);@(negedge clk);query_valid=0;
 while(!result_valid)@(negedge clk);
 if(result_status!==expected||result_wait!==wait_expected)begin $display("FAIL query status=%d wait=%b expected=%d/%b",result_status,result_wait,expected,wait_expected);$finish;end
 cases=cases+1;result_ready=1;@(negedge clk);result_ready=0;
 end endtask
 task confirm;input[63:0]addr;input[31:0]bytes;input[7:0]status;
 begin
 while(!idle)@(negedge clk);
 acquire_region=0;acquire_valid=1;@(negedge clk);acquire_valid=0;
 complete_payload={addr,bytes,status,{16'b0,cfg_object},cfg_task,32'd1,32'd11};complete_region=0;complete_valid=1;
 @(posedge clk);while(!complete_ready)@(posedge clk);@(negedge clk);complete_valid=0;
 while(!completion_valid)@(negedge clk);
 if(completion_payload[135:128]!==status)begin $display("FAIL completion");$finish;end
 @(negedge clk);
 end endtask
initial begin
 repeat(3)@(negedge clk);rst_n=1;cfg_object=9;cfg_writer=255;
 configure(1,64'h1000,832,8'h43,0);configure(2,0,0,0,0);
 query(0,64'h1000,8,0,1);
 confirm(64'h1300,8,0);query(0,64'h1300,8,0,0);query(0,64'h1300,16,0,1);
 confirm(64'h1000,8,0);query(0,64'h1000,8,0,0);query(0,64'h1000,16,0,1);
 confirm(64'h1008,8,0);query(0,64'h1000,16,0,0);
 confirm(64'h1010,8,5);query(0,64'h1010,8,0,1);
 cfg_task=202;query_task=202;configure(1,64'h1000,832,8'h43,0);query(0,64'h1000,8,0,1);
 cfg_task=203;query_task=203;cfg_object=15;cfg_writer=8;configure(1,64'h1000,832,8'h43,0);
 query(0,64'h1000,8,0,1);confirm(64'h1300,8,0);query(0,64'h1300,8,0,0);
 cfg_task=204;query_task=204;cfg_object=17;configure(1,64'h1000,832,8'h43,0);
 query(0,64'h1000,32,0,1);confirm(64'h1300,32,0);query(0,64'h1300,32,0,0);
 $display("PASS KEY_VISIBILITY exact committed keys, holes, failure and generation reset");$finish;
end
endmodule

// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_store #(parameter INITIAL_LOCAL=0)(
input wire clk,rst_n,flush_valid,
input wire i0310_valid,output wire i0310_ready,input wire[409:0]i0310_payload,
input wire[7:0]i0910p_valid,output wire[7:0]i0910p_ready,input wire[1607:0]i0910p_payload,
input wire i0410e_valid,output wire i0410e_ready,input wire[231:0]i0410e_payload,
input wire i0510e_valid,output wire i0510e_ready,input wire[231:0]i0510e_payload,
input wire i0910e_valid,output wire i0910e_ready,input wire[231:0]i0910e_payload,
output wire i1005c_valid,input wire i1005c_ready,output wire[409:0]i1005c_payload,
output wire i1009c_valid,input wire i1009c_ready,output wire[409:0]i1009c_payload,
output wire i1003_valid,input wire i1003_ready,output wire[231:0]i1003_payload,
input wire[31:0]flush_epoch,
output wire flush_ack,
input wire ih10c_valid,
output wire ih10c_ready,
input wire[167:0]ih10c_payload,
input wire ih10_valid,
output wire ih10_ready,
input wire[184:0]ih10_payload,
output wire i1001_valid,
input wire i1001_ready,
output wire[320:0]i1001_payload,
output wire i10host_valid,
input wire i10host_ready,
output wire[231:0]i10host_payload,
output wire i10ddr_valid,
input wire i10ddr_ready,
output wire[167:0]i10ddr_payload,
output wire i10ddrw_valid,
input wire i10ddrw_ready,
output wire[616:0]i10ddrw_payload,
input wire iddr10_valid,
output wire iddr10_ready,
input wire[616:0]iddr10_payload,
output wire[63:0]bus_read_bytes,bus_write_bytes,
output wire[31:0]protocol_errors,
input wire i0110_valid,
output wire i0110_ready,
input wire[255:0]i0110_payload,
input wire i0210r_valid,
output wire i0210r_ready,
input wire[255:0]i0210r_payload,
input wire i0610r_valid,
output wire i0610r_ready,
input wire[255:0]i0610r_payload,
input wire i0810r_valid,
output wire i0810r_ready,
input wire[255:0]i0810r_payload,
input wire i0910r_valid,
output wire i0910r_ready,
input wire[255:0]i0910r_payload,
input wire i0210a_valid,
output wire i0210a_ready,
input wire[255:0]i0210a_payload,
input wire i0210w_valid,
output wire i0210w_ready,
input wire[321:0]i0210w_payload,
input wire i0410a_valid,
output wire i0410a_ready,
input wire[255:0]i0410a_payload,
input wire i0410w_valid,
output wire i0410w_ready,
input wire[321:0]i0410w_payload,
input wire i0510a_valid,
output wire i0510a_ready,
input wire[255:0]i0510a_payload,
input wire i0510w_valid,
output wire i0510w_ready,
input wire[321:0]i0510w_payload,
input wire i0610a_valid,
output wire i0610a_ready,
input wire[255:0]i0610a_payload,
input wire i0610w_valid,
output wire i0610w_ready,
input wire[321:0]i0610w_payload,
input wire i0710a_valid,
output wire i0710a_ready,
input wire[255:0]i0710a_payload,
input wire i0710w_valid,
output wire i0710w_ready,
input wire[321:0]i0710w_payload,
output wire m07_cfg_valid,
input wire m07_cfg_ready,
output wire[447:0]m07_cfg_payload,
input wire m07_sealed_valid,
output wire m07_sealed_ready,
input wire[231:0]m07_sealed_payload,
output wire m08_sort_valid,
input wire m08_sort_ready,
output wire[231:0]m08_sort_payload,
input wire i0810a_valid,
output wire i0810a_ready,
input wire[255:0]i0810a_payload,
input wire i0810w_valid,
output wire i0810w_ready,
input wire[321:0]i0810w_payload,
output wire i1001d_valid,
input wire i1001d_ready,
output wire[321:0]i1001d_payload,
output wire i1002d_valid,
input wire i1002d_ready,
output wire[321:0]i1002d_payload,
output wire i1006d_valid,
input wire i1006d_ready,
output wire[321:0]i1006d_payload,
output wire i1008d_valid,
input wire i1008d_ready,
output wire[321:0]i1008d_payload,
output wire i1009d_valid,
input wire i1009d_ready,
output wire[321:0]i1009d_payload,
output wire i1001e_valid,
input wire i1001e_ready,
output wire[231:0]i1001e_payload,
output wire i1002e_valid,
input wire i1002e_ready,
output wire[231:0]i1002e_payload,
output wire i1004e_valid,
input wire i1004e_ready,
output wire[231:0]i1004e_payload,
output wire i1005e_valid,
input wire i1005e_ready,
output wire[231:0]i1005e_payload,
output wire i1006e_valid,
input wire i1006e_ready,
output wire[231:0]i1006e_payload,
output wire i1007e_valid,
input wire i1007e_ready,
output wire[231:0]i1007e_payload,
output wire i1008e_valid,
input wire i1008e_ready,
output wire[231:0]i1008e_payload,
output wire i1009e_valid,
input wire i1009e_ready,
output wire[231:0]i1009e_payload);
 // DC-compatible known-one test; preserve the original X/Z rejection.
 function dc_bit_is_one;
 input value;
 begin
  case(value)
   1'b1: dc_bit_is_one=1'b1;
   default: dc_bit_is_one=1'b0;
  endcase
 end
 endfunction

wire[11:0]rv,rr,wv,wr,dv,dr,ev,er;wire[3071:0]rp;wire[3863:0]wp,dp;wire[2783:0]ep;
wire dma_ack,host_ack;wire hv,hr;wire[255:0]hp;wire hwv,hwr;wire[321:0]hwp;
reg host_busy,host_control_select,host_upload_select,flushing;reg[31:0]new_epoch;reg flush_report;
wire fhv,fhready,fhwv,fhwready,upv,upready,upwv,upwready,upc_ready,upd_ready,up_event_valid,up_event_ready,frame_dma_event_ready;wire[255:0]fhp,upp;wire[321:0]fhwp,upwp;wire[231:0]up_event;
wire[11:0]drv,drr,dev,der;wire[3071:0]drp;wire[383:0]dnb;wire[2783:0]dep;
wire[12:0]all_drr,all_dv,all_dev,all_wr;wire[4185:0]all_dp;wire[3015:0]all_dep;
wire region_query_valid,region_query_ready,region_result_valid,region_result_ready,region_wait;
wire access_query_valid,access_query_ready,access_result_valid,access_result_ready;
wire bridge_check_valid,bridge_check_ready,bridge_check_result_valid,bridge_check_result_ready;
wire[255:0]region_query,access_query,bridge_check_payload;wire[7:0]region_client,access_query_client,bridge_check_client,region_status;wire[6:0]region_id;wire[31:0]region_nbits;
reg region_query_bridge;
wire region_acquire,region_complete_valid,region_complete_ready,region_complete_write,region_done,region_done_ready;
wire[6:0]region_acquired_id,region_completed_id;wire[231:0]region_completed,region_completion;
wire cfg_valid,cfg_ready,cfg_result_valid,cfg_result_ready;wire region_cfg_ready,region_cfg_result_valid,bind_cfg_ready,bind_cfg_result_valid;wire[231:0]region_cfg_result,bind_cfg_result;wire[511:0]cfg_payload;wire[231:0]cfg_result;
wire ctrl_c_ready,ctrl_d_ready,ctrl_event_valid,frame_c_ready,frame_d_ready,frame_event_valid;
wire[231:0]ctrl_event,frame_event;wire model_sealed;wire[31:0]model_id,region_errors,access_errors,dma_errors;
wire access_idle,regions_idle,local_clear;wire task_cancel_valid;wire[95:0]task_cancel_tag;wire dma_cancel_busy,access_cancel_busy,image_cancel_busy,cancel_recorded;
wire mode_context_valid,mode_context_ready,mode_context_result,mode_context_result_ready;wire[95:0]mode_context_tag;wire[511:0]mode_context_record;wire[7:0]mode_context_status;wire[1:0]binding_result_owner;
wire mode_fault_valid,mode_fault_ready,mode_status_valid,mode_status_ready,mode_idle;wire[231:0]mode_fault,mode_status;wire[63:0]mode_drain_cycles,mode_pre_cycles;
wire host_front_valid,host_front_ready;wire[231:0]host_front_payload;wire[1:0]host_merge_ready;
wire life_host_valid,life_host_ready,life_status_valid,life_status_ready;wire[231:0]life_host,life_status;
wire[232:0]host_tagged_payload;assign i10host_payload=host_tagged_payload[231:0];
wire repair_ready,repair_result_valid;wire[231:0]repair_result;
wire life_binding_valid,life_binding_ready,life_binding_result,life_binding_result_ready;wire[95:0]life_binding_tag;wire[15:0]life_binding_selector;
wire bridge_binding_valid,bridge_binding_ready,bridge_binding_result,bridge_binding_result_ready;wire[95:0]bridge_binding_tag;
wire binding_valid,binding_ready,binding_result_valid,binding_result_ready;wire[95:0]binding_tag;wire[15:0]binding_selector;wire[511:0]binding_record;wire[7:0]binding_status;
wire fence_valid,fence_ready,fence_result_valid,fence_result_ready,fence_drained,fence_visible;wire[95:0]fence_tag;wire[1:0]fence_mode,anchor_mask,completion_anchor_mask;wire[31:0]anchor_local0,anchor_local1;
wire cancel5_valid,cancel5_ready,cancel9_valid,cancel9_ready,frame5_valid,frame5_ready,frame9_valid,frame9_ready;wire[409:0]cancel5, cancel9,frame5,frame9;
wire mode5_valid,mode5_ready,mode9_valid,mode9_ready;wire[409:0]mode5,mode9;wire[2:0]c5ready,c9ready;
wire notice_valid,notice_ready;wire[231:0]notice_payload;
wire fault_valid,fault_ready;wire[231:0]fault_payload;wire[2:0]fault_in_ready;
wire image_cfg_valid,image_cfg_ready,image_done_valid,image_done_ready,image_fault_valid,image_fault_ready;wire[511:0]image_cfg;wire[231:0]image_done,image_fault;
wire image_req_valid,image_req_ready,image_event_valid,image_event_ready,image_response_ready;wire[255:0]image_req;wire[511:0]image_line;wire[63:0]image_keep;wire[231:0]image_event;
wire bg_ready;wire retire_valid;wire[95:0]retire_tag;wire[31:0]life_errors,image_errors,next_delivery;wire[3:0]occupied;
wire[5:0]pin_valid;wire[575:0]pin_tags;wire lease_request_ready,lease_conflict;wire[31:0]lease_errors;
wire input_slot_valid;wire[2:0]input_slot;
wire image_region_valid;wire[31:0]image_region_bytes=image_cfg[335:320]*image_cfg[351:336]*32'd8;
wire lifecycle_command_ready;wire[7:0]pixel_input_ready;
wire bridge_trigger_ready,bridge_request_valid,bridge_request_ready,bridge_write_valid,bridge_write_ready;
wire bridge_data_ready,bridge_event_ready;wire[255:0]bridge_request_payload;wire[321:0]bridge_write_payload;
wire[31:0]bridge_errors;
assign i0310_ready=lifecycle_command_ready&&!flush_valid&&!flushing;
assign i0910p_ready=pixel_input_ready&{8{!flush_valid&&!flushing}};
wire lease_retire=retire_valid||(life_status_valid&&life_status_ready&&life_status[127:96]==0&&life_status[135:128]==6&&life_status[167:136]==1);
assign drr=all_drr[11:0];assign image_req_ready=all_drr[12];assign dev=all_dev[11:0];assign dep=all_dep[2783:0];assign dv=all_dv[11:0];assign dp=all_dp[3863:0];assign wr=all_wr[11:0];
wire[2:0]status_ready;reg flush_status_valid;wire[231:0]flush_status={64'b0,32'd3,8'b0,32'b0,64'b0,new_epoch};
assign cfg_ready=cfg_payload[63:48]==3?bind_cfg_ready:cfg_payload[63:48]==5?repair_ready:region_cfg_ready;
assign cfg_result_valid=bind_cfg_result_valid||region_cfg_result_valid||repair_result_valid;
assign cfg_result=bind_cfg_result_valid?bind_cfg_result:region_cfg_result_valid?region_cfg_result:repair_result;
assign host_front_ready=host_merge_ready[0];assign life_host_ready=host_merge_ready[1];
m10_event_merge #(.INPUTS(2),.W(233)) host_events(.clk(clk),.rst_n(rst_n),.clear(local_clear),.in_valid({life_host_valid,host_front_valid}),.in_ready(host_merge_ready),.in_payload({1'b1,life_host,1'b0,host_front_payload}),.out_valid(i10host_valid),.out_ready(i10host_ready),.out_payload(host_tagged_payload));
assign mode_status_ready=status_ready[0];assign life_status_ready=status_ready[1];
m10_event_merge #(.INPUTS(3)) scheduler_events(clk,rst_n,local_clear,{flush_status_valid,life_status_valid,mode_status_valid},status_ready,{flush_status,life_status,mode_status},i1003_valid,i1003_ready,i1003_payload);
assign mode_fault_ready=fault_in_ready[0];assign image_fault_ready=fault_in_ready[1];assign i0410e_ready=fault_in_ready[2];
m10_event_merge #(.INPUTS(3)) faults(clk,rst_n,local_clear,{dc_bit_is_one(i0410e_valid),image_fault_valid,mode_fault_valid},fault_in_ready,{i0410e_payload,image_fault,mode_fault},fault_valid,fault_ready,fault_payload);
// Queries carry an owner through the binding table, so a stalled response can
// never be consumed by the other requester.
assign binding_valid=mode_context_valid||life_binding_valid||bridge_binding_valid;
assign binding_tag=mode_context_valid?mode_context_tag:life_binding_valid?life_binding_tag:bridge_binding_tag;
assign binding_selector=mode_context_valid?16'd5:life_binding_valid?life_binding_selector:16'd7;
assign mode_context_ready=binding_ready&&mode_context_valid;
assign life_binding_ready=binding_ready&&!mode_context_valid&&life_binding_valid;
assign bridge_binding_ready=binding_ready&&!mode_context_valid&&!life_binding_valid;
assign mode_context_result=binding_result_valid&&binding_result_owner==0;
assign life_binding_result=binding_result_valid&&binding_result_owner==1;
assign bridge_binding_result=binding_result_valid&&binding_result_owner==2;
assign mode_context_record=binding_record;assign mode_context_status=binding_status;
assign binding_result_ready=binding_result_owner==0?mode_context_result_ready:binding_result_owner==1?life_binding_result_ready:bridge_binding_result_ready;
m10_bindings bindings(.clk(clk),.rst_n(rst_n),.clear(local_clear),
.pin_valid(pin_valid),.pin_tags(pin_tags),
.cfg_valid(cfg_valid&&cfg_payload[63:48]==3),.cfg_ready(bind_cfg_ready),.cfg_payload(cfg_payload),
.cfg_result_valid(bind_cfg_result_valid),.cfg_result_ready(cfg_result_ready),.cfg_result_payload(bind_cfg_result),
.query_valid(binding_valid),.query_ready(binding_ready),.query_tag(binding_tag),.query_selector(binding_selector),.query_owner(mode_context_valid?2'd0:life_binding_valid?2'd1:2'd2),
.result_valid(binding_result_valid),.result_ready(binding_result_ready),.result_status(binding_status),.result_payload(binding_record),.result_owner(binding_result_owner),.retire_valid(retire_valid),.retire_tag(retire_tag));
m10_mode mode_control(.clk(clk),.rst_n(rst_n),.clear(local_clear),
.i0510e_valid(i0510e_valid),.i0510e_ready(i0510e_ready),.i0510e_payload(i0510e_payload),.i0910e_valid(i0910e_valid),.i0910e_ready(i0910e_ready),.i0910e_payload(i0910e_payload),
.i1005c_valid(mode5_valid),.i1005c_ready(mode5_ready),.i1005c_payload(mode5),.i1009c_valid(mode9_valid),.i1009c_ready(mode9_ready),.i1009c_payload(mode9),
.context_valid(mode_context_valid),.context_ready(mode_context_ready),.context_tag(mode_context_tag),
.context_result_valid(mode_context_result),.context_result_ready(mode_context_result_ready),.context_status(mode_context_status),.context_base(mode_context_record[255:192]),.context_count(mode_context_record[447:416]),
.notice_valid(notice_valid),.notice_ready(notice_ready),.notice_payload(notice_payload),.fault_valid(mode_fault_valid),.fault_ready(mode_fault_ready),.fault_payload(mode_fault),.status_valid(mode_status_valid),.status_ready(mode_status_ready),.status_payload(mode_status),.mode_idle(mode_idle),.drain_cycles(mode_drain_cycles),.pre_cycles(mode_pre_cycles));
assign mode5_ready=c5ready[0];assign frame5_ready=c5ready[1];assign cancel5_ready=c5ready[2];
assign mode9_ready=c9ready[0];assign frame9_ready=c9ready[1];assign cancel9_ready=c9ready[2];
m10_event_merge #(.INPUTS(3),.W(410)) commands5(clk,rst_n,local_clear,{cancel5_valid,frame5_valid,mode5_valid},c5ready,{cancel5,frame5,mode5},i1005c_valid,i1005c_ready,i1005c_payload);
m10_event_merge #(.INPUTS(3),.W(410)) commands9(clk,rst_n,local_clear,{cancel9_valid,frame9_valid,mode9_valid},c9ready,{cancel9,frame9,mode9},i1009c_valid,i1009c_ready,i1009c_payload);
m10_lifecycle #(.INITIAL_LOCAL(INITIAL_LOCAL)) lifecycle(.clk(clk),.rst_n(rst_n),.clear(local_clear),.model_ready(model_sealed),
.i0310_valid((dc_bit_is_one(i0310_valid))&&!flush_valid&&!flushing),.i0310_ready(lifecycle_command_ready),.i0310_payload(i0310_payload),.i1003_valid(life_status_valid),.i1003_ready(life_status_ready),.i1003_payload(life_status),
.repair_valid(cfg_valid&&cfg_payload[63:48]==5),.repair_ready(repair_ready),.repair_payload(cfg_payload),.repair_result_valid(repair_result_valid),.repair_result_ready(cfg_result_ready),.repair_result_payload(repair_result),
.binding_valid(life_binding_valid),.binding_ready(life_binding_ready),.binding_tag(life_binding_tag),.binding_selector(life_binding_selector),.binding_result_valid(life_binding_result),.binding_result_ready(life_binding_result_ready),.binding_status(binding_status),.binding_record(binding_record),
.fence_valid(fence_valid),.fence_ready(fence_ready),.fence_tag(fence_tag),.fence_mode(fence_mode),.fence_result_valid(fence_result_valid),.fence_result_ready(fence_result_ready),.fence_drained(fence_drained),.fence_visible(fence_visible),
.cancel_valid(task_cancel_valid),.cancel_tag(task_cancel_tag),.cancel_busy(dma_cancel_busy||access_cancel_busy||image_cancel_busy),.cancel_recorded(cancel_recorded),
.cancel5_valid(cancel5_valid),.cancel5_ready(cancel5_ready),.cancel5_payload(cancel5),.cancel9_valid(cancel9_valid),.cancel9_ready(cancel9_ready),.cancel9_payload(cancel9),
.notice_valid(notice_valid),.notice_ready(notice_ready),.notice_payload(notice_payload),.fault_valid(fault_valid),.fault_ready(fault_ready),.fault_payload(fault_payload),
.host_valid(life_host_valid),.host_ready(life_host_ready),.host_payload(life_host),.host_committed(i10host_valid&&i10host_ready&&host_tagged_payload[232]&&i10host_payload[127:96]==13&&i10host_payload[135:128]==0),.host_commit_payload(i10host_payload),
.image_cfg_valid(image_cfg_valid),.image_cfg_ready(image_cfg_ready),.image_cfg_payload(image_cfg),.image_done_valid(image_done_valid),.image_done_ready(image_done_ready),.image_done_payload(image_done),
.frame5_valid(frame5_valid),.frame5_ready(frame5_ready),.frame5_payload(frame5),.frame9_valid(frame9_valid),.frame9_ready(frame9_ready),.frame9_payload(frame9),
.retire_valid(retire_valid),.retire_tag(retire_tag),.access_tag(access_query[95:0]),.access_anchor_mask(anchor_mask),.completion_tag(region_completed[95:0]),.completion_anchor_mask(completion_anchor_mask),.anchor_local0(anchor_local0),.anchor_local1(anchor_local1),.frame_occupied(occupied),.pin_valid(pin_valid),.pin_tags(pin_tags),.next_delivery(next_delivery),.protocol_errors(life_errors));
m10_leases key_leases(.clk(clk),.rst_n(rst_n),.clear(local_clear),
.request_valid(i0810a_valid&&i0810a_ready&&i0810a_payload[151:136]==17),.request_ready(lease_request_ready),.request_payload(i0810a_payload),
.write_valid(i0810w_valid),.write_ready(i0810w_ready),.write_payload(i0810w_payload),.event_valid(ev[10]),.event_ready(er[10]),.event_payload(ep[2320+:232]),
.release_valid(notice_valid&&notice_ready),.release_payload(notice_payload),.retire_valid(lease_retire),.retire_tag(retire_valid?retire_tag:life_status[95:0]),
.query_valid(access_query_valid),.query_payload(access_query),.conflict(lease_conflict),.protocol_errors(lease_errors));
m10_image image_store(.clk(clk),.rst_n(rst_n),.clear(local_clear),.cfg_valid(image_cfg_valid),.cfg_ready(image_cfg_ready),.cfg_payload(image_cfg),
.cfg_authorized(image_region_valid),
.pixel_valid(i0910p_valid&{8{!flush_valid&&!flushing}}),.pixel_ready(pixel_input_ready),.pixel_payload(i0910p_payload),.bg_valid(i0910r_valid&&i0910r_payload[135:128]==2&&!flush_valid&&!flushing),.bg_ready(bg_ready),.bg_payload(i0910r_payload),
.request_valid(image_req_valid),.request_ready(image_req_ready),.request_payload(image_req),.line_data(image_line),.line_keep(image_keep),
.response_valid(all_dev[12]),.response_ready(image_response_ready),.response_payload(all_dep[2784+:232]),.event_valid(image_event_valid),.event_ready(image_event_ready),.event_payload(image_event),
.done_valid(image_done_valid),.done_ready(image_done_ready),.done_payload(image_done),.fault_valid(image_fault_valid),.fault_ready(image_fault_ready),.fault_payload(image_fault),
.cancel_valid(task_cancel_valid),.cancel_tag(task_cancel_tag),.cancel_busy(image_cancel_busy),.retire_valid(retire_valid),.retire_tag(retire_tag),.protocol_errors(image_errors));
wire stop=flush_valid||flushing;assign local_clear=dma_ack;
assign flush_ack=flush_report;
assign protocol_errors=dma_errors+region_errors+access_errors+life_errors+image_errors+lease_errors+bridge_errors;
assign ih10c_ready=!host_busy&&!stop&&(ih10c_payload[39:32]==1?frame_c_ready:ih10c_payload[39:32]==0?upc_ready:ctrl_c_ready);
assign ih10_ready=host_busy&&!stop&&(host_upload_select?upd_ready:host_control_select?ctrl_d_ready:frame_d_ready);
assign host_front_valid=host_upload_select?up_event_valid:host_control_select?ctrl_event_valid:frame_event_valid;
assign host_front_payload=host_upload_select?up_event:host_control_select?ctrl_event:frame_event;
always @(posedge clk)begin
 if(!rst_n)begin host_busy<=0;host_control_select<=0;host_upload_select<=0;flushing<=0;new_epoch<=0;flush_report<=0;flush_status_valid<=0;end
 else begin
 flush_report<=0;
 if(flush_status_valid&&status_ready[2])flush_status_valid<=0;
 if(flush_valid&&!flushing)begin flushing<=1;new_epoch<=flush_epoch;end
 if(dma_ack&&flushing)begin flushing<=0;host_busy<=0;flush_report<=1;flush_status_valid<=1;end
 if(ih10c_valid&&ih10c_ready)begin host_busy<=1;host_control_select<=ih10c_payload[39:32]!=1&&ih10c_payload[39:32]!=0;host_upload_select<=ih10c_payload[39:32]==0;end
 if((host_front_valid&&host_front_ready)||(i1001_valid&&i1001_ready))host_busy<=0;
 end
end
m10_host_control host_control(.clk(clk),.rst_n(rst_n),.flush_valid(local_clear),
.c_valid(ih10c_valid&&ih10c_ready&&ih10c_payload[39:32]!=1&&ih10c_payload[39:32]!=0),.c_ready(ctrl_c_ready),.c_payload(ih10c_payload),
.d_valid(ih10_valid&&host_busy&&host_control_select&&!stop),.d_ready(ctrl_d_ready),.d_payload(ih10_payload),
.apply_valid(cfg_valid),.apply_ready(cfg_ready),.apply_payload(cfg_payload),
.result_valid(cfg_result_valid),.result_ready(cfg_result_ready),.result_payload(cfg_result),
.event_valid(ctrl_event_valid),.event_ready(host_front_ready&&host_control_select),.event_payload(ctrl_event));
// Access and the control bridge share the region checker.  The accepted
// source is remembered until its result handshake, so responses cannot cross.
assign region_query_valid=access_query_valid||bridge_check_valid;
assign region_query=access_query_valid?access_query:bridge_check_payload;
assign region_client=access_query_valid?access_query_client:bridge_check_client;
assign access_query_ready=region_query_ready&&access_query_valid;
assign bridge_check_ready=region_query_ready&&!access_query_valid;
assign access_result_valid=region_result_valid&&!region_query_bridge;
assign bridge_check_result_valid=region_result_valid&&region_query_bridge;
assign region_result_ready=region_query_bridge?bridge_check_result_ready:access_result_ready;
always @(posedge clk)begin
 if(!rst_n||local_clear)region_query_bridge<=0;
 else if(region_query_valid&&region_query_ready)region_query_bridge<=!access_query_valid;
end
m10_regions #(.KEY_READY_ENABLE(1)) regions(.cancel_valid(task_cancel_valid),.cancel_tag(task_cancel_tag),.clk(clk),.rst_n(rst_n),.flush_valid(local_clear),.flush_epoch(new_epoch),
.cfg_valid(cfg_valid&&cfg_payload[63:48]!=3&&cfg_payload[63:48]!=5),.cfg_ready(region_cfg_ready),.cfg_payload(cfg_payload),.cfg_result_valid(region_cfg_result_valid),.cfg_result_ready(cfg_result_ready),.cfg_result_payload(region_cfg_result),
.query_valid(region_query_valid),.query_ready(region_query_ready),.query_payload(region_query),.query_client(region_client),
.result_valid(region_result_valid),.result_ready(region_result_ready),.result_status(region_status),.result_wait(region_wait),.result_region(region_id),.result_nbits(region_nbits),
.acquire_valid(region_acquire),.acquire_region(region_acquired_id),
.complete_valid(region_complete_valid),.complete_ready(region_complete_ready),.complete_region(region_completed_id),.complete_payload(region_completed),.complete_write(region_complete_write),
.completion_valid(region_done),.completion_ready(region_done_ready),.completion_payload(region_completion),
.fence_valid(fence_valid),.fence_ready(fence_ready),.fence_tag(fence_tag),.fence_mode(fence_mode),.fence_result_valid(fence_result_valid),.fence_result_ready(fence_result_ready),.fence_drained(fence_drained),.fence_visible(fence_visible),.query_anchor_mask(anchor_mask),.complete_anchor_mask(completion_anchor_mask),.anchor_local0(anchor_local0),.anchor_local1(anchor_local1),.cancel_recorded(cancel_recorded),
.pin_valid(pin_valid),.pin_tags(pin_tags),.query_lease_conflict(lease_conflict),
.retire_valid(retire_valid),.retire_tag(retire_tag),
.input_lookup_base(ih10c_payload[103:40]),.input_lookup_valid(input_slot_valid),.input_lookup_slot(input_slot),
.image_lookup_tag(image_cfg[159:64]),.image_lookup_base(image_cfg[255:192]),.image_lookup_bytes(image_region_bytes),.image_lookup_valid(image_region_valid),
.model_sealed(model_sealed),.model_id(model_id),.idle(regions_idle),.protocol_errors(region_errors));
wire rejected_write_valid;wire[7:0]rejected_write_owner;wire[143:0]rejected_write_identity;
 m10_access access_control(.rejected_write_valid(rejected_write_valid),.rejected_write_owner(rejected_write_owner),.rejected_write_identity(rejected_write_identity),.cancel_valid(task_cancel_valid),.cancel_tag(task_cancel_tag),.cancel_busy(access_cancel_busy),.clk(clk),.rst_n(rst_n),.clear(local_clear),
.in_valid(rv&{12{!stop}}),.in_ready(rr),.in_payload(rp),
.dma_valid(drv),.dma_ready(drr),.dma_payload(drp),.dma_nbits(dnb),
.dma_event_valid(dev),.dma_event_ready(der),.dma_event_payload(dep),
.event_valid(ev),.event_ready(er),.event_payload(ep),
.query_valid(access_query_valid),.query_ready(access_query_ready),.query_payload(access_query),.query_client(access_query_client),
.result_valid(access_result_valid),.result_ready(access_result_ready),.result_status(region_status),.result_wait(region_wait),.result_region(region_id),.result_nbits(region_nbits),
.acquire_valid(region_acquire),.acquire_region(region_acquired_id),
.complete_valid(region_complete_valid),.complete_ready(region_complete_ready),.complete_region(region_completed_id),.complete_payload(region_completed),.complete_write(region_complete_write),
.completion_valid(region_done),.completion_ready(region_done_ready),.completion_payload(region_completion),.idle(access_idle),.protocol_errors(access_errors));
assign rv[0]=i0110_valid;assign i0110_ready=rr[0]&&!stop;assign rp[0+:256]=i0110_payload;assign wv[0]=0;assign wp[0+:322]=0;
assign rv[1]=i0210r_valid;assign i0210r_ready=rr[1]&&!stop;assign rp[256+:256]=i0210r_payload;assign wv[1]=0;assign wp[322+:322]=0;
assign rv[2]=i0610r_valid;assign i0610r_ready=rr[2]&&!stop;assign rp[512+:256]=i0610r_payload;assign wv[2]=0;assign wp[644+:322]=0;
assign rv[3]=i0810r_valid;assign i0810r_ready=rr[3]&&!stop;assign rp[768+:256]=i0810r_payload;assign wv[3]=0;assign wp[966+:322]=0;
assign rv[4]=i0910r_valid&&i0910r_payload[135:128]!=2;assign i0910r_ready=!stop&&(i0910r_payload[135:128]==2?bg_ready:rr[4]);assign rp[1024+:256]=i0910r_payload;assign wv[4]=0;assign wp[1288+:322]=0;
assign rv[5]=i0210a_valid;assign i0210a_ready=rr[5]&&!stop;assign rp[1280+:256]=i0210a_payload;assign wv[5]=i0210w_valid;assign i0210w_ready=wr[5];assign wp[1610+:322]=i0210w_payload;assign dr[5]=1;
assign rv[6]=i0410a_valid;assign i0410a_ready=rr[6]&&!stop;assign rp[1536+:256]=i0410a_payload;assign wv[6]=i0410w_valid;assign i0410w_ready=wr[6];assign wp[1932+:322]=i0410w_payload;assign dr[6]=1;
assign rv[7]=i0510a_valid;assign i0510a_ready=rr[7]&&!stop;assign rp[1792+:256]=i0510a_payload;assign wv[7]=i0510w_valid;assign i0510w_ready=wr[7];assign wp[2254+:322]=i0510w_payload;assign dr[7]=1;
assign rv[8]=i0610a_valid;assign i0610a_ready=rr[8]&&!stop;assign rp[2048+:256]=i0610a_payload;assign wv[8]=i0610w_valid;assign i0610w_ready=wr[8];assign wp[2576+:322]=i0610w_payload;assign dr[8]=1;
assign rv[9]=bridge_request_valid||i0710a_valid;
assign bridge_request_ready=rr[9]&&!stop&&bridge_request_valid;
assign i0710a_ready=rr[9]&&!stop&&!bridge_request_valid;
assign rp[2304+:256]=bridge_request_valid?bridge_request_payload:i0710a_payload;
assign wv[9]=bridge_write_valid||i0710w_valid;
assign bridge_write_ready=wr[9]&&bridge_write_valid;
assign i0710w_ready=wr[9]&&!bridge_write_valid;
assign wp[2898+:322]=bridge_write_valid?bridge_write_payload:i0710w_payload;
assign dr[9]=bridge_data_ready;
assign rv[10]=i0810a_valid&&(i0810a_payload[151:136]!=17||lease_request_ready);assign i0810a_ready=rr[10]&&!stop&&(i0810a_payload[151:136]!=17||lease_request_ready);assign rp[2560+:256]=i0810a_payload;assign wv[10]=i0810w_valid;assign i0810w_ready=wr[10];assign wp[3220+:322]=i0810w_payload;assign dr[10]=1;
assign i1001d_valid=dv[0];assign dr[0]=i1001d_ready;assign i1001d_payload=dp[0+:322];
assign i1002d_valid=dv[1];assign dr[1]=i1002d_ready;assign i1002d_payload=dp[322+:322];
assign i1006d_valid=dv[2];assign dr[2]=i1006d_ready;assign i1006d_payload=dp[644+:322];
assign i1008d_valid=dv[3];assign dr[3]=i1008d_ready;assign i1008d_payload=dp[966+:322];
assign i1009d_valid=dv[4];assign dr[4]=i1009d_ready;assign i1009d_payload=dp[1288+:322];
assign i1008e_valid=ev[10]||ev[3];reg i1008_lock,i1008_which;
 wire i1008_select=i1008_lock?i1008_which:ev[10];
 always @(posedge clk)begin if(!rst_n||flush_valid)i1008_lock<=0;else if(i1008e_valid)begin i1008_lock<=!i1008e_ready;i1008_which<=i1008_select;end end
 assign i1008e_payload=i1008_select?ep[2320+:232]:ep[696+:232];assign er[10]=i1008e_ready&&i1008_select;assign er[3]=i1008e_ready&&!i1008_select;
assign i1006e_valid=ev[8]||ev[2];reg i1006_lock,i1006_which;
 wire i1006_select=i1006_lock?i1006_which:ev[8];
 always @(posedge clk)begin if(!rst_n||flush_valid)i1006_lock<=0;else if(i1006e_valid)begin i1006_lock<=!i1006e_ready;i1006_which<=i1006_select;end end
 assign i1006e_payload=i1006_select?ep[1856+:232]:ep[464+:232];assign er[8]=i1006e_ready&&i1006_select;assign er[2]=i1006e_ready&&!i1006_select;
assign i1007e_valid=ev[9]&&!bridge_event_ready;assign i1007e_payload=ep[2088+:232];assign er[9]=bridge_event_ready?1'b1:i1007e_ready;
assign i1004e_valid=ev[6];assign i1004e_payload=ep[1392+:232];
wire bridge_trigger=ev[6]&&ep[1488+:32]==32'd8&&ep[1520+:8]==0;
assign er[6]=i1004e_ready&&(!bridge_trigger||bridge_trigger_ready);
assign i1002e_valid=ev[5]||ev[1];reg i1002_lock,i1002_which;
 wire i1002_select=i1002_lock?i1002_which:ev[5];
 always @(posedge clk)begin if(!rst_n||flush_valid)i1002_lock<=0;else if(i1002e_valid)begin i1002_lock<=!i1002e_ready;i1002_which<=i1002_select;end end
 assign i1002e_payload=i1002_select?ep[1160+:232]:ep[232+:232];assign er[5]=i1002e_ready&&i1002_select;assign er[1]=i1002e_ready&&!i1002_select;
assign i1001e_valid=ev[0];assign i1001e_payload=ep[0+:232];assign er[0]=i1001e_ready;
wire[1:0]image_merge_ready;assign er[4]=image_merge_ready[0];assign image_event_ready=image_merge_ready[1];
m10_event_merge #(.INPUTS(2)) m09_events(clk,rst_n,local_clear,{image_event_valid,ev[4]},image_merge_ready,{image_event,ep[928+:232]},i1009e_valid,i1009e_ready,i1009e_payload);
assign i1005e_valid=ev[7];assign i1005e_payload=ep[1624+:232];assign er[7]=i1005e_ready;
assign rv[11]=hv;assign hr=rr[11];assign rp[2816+:256]=hp;
assign wv[11]=hwv;assign hwr=wr[11];assign wp[3542+:322]=hwp;assign dr[11]=1;
assign hv=host_upload_select?upv:fhv;assign hp=host_upload_select?upp:fhp;assign hwv=host_upload_select?upwv:fhwv;assign hwp=host_upload_select?upwp:fhwp;
assign upready=hr&&host_upload_select;assign fhready=hr&&!host_upload_select;assign upwready=hwr&&host_upload_select;assign fhwready=hwr&&!host_upload_select;
assign er[11]=host_upload_select?up_event_ready:frame_dma_event_ready;
m10_m07_bridge m07_bridge(.clk(clk),.rst_n(rst_n),.clear(local_clear),
.trigger_valid(bridge_trigger&&i1004e_ready),.trigger_ready(bridge_trigger_ready),.trigger_tag(ep[1392+:96]),
.binding_valid(bridge_binding_valid),.binding_ready(bridge_binding_ready),.binding_tag(bridge_binding_tag),
.binding_result_valid(bridge_binding_result),.binding_result_ready(bridge_binding_result_ready),.binding_status(binding_status),.binding_record(binding_record),
.check_valid(bridge_check_valid),.check_ready(bridge_check_ready),.check_payload(bridge_check_payload),.check_client(bridge_check_client),
.check_result_valid(bridge_check_result_valid),.check_result_ready(bridge_check_result_ready),.check_status(region_status),.check_wait(region_wait),
.request_valid(bridge_request_valid),.request_ready(bridge_request_ready),.request_payload(bridge_request_payload),
.write_valid(bridge_write_valid),.write_ready(bridge_write_ready),.write_payload(bridge_write_payload),
.data_valid(dv[9]),.data_ready(bridge_data_ready),.data_payload(dp[2898+:322]),
.event_valid(ev[9]),.event_ready(bridge_event_ready),.event_payload(ep[2088+:232]),
.m07_cfg_valid(m07_cfg_valid),.m07_cfg_ready(m07_cfg_ready),.m07_cfg_payload(m07_cfg_payload),
.m07_sealed_valid(m07_sealed_valid),.m07_sealed_ready(m07_sealed_ready),.m07_sealed_payload(m07_sealed_payload),
.m08_sort_valid(m08_sort_valid),.m08_sort_ready(m08_sort_ready),.m08_sort_payload(m08_sort_payload),.protocol_errors(bridge_errors));
m10_upload upload(.clk(clk),.rst_n(rst_n),.clear(local_clear),.c_valid(ih10c_valid&&ih10c_ready&&ih10c_payload[39:32]==0),.c_ready(upc_ready),.c_payload(ih10c_payload),
.d_valid(ih10_valid&&host_busy&&host_upload_select&&!stop),.d_ready(upd_ready),.d_payload(ih10_payload),.request_valid(upv),.request_ready(upready),.request_payload(upp),.write_valid(upwv),.write_ready(upwready),.write_payload(upwp),
.event_valid(ev[11]&&host_upload_select),.event_ready(up_event_ready),.event_payload(ep[2552+:232]),.status_valid(up_event_valid),.status_ready(host_front_ready&&host_upload_select),.status_payload(up_event));
m10_frame_ingress host(.model_ready(model_sealed),.expected_model(model_id),.drain_complete(dma_ack),.clk(clk),.rst_n(rst_n),.flush_valid(stop),.flush_epoch(flush_epoch),.flush_ack(host_ack),
.input_slot_valid(input_slot_valid),.input_slot(input_slot),
.ih10c_valid(ih10c_valid&&ih10c_ready&&ih10c_payload[39:32]==1),.ih10c_ready(frame_c_ready),.ih10c_payload(ih10c_payload),.ih10_valid(ih10_valid&&host_busy&&!host_control_select&&!host_upload_select&&!stop),.ih10_ready(frame_d_ready),.ih10_payload(ih10_payload),
.request_valid(fhv),.request_ready(fhready),.request_payload(fhp),.write_valid(fhwv),.write_ready(fhwready),.write_payload(fhwp),
.event_valid(ev[11]&&!host_upload_select),.event_ready(frame_dma_event_ready),.event_payload(ep[2552+:232]),
.descriptor_valid(i1001_valid),.descriptor_ready(i1001_ready),.descriptor_payload(i1001_payload),
.status_valid(frame_event_valid),.status_ready(host_front_ready&&!host_control_select),.status_payload(frame_event));
m10_dma #(.OWNERS(13)) dma(.rejected_write_valid(rejected_write_valid),.rejected_write_owner(rejected_write_owner),.rejected_write_identity(rejected_write_identity),.cancel_valid(task_cancel_valid),.cancel_tag(task_cancel_tag),.cancel_busy(dma_cancel_busy),.clk(clk),.rst_n(rst_n),.flush_valid(stop),.flush_epoch(flush_valid?flush_epoch:new_epoch),.flush_ack(dma_ack),
.image_line_data(image_line),.image_line_keep(image_keep),
.req_valid({image_req_valid,drv}),.req_ready(all_drr),.req_payload({image_req,drp}),.req_nbits({32'd512,dnb}),.wr_valid({1'b0,wv}),.wr_ready(all_wr),.wr_payload({322'b0,wp}),
.rd_valid(all_dv),.rd_ready({1'b1,dr}),.rd_payload(all_dp),.ev_valid(all_dev),.ev_ready({image_response_ready,der}),.ev_payload(all_dep),
.ddr_valid(i10ddr_valid),.ddr_ready(i10ddr_ready),.ddr_payload(i10ddr_payload),.ddrw_valid(i10ddrw_valid),.ddrw_ready(i10ddrw_ready),.ddrw_payload(i10ddrw_payload),
.ddrr_valid(iddr10_valid),.ddrr_ready(iddr10_ready),.ddrr_payload(iddr10_payload),
.bus_read_bytes(bus_read_bytes),.bus_write_bytes(bus_write_bytes),.protocol_errors(dma_errors));
endmodule

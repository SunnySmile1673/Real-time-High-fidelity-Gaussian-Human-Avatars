// Testbench-only passive counters. Verilog-2001; no DUT backpressure changes.
// Timestamps are 1-based rising edges after rst_n. Nonblocking updates make
// them independent of the ordering of the existing DDR/sample monitors.
`ifdef M05_ORIGIN_CACHE_OFF
 defparam dut.u05.ENABLE_TILE_ORIGIN_CACHE=0;
`endif
reg [63:0] perf_cycle=0;
reg [63:0] perf_host_admit=0,perf_m03_admit=0,perf_m06_done=0;
reg [63:0] perf_geometry_done=0,perf_m07_publish=0;
reg [63:0] perf_first_pixel=0,perf_first_sample=0,perf_last_sample=0;
reg [63:0] perf_init_cycles=0,perf_frame_cycles=0;
reg [63:0] perf_m06_state[0:127],perf_m06_busy[0:3];
reg [63:0] perf_m07_state[0:31];
reg [63:0] perf_m07_pipe_wait=0,perf_m07_input_take=0,perf_m07_input_wait=0;
reg [63:0] perf_m05_miss=0,perf_m05_read_wait=0;
reg [63:0] perf_m05_read_cycles=0,perf_m05_div_cycles=0;
reg [63:0] perf_m05_origin_hit=0,perf_m05_origin_miss=0;
reg [63:0] perf_coeff_hit=0,perf_coeff_miss=0;
reg [63:0] perf_m10_query_take=0,perf_m10_query_wait=0;
reg [63:0] perf_m10_complete_take=0,perf_m10_complete_wait=0;
reg [63:0] perf_m10_result_wait=0,perf_m10_visibility_wait=0;
reg [63:0] perf_query_start=0,perf_complete_start=0;
reg [63:0] perf_query_latency=0,perf_complete_latency=0;
reg [63:0] perf_query_max=0,perf_complete_max=0;
reg [63:0] perf_ddr_command_take=0,perf_ddr_command_wait=0;
reg [63:0] perf_ddr_write_take=0,perf_ddr_write_wait=0;
reg [63:0] perf_ddr_return_take=0,perf_ddr_return_wait=0;
reg perf_query_pending=0,perf_complete_pending=0,perf_dumped=0;
integer perf_i,perf_fd,perf_samples=0;
reg [63:0] perf_issued,perf_committed,perf_stall_busy,perf_stall_credit;
initial begin
 for(perf_i=0;perf_i<128;perf_i=perf_i+1)perf_m06_state[perf_i]=0;
 for(perf_i=0;perf_i<4;perf_i=perf_i+1)perf_m06_busy[perf_i]=0;
 for(perf_i=0;perf_i<32;perf_i=perf_i+1)perf_m07_state[perf_i]=0;
end
always @(posedge clk)if(rst_n&&!perf_dumped)begin
 perf_cycle<=perf_cycle+64'd1;
 if(perf_host_admit==0)begin
  if(ih10c_valid&&ih10c_ready&&ih10c_payload[39:32]==8'd1)
   perf_host_admit<=perf_cycle+64'd1;
  else perf_init_cycles<=perf_init_cycles+64'd1;
 end
 if(dut.i0103_valid&&dut.i0103_ready&&perf_m03_admit==0)
  perf_m03_admit<=perf_cycle+64'd1;
 if(perf_host_admit!=0 ||
    (ih10c_valid&&ih10c_ready&&ih10c_payload[39:32]==8'd1))begin
  perf_frame_cycles<=perf_frame_cycles+64'd1;
  if(dut.i0603_valid&&dut.i0603_ready&&dut.i0603_payload[135:128]==0&&
     dut.i0603_payload[127:96]==32'd7&&perf_m06_done==0)
   perf_m06_done<=perf_cycle+64'd1;
  if(dut.i0410e_valid&&dut.i0410e_ready&&dut.i0410e_payload[135:128]==0&&
     dut.i0410e_payload[127:96]==32'd8&&perf_geometry_done==0)
   perf_geometry_done<=perf_cycle+64'd1;
  if(dut.m07_sealed_valid&&dut.m07_sealed_ready&&
     dut.m07_sealed_payload[135:128]==0&&perf_m07_publish==0)
   perf_m07_publish<=perf_cycle+64'd1;
  if(dut.i1009e_valid&&dut.i1009e_ready&&dut.i1009e_payload[135:128]==0&&
     dut.i1009e_payload[127:96]==32'd13&&dut.i1009e_payload[167:136]!=0&&perf_first_pixel==0)
   perf_first_pixel<=perf_cycle+64'd1;
  perf_m06_state[dut.u06.state]<=perf_m06_state[dut.u06.state]+64'd1;
  if(dut.u06.core_busy!=0)for(perf_i=0;perf_i<4;perf_i=perf_i+1)
   if(dut.u06.core_busy[perf_i])perf_m06_busy[perf_i]<=perf_m06_busy[perf_i]+64'd1;
  perf_m07_state[dut.u07.state]<=perf_m07_state[dut.u07.state]+64'd1;
  if(dut.u07.state==5&&!dut.u07.pipe_ce)perf_m07_pipe_wait<=perf_m07_pipe_wait+64'd1;
  if(dut.i0107_valid&&dut.i0107_ready)perf_m07_input_take<=perf_m07_input_take+64'd1;
  if(dut.i0107_valid&&!dut.i0107_ready)perf_m07_input_wait<=perf_m07_input_wait+64'd1;
  if((dut.u05.state==0||dut.u05.state==35)&&dut.u05.rv&&dut.u05.rrdy)perf_m05_miss<=perf_m05_miss+64'd1;
  if((dut.u05.state==0||dut.u05.state==35)&&dut.u05.rv&&!dut.u05.rrdy)perf_m05_read_wait<=perf_m05_read_wait+64'd1;
  if(dut.u05.pre.busy&&!dut.u05.pre.cancel&&dut.u05.pre.state==6)begin
   if(dut.u05.pre.ENABLE_COEFF_CACHE!=0&&dut.u05.pre.coeff_record_valid[dut.u05.pre.coeff_anchor_id])perf_coeff_hit<=perf_coeff_hit+64'd1;
   else perf_coeff_miss<=perf_coeff_miss+64'd1;
  end
  if(dut.u05.state==30)perf_m05_read_cycles<=perf_m05_read_cycles+64'd1;
  if(dut.u05.state==31)perf_m05_div_cycles<=perf_m05_div_cycles+64'd1;
  if(dut.u05.state==33&&!dut.u05.flushing&&!dut.u05.flush_valid&&dut.u05.cache_status==0)begin
   if(dut.u05.tile_origin_hit)perf_m05_origin_hit<=perf_m05_origin_hit+64'd1;
   else perf_m05_origin_miss<=perf_m05_origin_miss+64'd1;
  end
  if(dut.u10.region_query_valid&&dut.u10.region_query_ready)begin
   perf_m10_query_take<=perf_m10_query_take+64'd1;
   perf_query_start<=perf_cycle+64'd1;perf_query_pending<=1;
  end
  if(dut.u10.region_query_valid&&!dut.u10.region_query_ready)perf_m10_query_wait<=perf_m10_query_wait+64'd1;
  if(dut.u10.region_complete_valid&&dut.u10.region_complete_ready)begin
   perf_m10_complete_take<=perf_m10_complete_take+64'd1;
   perf_complete_start<=perf_cycle+64'd1;perf_complete_pending<=1;
  end
  if(dut.u10.region_complete_valid&&!dut.u10.region_complete_ready)perf_m10_complete_wait<=perf_m10_complete_wait+64'd1;
  if(dut.u10.region_result_valid&&!dut.u10.region_result_ready)perf_m10_result_wait<=perf_m10_result_wait+64'd1;
  if(dut.u10.region_result_valid&&dut.u10.region_result_ready)begin
   if(dut.u10.region_wait)perf_m10_visibility_wait<=perf_m10_visibility_wait+64'd1;
   if(perf_query_pending)begin
    perf_query_latency<=perf_query_latency+perf_cycle+64'd1-perf_query_start;
    if(perf_cycle+64'd1-perf_query_start>perf_query_max)perf_query_max<=perf_cycle+64'd1-perf_query_start;
    perf_query_pending<=0;
   end
  end
  if(dut.u10.region_done&&dut.u10.region_done_ready&&perf_complete_pending)begin
   perf_complete_latency<=perf_complete_latency+perf_cycle+64'd1-perf_complete_start;
   if(perf_cycle+64'd1-perf_complete_start>perf_complete_max)perf_complete_max<=perf_cycle+64'd1-perf_complete_start;
   perf_complete_pending<=0;
  end
  if(i10ddr_valid&&i10ddr_ready)perf_ddr_command_take<=perf_ddr_command_take+64'd1;
  if(i10ddr_valid&&!i10ddr_ready)perf_ddr_command_wait<=perf_ddr_command_wait+64'd1;
  if(i10ddrw_valid&&i10ddrw_ready)perf_ddr_write_take<=perf_ddr_write_take+64'd1;
  if(i10ddrw_valid&&!i10ddrw_ready)perf_ddr_write_wait<=perf_ddr_write_wait+64'd1;
  if(iddr10_valid&&iddr10_ready)perf_ddr_return_take<=perf_ddr_return_take+64'd1;
  if(iddr10_valid&&!iddr10_ready)perf_ddr_return_wait<=perf_ddr_return_wait+64'd1;
 end
end
// Called only by the real M10-confirmed sample collector, once per sample.
task perf_note_sample;
 begin
  if(perf_samples==0)perf_first_sample=perf_cycle+64'd1;
  perf_samples=perf_samples+1;perf_last_sample=perf_cycle+64'd1;
 end
endtask
task perf_dump;
 begin
  if(!perf_dumped)begin
   perf_dumped=1;perf_issued=0;perf_committed=0;perf_stall_busy=0;perf_stall_credit=0;
   for(perf_i=0;perf_i<48;perf_i=perf_i+1)begin
    perf_issued=perf_issued+{32'b0,dut.u09.unused_issued[perf_i*32+:32]};
    perf_committed=perf_committed+{32'b0,dut.u09.unused_committed[perf_i*32+:32]};
    perf_stall_busy=perf_stall_busy+{32'b0,dut.u09.unused_busy[perf_i*32+:32]};
    perf_stall_credit=perf_stall_credit+{32'b0,dut.u09.unused_credit[perf_i*32+:32]};
   end
   perf_fd=$fopen("performance.txt","w");
   if(perf_fd==0)begin $display("FAIL performance output file");$finish;end
   $fdisplay(perf_fd,"PERF origin_cache_enabled=%0d",dut.u05.ENABLE_TILE_ORIGIN_CACHE);
   $fdisplay(perf_fd,"PERF captured_samples=%0d",perf_samples);
   $fdisplay(perf_fd,"PERF total_cycles=%0d",perf_cycle);
   $fdisplay(perf_fd,"PERF init_cycles=%0d",perf_init_cycles);
   $fdisplay(perf_fd,"PERF frame_cycles=%0d",perf_frame_cycles);
   $fdisplay(perf_fd,"PERF host_frame_admit=%0d",perf_host_admit);
   $fdisplay(perf_fd,"PERF m03_frame_admit=%0d",perf_m03_admit);
   $fdisplay(perf_fd,"PERF m06_done=%0d",perf_m06_done);
   $fdisplay(perf_fd,"PERF geometry_done=%0d",perf_geometry_done);
   $fdisplay(perf_fd,"PERF m07_publish=%0d",perf_m07_publish);
   $fdisplay(perf_fd,"PERF first_pixel_confirm=%0d",perf_first_pixel);
   $fdisplay(perf_fd,"PERF first_sample_confirm=%0d",perf_first_sample);
   $fdisplay(perf_fd,"PERF last_sample_confirm=%0d",perf_last_sample);
   for(perf_i=0;perf_i<128;perf_i=perf_i+1)$fdisplay(perf_fd,"PERF m06_state_%0d=%0d",perf_i,perf_m06_state[perf_i]);
   for(perf_i=0;perf_i<4;perf_i=perf_i+1)$fdisplay(perf_fd,"PERF m06_cluster_busy_%0d=%0d",perf_i,perf_m06_busy[perf_i]);
   for(perf_i=0;perf_i<32;perf_i=perf_i+1)$fdisplay(perf_fd,"PERF m07_state_%0d=%0d",perf_i,perf_m07_state[perf_i]);
   $fdisplay(perf_fd,"PERF m07_enum_pipe_wait=%0d",perf_m07_pipe_wait);
   $fdisplay(perf_fd,"PERF m07_input_take=%0d",perf_m07_input_take);
   $fdisplay(perf_fd,"PERF m07_input_wait=%0d",perf_m07_input_wait);
   $fdisplay(perf_fd,"PERF m05_parameter_misses=%0d",perf_m05_miss);
   $fdisplay(perf_fd,"PERF m05_read_request_wait=%0d",perf_m05_read_wait);
   $fdisplay(perf_fd,"PERF m05_state30_cycles=%0d",perf_m05_read_cycles);
   $fdisplay(perf_fd,"PERF m05_state31_cycles=%0d",perf_m05_div_cycles);
   $fdisplay(perf_fd,"PERF m05_origin_hits=%0d",perf_m05_origin_hit);
   $fdisplay(perf_fd,"PERF m05_origin_misses=%0d",perf_m05_origin_miss);
   $fdisplay(perf_fd,"PERF m05_coeff_hits=%0d",perf_coeff_hit);
   $fdisplay(perf_fd,"PERF m05_coeff_misses=%0d",perf_coeff_miss);
   $fdisplay(perf_fd,"PERF m10_query_take=%0d",perf_m10_query_take);
   $fdisplay(perf_fd,"PERF m10_query_wait=%0d",perf_m10_query_wait);
   $fdisplay(perf_fd,"PERF m10_complete_take=%0d",perf_m10_complete_take);
   $fdisplay(perf_fd,"PERF m10_complete_wait=%0d",perf_m10_complete_wait);
   $fdisplay(perf_fd,"PERF m10_result_wait=%0d",perf_m10_result_wait);
   $fdisplay(perf_fd,"PERF m10_visibility_wait_results=%0d",perf_m10_visibility_wait);
   $fdisplay(perf_fd,"PERF m10_query_latency_sum=%0d",perf_query_latency);
   $fdisplay(perf_fd,"PERF m10_query_latency_max=%0d",perf_query_max);
   $fdisplay(perf_fd,"PERF m10_complete_latency_sum=%0d",perf_complete_latency);
   $fdisplay(perf_fd,"PERF m10_complete_latency_max=%0d",perf_complete_max);
   $fdisplay(perf_fd,"PERF m09_issued=%0d",perf_issued);
   $fdisplay(perf_fd,"PERF m09_committed=%0d",perf_committed);
   $fdisplay(perf_fd,"PERF m09_stall_busy=%0d",perf_stall_busy);
   $fdisplay(perf_fd,"PERF m09_stall_credit=%0d",perf_stall_credit);
   $fdisplay(perf_fd,"PERF ddr_command_take=%0d",perf_ddr_command_take);
   $fdisplay(perf_fd,"PERF ddr_command_wait=%0d",perf_ddr_command_wait);
   $fdisplay(perf_fd,"PERF ddr_write_take=%0d",perf_ddr_write_take);
   $fdisplay(perf_fd,"PERF ddr_write_wait=%0d",perf_ddr_write_wait);
   $fdisplay(perf_fd,"PERF ddr_return_take=%0d",perf_ddr_return_take);
   $fdisplay(perf_fd,"PERF ddr_return_wait=%0d",perf_ddr_return_wait);
   $fclose(perf_fd);
   $display("PERF_SNAPSHOT samples=%0d cycles=%0d origin_hits=%0d div_cycles=%0d",perf_samples,perf_cycle,perf_m05_origin_hit,perf_m05_div_cycles);
  end
 end
endtask
// All rising-edge monitor updates have retired before the snapshot is taken.
`ifdef V2_SAMPLE_COUNT
always @(negedge clk)if(rst_n&&perf_samples==`V2_SAMPLE_COUNT&&!perf_dumped)perf_dump;
`else
always @(negedge clk)if(rst_n&&perf_samples==3&&!perf_dumped)perf_dump;
`endif

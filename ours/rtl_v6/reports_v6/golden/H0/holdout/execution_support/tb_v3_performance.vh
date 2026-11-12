// Passive architecture counters. Never drive ready, request or DUT state.
integer a_i,a_issue,a_return,a_blend,a_credits,a_blend_credits,a_fd;
integer a_issue_peak=0,a_blend_peak=0,a_credit_peak=0,a_blend_credit_peak=0;
integer a_lane_credit_peak=0,a_blend_lane_credit_peak=0;
reg [63:0] a_kernel_issues=0,a_kernel_returns=0,a_blend_issues=0;
reg [63:0] a_key_requests=0,a_key_bytes=0,a_color_requests=0,a_color_bytes=0;
reg [63:0] a_scatter_requests=0,a_scatter_bytes=0,a_scatter_64=0,a_write_beats=0;
reg [63:0] a_mapping_hits=0,a_mapping_misses=0;
reg [63:0] a_bitmap_clear=0,a_bitmap_query=0,a_bitmap_update=0;
reg [63:0] a_issue_window=0,a_blend_window=0,a_issue_window_peak=0,a_blend_window_peak=0;
integer a_window_age=0;reg a_dumped=0;
wire [3:0] a_credit[0:47],a_blend_credit[0:47];
`ifdef V3_POOL_ENABLED
genvar a_g;
`ifdef V4_POOL_TRIPLES
localparam A_PHYSICAL=16,A_SHARERS=3;
`else
localparam A_PHYSICAL=24,A_SHARERS=2;
`endif
generate for(a_g=0;a_g<A_PHYSICAL;a_g=a_g+1)begin:arch_counters
 assign a_credit[a_g*A_SHARERS]=dut.u05.pool.physical[a_g].credit0;
 assign a_credit[a_g*A_SHARERS+1]=dut.u05.pool.physical[a_g].credit1;
 assign a_blend_credit[a_g*A_SHARERS]=dut.u09.pool.physical[a_g].credit0;
 assign a_blend_credit[a_g*A_SHARERS+1]=dut.u09.pool.physical[a_g].credit1;
 if(A_SHARERS==3)begin:third
  assign a_credit[a_g*A_SHARERS+2]=dut.u05.pool.physical[a_g].credit2;
  assign a_blend_credit[a_g*A_SHARERS+2]=dut.u09.pool.physical[a_g].credit2;
 end
end endgenerate
`endif
always @(posedge clk)if(rst_n&&!a_dumped)begin
 a_issue=0;a_return=0;a_blend=0;a_credits=0;a_blend_credits=0;
 if((|(dut.u05.qvalid&dut.u05.qready))||(|(dut.i0509_valid&dut.i0509_ready))
`ifdef V3_POOL_ENABLED
  ||(|(dut.u09.blend_valid&dut.u09.blend_ready))||(|dut.u09.blend_result_valid)
`endif
 )begin
 for(a_i=0;a_i<48;a_i=a_i+1)begin
  if(dut.u05.qvalid[a_i]&&dut.u05.qready[a_i])a_issue=a_issue+1;
  if(dut.i0509_valid[a_i]&&dut.i0509_ready[a_i])a_return=a_return+1;
`ifdef V3_POOL_ENABLED
  if(dut.u09.blend_valid[a_i]&&dut.u09.blend_ready[a_i])a_blend=a_blend+1;
  a_credits=a_credits+a_credit[a_i];a_blend_credits=a_blend_credits+a_blend_credit[a_i];
  if(a_credit[a_i]>a_lane_credit_peak)a_lane_credit_peak=a_credit[a_i];
  if(a_blend_credit[a_i]>a_blend_lane_credit_peak)a_blend_lane_credit_peak=a_blend_credit[a_i];
`endif
 end
 end
 a_kernel_issues=a_kernel_issues+a_issue;a_kernel_returns=a_kernel_returns+a_return;a_blend_issues=a_blend_issues+a_blend;
 if(a_issue>a_issue_peak)a_issue_peak=a_issue;if(a_blend>a_blend_peak)a_blend_peak=a_blend;
 if(a_credits>a_credit_peak)a_credit_peak=a_credits;if(a_blend_credits>a_blend_credit_peak)a_blend_credit_peak=a_blend_credits;
 a_issue_window=a_issue_window+a_issue;a_blend_window=a_blend_window+a_blend;a_window_age=a_window_age+1;
 if(a_window_age==128)begin
  if(a_issue_window>a_issue_window_peak)a_issue_window_peak=a_issue_window;
  if(a_blend_window>a_blend_window_peak)a_blend_window_peak=a_blend_window;
  a_window_age=0;a_issue_window=0;a_blend_window=0;
 end
 if(dut.i0910r_valid&&dut.i0910r_ready&&dut.i0910r_payload[135:128]==0)begin
  if(dut.i0910r_payload[151:136]==9)begin a_key_requests=a_key_requests+1;a_key_bytes=a_key_bytes+dut.i0910r_payload[247:216];end
  if(dut.i0910r_payload[151:136]==8)begin a_color_requests=a_color_requests+1;a_color_bytes=a_color_bytes+dut.i0910r_payload[247:216];end
 end
 if(dut.i0710a_valid&&dut.i0710a_ready&&dut.i0710a_payload[151:136]==9)begin
  a_scatter_requests=a_scatter_requests+1;a_scatter_bytes=a_scatter_bytes+dut.i0710a_payload[247:216];
  if(dut.i0710a_payload[247:216]==64)a_scatter_64=a_scatter_64+1;
 end
 if(dut.i0710w_valid&&dut.i0710w_ready)a_write_beats=a_write_beats+1;
`ifdef V3_POOL_ENABLED
 if(dut.u10.regions.query_valid&&dut.u10.regions.query_ready)begin
  if(dut.u10.regions.mapping_hit)a_mapping_hits=a_mapping_hits+1;else a_mapping_misses=a_mapping_misses+1;
 end
`endif
 if(dut.u10.regions.state==18)a_bitmap_clear=a_bitmap_clear+1;
 if(dut.u10.regions.state==16)a_bitmap_query=a_bitmap_query+1;
 if(dut.u10.regions.state==17)a_bitmap_update=a_bitmap_update+1;
end
always @(negedge clk)if(perf_dumped&&!a_dumped)begin
 a_dumped=1;a_fd=$fopen("architecture_counters.txt","w");
 $fdisplay(a_fd,"kernel_issues=%0d\nkernel_returns=%0d\nblend_issues=%0d",a_kernel_issues,a_kernel_returns,a_blend_issues);
 $fdisplay(a_fd,"kernel_issue_peak=%0d\nblend_issue_peak=%0d",a_issue_peak,a_blend_peak);
 $fdisplay(a_fd,"kernel_credit_peak=%0d\nblend_credit_peak=%0d\nkernel_lane_credit_peak=%0d\nblend_lane_credit_peak=%0d",a_credit_peak,a_blend_credit_peak,a_lane_credit_peak,a_blend_lane_credit_peak);
 $fdisplay(a_fd,"kernel_issue_128_window_peak=%0d\nblend_issue_128_window_peak=%0d",a_issue_window_peak,a_blend_window_peak);
 $fdisplay(a_fd,"key_requests=%0d\nkey_bytes=%0d\ncolor_requests=%0d\ncolor_bytes=%0d",a_key_requests,a_key_bytes,a_color_requests,a_color_bytes);
 $fdisplay(a_fd,"scatter_requests=%0d\nscatter_bytes=%0d\nscatter_64B_requests=%0d\nM07_write_beats=%0d",a_scatter_requests,a_scatter_bytes,a_scatter_64,a_write_beats);
 $fdisplay(a_fd,"visibility_clear_cycles=%0d\nvisibility_query_words=%0d\nvisibility_commit_words=%0d",a_bitmap_clear,a_bitmap_query,a_bitmap_update);
 $fdisplay(a_fd,"region_mapping_hits=%0d\nregion_mapping_misses=%0d",a_mapping_hits,a_mapping_misses);
 $fclose(a_fd);
end

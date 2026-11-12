// Passive observations only. Captured intermediates are diagnostics, never
// initialized into the end-to-end DUT as answers or substituted for output.
integer diag_operands,diag_qfile,diag_sortfile,diag_fd;
integer diag_operand_count=0,diag_returns=0,diag_negative=0,diag_cut=0;
integer diag_alpha_zero=0,diag_alpha_cap=0,diag_low=0,diag_stop_count=0;
integer diag_i,diag_j,diag_pixel,diag_tile,diag_offset,diag_pos;
reg diag_selected;
wire[47:0]diag_commits,diag_stops;
genvar diag_g;
generate for(diag_g=0;diag_g<48;diag_g=diag_g+1)begin:diagnostic_lanes
 assign diag_commits[diag_g]=dut.u09.lanes[diag_g].lane.commit;
 assign diag_stops[diag_g]=dut.u09.lanes[diag_g].lane.bs;
end endgenerate
initial begin
 diag_operands=$fopen("actual_kernel_operands.txt","w");
 diag_qfile=$fopen("actual_sample_contributions.txt","w");
 diag_sortfile=$fopen("actual_selected_sorted_keys.txt","w");
 if(!diag_operands||!diag_qfile||!diag_sortfile)begin $display("FAIL diagnostic files");$finish;end
end
always @(posedge clk)if(rst_n)begin
 if(dut.u10.fault_valid&&dut.u10.fault_ready)$display("FAULT_SOURCE lifecycle=%h mode=%b/%h image=%b/%h m04=%b/%h",dut.u10.fault_payload,dut.u10.mode_fault_valid,dut.u10.mode_fault,dut.u10.image_fault_valid,dut.u10.image_fault,dut.i0410e_valid,dut.i0410e_payload);
 if(dut.i0610r_valid&&dut.i0610r_ready&&dut.i0610r_payload[63:32]==2)$display("PRED_READ addr=%h len=%d amask=%b",dut.i0610r_payload[215:152],dut.i0610r_payload[247:216],dut.u10.anchor_mask);

`ifdef V3_POOL_ENABLED
 if(dut.u05.kernel_active&&!dut.u05.pre_active&&dut.u05.pool.physical[0].mults[0].ce&&diag_operand_count<2048&&
    (^dut.u05.pool.physical[0].mults[0].a)!==1'bx&&(^dut.u05.pool.physical[0].mults[0].b)!==1'bx)begin
  $fdisplay(diag_operands,"%08h %08h",dut.u05.pool.physical[0].mults[0].a,dut.u05.pool.physical[0].mults[0].b);diag_operand_count=diag_operand_count+1;
 end
`else
 if(dut.u05.kernel_active&&!dut.u05.pre_active&&dut.u05.lanes[0].mults[0].ce&&diag_operand_count<2048&&
    (^dut.u05.lanes[0].mults[0].a)!==1'bx&&(^dut.u05.lanes[0].mults[0].b)!==1'bx)begin
  $fdisplay(diag_operands,"%08h %08h",dut.u05.lanes[0].mults[0].a,dut.u05.lanes[0].mults[0].b);diag_operand_count=diag_operand_count+1;
 end
`endif
 if(|(dut.u05.lvalid&dut.u05.lready))for(diag_i=0;diag_i<48;diag_i=diag_i+1)begin
  if(dut.u05.lvalid[diag_i]&&dut.u05.lready[diag_i]&&dut.u05.lp[diag_i][217:210]==0)begin
   diag_returns=diag_returns+1;
   if(dut.u05.lp[diag_i][208])diag_negative=diag_negative+1;
   if(!dut.u05.debug_q[diag_i][31]&&dut.u05.debug_q[diag_i]>=32'h45000000)diag_cut=diag_cut+1;
   if(dut.u05.lp[diag_i][207:192]==0)diag_alpha_zero=diag_alpha_zero+1;
   if(dut.u05.lp[diag_i][207:192]==16'hffdf)diag_alpha_cap=diag_alpha_cap+1;
   if(dut.u05.lp[diag_i][209])diag_low=diag_low+1;
   diag_tile=dut.u05.lp[diag_i][111:96];diag_offset=dut.u05.lp[diag_i][119:112];
   diag_pixel=((diag_tile/94)*16+diag_offset/16)*1500+(diag_tile%94)*16+diag_offset%16;
   diag_selected=0;for(diag_j=0;diag_j<SAMPLE_COUNT;diag_j=diag_j+1)if(sample_ids[diag_j]==diag_pixel)diag_selected=1;
   if(diag_selected)$fdisplay(diag_qfile,"%0d %0d %0d %08h %04h %b %b",diag_pixel,dut.u05.lp[diag_i][175:160],dut.u05.lp[diag_i][159:128],dut.u05.debug_q[diag_i],dut.u05.lp[diag_i][207:192],dut.u05.lp[diag_i][208],dut.u05.lp[diag_i][209]);
  end
 end
 if(|diag_commits)for(diag_i=0;diag_i<48;diag_i=diag_i+1)if(diag_commits[diag_i]&&diag_stops[diag_i])diag_stop_count=diag_stop_count+1;
end
task diag_capture_tile;
 input integer tile_id,length;input[63:0]keys_base;integer i,j;reg selected;
 begin
  selected=0;for(j=0;j<`V2_TILE_COUNT;j=j+1)if(tile_id==(`V2_TILE_IDS>>(16*j)&16'hffff))selected=1;
  if(selected)for(i=0;i<length;i=i+1)$fdisplay(diag_sortfile,"%0d %016h",tile_id,observed64(keys_base+8*i));
 end
endtask
task diag_finish;
 integer start,endpos;
 begin
  start=physical(`V2_SCREEN_BASE);endpos=start+20000*48-1;
  $writememh("actual_screen.hex",memory,start/64,endpos/64);
  start=physical(`V2_SCREEN_BASE+64'h100000);endpos=start+20000*16-1;
  $writememh("actual_kernel.hex",memory,start/64,endpos/64);
  start=physical(`V2_SCREEN_BASE-64'h1000000);endpos=start+20000*26-1;
  $writememh("actual_world.hex",memory,start/64,endpos/64);
  diag_fd=$fopen("precision_counters.txt","w");
  $fdisplay(diag_fd,"kernel_returns=%0d",diag_returns);$fdisplay(diag_fd,"negative_q=%0d",diag_negative);
  $fdisplay(diag_fd,"cutoff_q=%0d",diag_cut);$fdisplay(diag_fd,"alpha_zero=%0d",diag_alpha_zero);
  $fdisplay(diag_fd,"alpha_cap=%0d",diag_alpha_cap);$fdisplay(diag_fd,"low_alpha=%0d",diag_low);
  $fdisplay(diag_fd,"T_early_stop=%0d",diag_stop_count);$fdisplay(diag_fd,"operand_samples_lane0=%0d",diag_operand_count);
  $fclose(diag_fd);$fclose(diag_operands);$fclose(diag_qfile);$fclose(diag_sortfile);
 end
endtask

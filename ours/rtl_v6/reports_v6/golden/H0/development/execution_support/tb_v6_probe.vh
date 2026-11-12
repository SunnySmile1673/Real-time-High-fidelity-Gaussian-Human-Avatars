reg[95:0]v7_gate_params;reg[15:0]v7_gate_ox,v7_gate_oy;
// Passive verification only. Never drives ready, valid, parameters or DUT state.
integer v6_trace_fd,v6_counts_fd,v6_i,v6_new_requests;
reg[63:0]v6_requests=0,v6_jobs=0,v6_wait=0,v6_blocks=0,v6_rejected=0;
reg[63:0]v6_kernel_address;reg[127:0]v6_kernel_record;
wire[3071:0]v6_candidate_flat,v6_skipped_flat;
function integer v6_popcount;
 input[255:0]m;integer j;begin v6_popcount=0;for(j=0;j<256;j=j+1)if(m[j])v6_popcount=v6_popcount+1;end
endfunction
function[255:0]v6_expand;
 input[3:0]m;integer j;begin for(j=0;j<256;j=j+1)v6_expand[j]=m[{j[7],j[3]}];end
endfunction
initial begin v6_trace_fd=$fopen("v6_gate_trace.txt","w");end
genvar v6_g;
generate for(v6_g=0;v6_g<48;v6_g=v6_g+1)begin:v6_lanes
 reg[63:0]candidates=0,skipped=0;
 assign v6_candidate_flat[v6_g*64+:64]=candidates;
 assign v6_skipped_flat[v6_g*64+:64]=skipped;
 `ifdef V6_GATE_ON
 wire direct=dut.u09.lanes[v6_g].lane.gid_valid&&dut.u09.lanes[v6_g].lane.gid_ready&&
  !dut.u09.lanes[v6_g].lane.have_gid&&!dut.u09.lanes[v6_g].lane.pause&&dut.u09.lanes[v6_g].lane.state!=5;
 wire promote=dut.u09.lanes[v6_g].lane.state==2&&!dut.u09.lanes[v6_g].lane.have_gid&&dut.u09.lanes[v6_g].lane.next_valid&&!dut.u09.lanes[v6_g].lane.pause;
 wire[3:0]m=promote?dut.u09.lanes[v6_g].lane.next_keep:dut.u09.lanes[v6_g].lane.keep_mask;
 always @(posedge clk)if(rst_n&&!(&sample_seen)&&(direct||promote))begin
  candidates<=candidates+v6_popcount(dut.u09.lanes[v6_g].lane.active);
  skipped<=skipped+v6_popcount(dut.u09.lanes[v6_g].lane.active&~v6_expand(m));
 end
 `endif
end endgenerate
always @(posedge clk)if(rst_n&&!(&sample_seen))begin
 v6_new_requests=0;
 for(v6_i=0;v6_i<48;v6_i=v6_i+1)if(dut.i0905_valid[v6_i]&&dut.i0905_ready[v6_i])v6_new_requests=v6_new_requests+1;
 v6_requests<=v6_requests+v6_new_requests;
 `ifdef V6_GATE_ON
 if(dut.u09.gate_start&&dut.u09.gate_input_ready)begin v6_jobs<=v6_jobs+1;v7_gate_params<=dut.u09.gate_params;v7_gate_ox<=dut.u09.lane_origin_x[dut.u09.job_lane];v7_gate_oy<=dut.u09.lane_origin_y[dut.u09.job_lane];end
 if((dut.u09.state==5&&dut.u09.color_cache_hit&&dut.u09.gate_owner_valid)||(dut.u09.state==2&&dut.u09.after_read==6&&dut.u09.expected_offset==0&&!dut.u09.i1009d_ready))v6_wait<=v6_wait+1;
 if(dut.u09.gate_take)begin
  v6_blocks<=v6_blocks+4;
  v6_rejected<=v6_rejected+4-v6_popcount({252'b0,dut.u09.gate_keep});
  v6_kernel_address=dut.u09.fs[dut.u09.gate_frame]+64'h100000+64'd16*{48'b0,dut.u09.gate_output_tag[47:32]};
  v6_kernel_record={observed64(v6_kernel_address+8),observed64(v6_kernel_address)};
  if((^v6_kernel_record)===1'bx||v6_kernel_record[125:110]!=dut.u09.gate_output_tag[47:32]||!v6_kernel_record[126]||v6_kernel_record[127])begin $display("FAIL gate shadow parameter ABI");$finish;end
  $fdisplay(v6_trace_fd,"%042h %024h %04h %04h %01h %032h",dut.u09.gate_output_tag,
   v7_gate_params,v7_gate_ox,
   v7_gate_oy,dut.u09.gate_keep,v6_kernel_record);
  if(dut.u09.gate_output_tag!==dut.u09.gate_expected)begin $display("FAIL gate tag association");$finish;end
 end
 `endif
end
task v6_dump;
reg[63:0]c,s;integer j;
begin
 c=0;s=0;for(j=0;j<48;j=j+1)begin c=c+v6_candidate_flat[j*64+:64];s=s+v6_skipped_flat[j*64+:64];end
 v6_counts_fd=$fopen("v6_gate_counts.txt","w");
 $fdisplay(v6_counts_fd,"requests=%0d jobs=%0d candidate_blocks=%0d rejected_blocks=%0d active_candidates=%0d active_skipped=%0d net_gate_wait=%0d",v6_requests,v6_jobs,v6_blocks,v6_rejected,c,s,v6_wait);
 $fclose(v6_counts_fd);$fclose(v6_trace_fd);
end endtask

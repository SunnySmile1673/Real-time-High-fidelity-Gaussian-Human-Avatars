// Global cancel is requested at the actual critical compute edge. M05 stays
// alive until M09 retires its returns, and only then receives local clear.
// Require both the critical request coverage and the downstream-before-kernel order.
integer origin_cancel_cycle=0,origin_stale_wait;
reg origin_cancel_armed=0,origin_cancel_edge_seen=0;
`ifdef M05_CANCEL_CT_WRITE
wire[47:0]v2_ct_commits,v2_ct_suppressed;
`endif
initial begin
 wait(rst_n);
`ifdef M05_CANCEL_DIV_LAST
 begin:wait_div_last
  while(!origin_cancel_armed)begin
   @(negedge clk);
   if(dut.u05.state==31&&dut.u05.div_step==14&&dut.flush_state==0)
    origin_cancel_armed=1;
  end
 end
`elsif M05_CANCEL_CT_WRITE
 begin:wait_ct_write
  while(!origin_cancel_armed)begin
   @(negedge clk);
   if((|v2_ct_commits)&&dut.flush_state==0)origin_cancel_armed=1;
  end
 end
`else
 begin:wait_cache_publish
  while(!origin_cancel_armed)begin
   @(negedge clk);
   if(dut.u05.state==30&&dut.u05.rdone&&dut.u05.cache_status==0&&
      dut.u05.tile_origin_hit&&dut.flush_state==0)origin_cancel_armed=1;
  end
 end
`endif
 origin_cancel_cycle=cyc;flush_epoch=1;flush_valid=1;
 wait(flush_ack);@(negedge clk);flush_valid=0;
 repeat(16)@(posedge clk);@(negedge clk);
 origin_stale_wait=0;
 while((dut.u08.event_used!=0||dut.u08.event_push||dut.u08.state!=0||dut.u09.ev)&&origin_stale_wait<512)begin
  @(negedge clk);origin_stale_wait=origin_stale_wait+1;
 end
 if(dut.u08.event_used!=0||dut.u08.event_push||dut.u08.state!=0||dut.u09.ev||dut.u08.killed_epoch>=dut.u03.epoch)begin
  $display("FAIL old Tile notification or epoch watermark blocks recovery");$finish;
 end
 if(!origin_cancel_edge_seen||dut.u03.epoch!=1||dut.u05.tile_origin_valid!==48'b0||dut.u05.param_valid!==96'b0)begin
  $display("FAIL event cancel coverage/epoch/cache drain");$finish;
 end
`ifdef M05_CANCEL_CT_WRITE
 if(!( |v2_ct_suppressed))begin $display("FAIL canceled CT-write suppression not covered");$finish;end
`endif
 perf_dump;
 $display("PASS M05_EVENT_CANCEL covered critical request and ordered drain");$finish;
end
always @(posedge clk)if(rst_n&&dut.flush_scheduler&&!origin_cancel_edge_seen)begin
`ifdef M05_CANCEL_DIV_LAST
 if(dut.u05.state!=31||dut.u05.div_step!=15)begin
  $display("FAIL event cancel missed critical global-cancel last divide edge");$finish;
 end
`elsif M05_CANCEL_CT_WRITE
 if(!( |v2_ct_commits))begin $display("FAIL cancel missed CT commit request edge");$finish;end
`else
 if(dut.u05.state!=33||dut.u05.cache_status!=0||!dut.u05.tile_origin_hit)begin
  $display("FAIL event cancel missed critical global-cancel hit publication edge");$finish;
 end
`endif
 origin_cancel_edge_seen=1;
end
always @(negedge clk)if(rst_n&&origin_cancel_armed&&cyc>origin_cancel_cycle+200000)begin
 $display("CANCEL_DIAG top=%d seen=%b acks=%b m09_idle=%h m09_drained=%h",dut.flush_state,dut.flush_seen,dut.flush_acks,dut.u09.lane_idle,dut.u09.lane_drained);
 $display("CANCEL_DIAG lane0 state=%d outstanding=%d holding=%b fetching=%b m05=%d flushing=%b",dut.u09.lanes[0].lane.state,dut.u09.lanes[0].lane.outstanding,dut.u09.lanes[0].lane.holding,dut.u09.lanes[0].lane.fetching,dut.u05.state,dut.u05.flushing);
 $display("CANCEL_DIAG m07=%d pending=%b quiet=%b m08=%d memidle=%b",dut.u07.state,dut.u07.read_pending,dut.u07.quiet_writes,dut.u08.state,dut.u08.mem_idle);
 $display("FAIL event cancel drain timeout");$finish;
end

always @(posedge clk)if(rst_n&&dut.u05.flush_valid&&!dut.u05.flushing)begin
 if(!(dut.flush_seen[8]||dut.ack9))begin $display("FAIL M05 cleared before M09 drain");$finish;end
end

`ifdef M05_CANCEL_CT_WRITE
genvar v2_cg;
generate for(v2_cg=0;v2_cg<48;v2_cg=v2_cg+1)begin:ct_cancel_checks
 reg seen=0;reg[105+`V2_T_M-1:0]held_ct;reg[7:0]held_pixel;
 assign v2_ct_commits[v2_cg]=dut.u09.lanes[v2_cg].lane.commit;
 assign v2_ct_suppressed[v2_cg]=seen;
 always @(posedge clk)if(rst_n&&dut.u09.cancel_lane[v2_cg]&&dut.u09.lanes[v2_cg].lane.commit)begin
  held_pixel=dut.u09.lanes[v2_cg].lane.bt;held_ct=dut.u09.lanes[v2_cg].lane.ct[held_pixel];
  #0.1;
  if(dut.u09.lanes[v2_cg].lane.ct[held_pixel]!==held_ct)begin $display("FAIL canceled CT committed lane=%d",v2_cg);$finish;end
  seen=1;
 end
end endgenerate
`endif

// Passive integration checks, not a substitute for original Golden comparison.
reg origin_check_publish=0,origin_check_invalidate=0;
integer origin_check_slot,origin_check_lane,origin_check_cols;
reg [127:0] origin_check_param;
reg [191:0] origin_check_tag;
reg [15:0] origin_check_x,origin_check_y;
reg origin_check_replace;
reg [47:0] origin_check_stalled=0;
reg [10463:0] origin_check_response;
integer origin_check_i;
always @(posedge clk)begin
 origin_check_publish=0;origin_check_invalidate=0;
 if(rst_n)begin
  if(origin_check_stalled!=0)for(origin_check_i=0;origin_check_i<48;origin_check_i=origin_check_i+1)begin
   if(origin_check_stalled[origin_check_i]&&!flush_valid&&!dut.u05.flushing)
    if(!dut.i0509_valid[origin_check_i]||
       dut.i0509_payload[origin_check_i*218+:218]!==origin_check_response[origin_check_i*218+:218])begin
     $display("FAIL M05 response changed under backpressure lane=%0d",origin_check_i);$finish;
    end
  end
  origin_check_stalled=dut.i0509_valid&~dut.i0509_ready;
  origin_check_response=dut.i0509_payload;
  if(dut.u05.flush_valid)origin_check_invalidate=1;
  if(!dut.u05.flushing&&!dut.u05.flush_valid)begin
   if((dut.u05.state==32)||
      (dut.u05.state==33&&dut.u05.cache_status==0&&dut.u05.tile_origin_hit))begin
    origin_check_lane=dut.u05.loading_lane;
    origin_check_slot=origin_check_lane*2+dut.u05.loading_slot;
    origin_check_param=dut.u05.loading_param;origin_check_tag=dut.u05.loading_request[191:0];
    origin_check_replace=!dut.u05.loading_slot;
    origin_check_cols=({16'b0,dut.u05.ctx_width[dut.u05.loading_ctx]}+32'd15)>>4;
    if(origin_check_cols==0)begin $display("FAIL M05 origin published with zero width");$finish;end
    // Division/modulo are only in this observer, never on the RTL hit path.
    origin_check_x=(dut.u05.loading_request[111:96]%origin_check_cols)*16;
    origin_check_y=(dut.u05.loading_request[111:96]/origin_check_cols)*16;
    origin_check_publish=1;
   end
   if(dut.u05.state==33&&dut.u05.cache_status!=0)origin_check_invalidate=1;
   if(dut.u05.gcv&&dut.u05.gcr&&dut.u05.gcp[7:0]==13&&dut.u05.gcp[15:8]==1&&
      dut.u05.gcp[409:378]==32'h4d350301&&dut.u05.gcp[175:144]>=dut.u05.epoch_floor&&
      (dut.u05.gcp[345:282]!=0||dut.u05.gcp[377:346]!=0)&&dut.u05.context_space)
    origin_check_invalidate=1;
  end
 end else origin_check_stalled=0;
end
always @(negedge clk)if(rst_n)begin
 if(origin_check_publish)begin
  if(dut.u05.param_valid[origin_check_slot]!==1'b1||
     `ifdef V2_PROFILE_ENABLED
     dut.u05.params[origin_check_slot]!==dut.u05.m05_param_pack(origin_check_param)||
`else
     dut.u05.params[origin_check_slot]!==origin_check_param||
`endif
     `ifdef SKEGS_V5_COMPACT_PARAM_TAG
     dut.u05.param_tag[origin_check_slot]!=={origin_check_tag[191:160],origin_check_tag[111:0]}||
     `else
     dut.u05.param_tag[origin_check_slot]!==origin_check_tag||
     `endif
     dut.u05.origin_x[origin_check_slot]!==origin_check_x||
     dut.u05.origin_y[origin_check_slot]!==origin_check_y||
     dut.u05.replace_slot[origin_check_lane]!==origin_check_replace)begin
   $display("FAIL M05 origin/parameter publication lane=%0d slot=%0d",origin_check_lane,origin_check_slot);$finish;
  end
 end
 if(origin_check_invalidate&&dut.u05.tile_origin_valid!==48'b0)begin
  $display("FAIL M05 origin invalidation");$finish;
 end
end

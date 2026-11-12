`ifdef TEST_CANCEL_RESTART
integer restart_i,restart_frame;reg restart_armed=0;reg [511:0] restart_record;
integer restart_descriptor_cfg_index,restart_pa,restart_j,restart_before_h;
reg [511:0] restart_descriptor_cfg;reg [127:0] restart_descriptor_words[0:15];
localparam [63:0] RESTART_DESCRIPTOR_BASE=64'hc000800;
function [31:0] restart_crc32;
 input [511:0] record_data;integer byte_i,bit_i;reg [31:0] value;
 begin
  value=32'hffffffff;
  for(byte_i=0;byte_i<60;byte_i=byte_i+1)begin
   value=value^{24'd0,record_data[byte_i*8+:8]};
   for(bit_i=0;bit_i<8;bit_i=bit_i+1)
    value=value[0]?(value>>1)^32'hedb88320:value>>1;
  end
  restart_crc32=~value;
 end
endfunction
wire [47:0] restart_commits;
genvar restart_g;
generate for(restart_g=0;restart_g<48;restart_g=restart_g+1)begin:restart_observe
 assign restart_commits[restart_g]=dut.u09.lanes[restart_g].lane.commit;
end endgenerate
initial begin
 wait(rst_n);
 // Real kernel/blend work must have reached CT before this global cancel.
 while(!(|restart_commits))@(negedge clk);
 if(sample_seen!=0)begin $display("FAIL restart armed after image capture");$finish;end
 restart_armed=1;flush_epoch=1;flush_valid=1;
 wait(flush_ack);@(negedge clk);test_epoch=1;flush_valid=0;
 repeat(32)@(negedge clk);
 if(dut.u03.epoch!=1||dut.u05.param_valid!=0||dut.u05.tile_origin_valid!=0)begin
  $display("FAIL restart did not retire old epoch/cache");$finish;
 end
 // Reconfigure only mutable regions and bindings. Immutable sealed model
 // assets survive flush. Raw pose/camera/static data are the original inputs.
 scatter_captured=0;sort_checked_count=0;sort_checked_tiles=0;
 restart_descriptor_cfg_index=-1;
 for(restart_i=0;restart_i<`V2_CONTROL_COUNT;restart_i=restart_i+1)begin
  restart_record={controls[restart_i*4+3],controls[restart_i*4+2],controls[restart_i*4+1],controls[restart_i*4]};
  if(restart_record[63:48]==1&&restart_record[175:160]==12)begin
   restart_descriptor_cfg=restart_record;restart_descriptor_cfg_index=restart_i;
  end
  if(restart_record[63:48]!=2&&!(restart_record[63:48]==1&&restart_record[178]))begin
   restart_record[95:64]=1;
   if(restart_record[63:48]==3&&restart_record[175:160]==6)
    restart_record[255:192]=RESTART_DESCRIPTOR_BASE;
   restart_record[511:480]=restart_crc32(restart_record);
   controls[restart_i*4]=restart_record[127:0];
   controls[restart_i*4+1]=restart_record[255:128];
   controls[restart_i*4+2]=restart_record[383:256];
   controls[restart_i*4+3]=restart_record[511:384];
   send_record(restart_i);
  end
 end
 if(restart_descriptor_cfg_index<0)begin $display("FAIL restart missing M06 input descriptor");$finish;end
 // Copy input metadata only; upload through HOST, with no computed data.
 for(restart_j=0;restart_j<16;restart_j=restart_j+1)begin
  restart_pa=physical(restart_descriptor_cfg[255:192])+restart_j*16;
  restart_descriptor_words[restart_j]=memory[restart_pa>>6][(restart_pa&63)*8+:128];
 end
 restart_descriptor_words[1][95:64]=1; // M06D epoch at byte offset 24.
 restart_descriptor_cfg[95:64]=1;
 restart_descriptor_cfg[191:176]=16'h0003; // HOST writable, no model seal.
 restart_descriptor_cfg[255:192]=RESTART_DESCRIPTOR_BASE;
 restart_descriptor_cfg[287:256]=256;restart_descriptor_cfg[319:288]=0;
 restart_descriptor_cfg[335:320]=256;restart_descriptor_cfg[351:336]=1;
 restart_descriptor_cfg[511:480]=restart_crc32(restart_descriptor_cfg);
 controls[restart_descriptor_cfg_index*4]=restart_descriptor_cfg[127:0];
 controls[restart_descriptor_cfg_index*4+1]=restart_descriptor_cfg[255:128];
 controls[restart_descriptor_cfg_index*4+2]=restart_descriptor_cfg[383:256];
 controls[restart_descriptor_cfg_index*4+3]=restart_descriptor_cfg[511:384];
 send_record(restart_descriptor_cfg_index);
 restart_before_h=host_count;
 @(negedge clk);ih10c_payload={32'd1,32'd256,RESTART_DESCRIPTOR_BASE,8'd0,txn};ih10c_valid=1;
 @(posedge clk);while(!ih10c_ready)@(posedge clk);@(negedge clk);ih10c_valid=0;
 for(restart_j=0;restart_j<16;restart_j=restart_j+1)begin
  ih10_payload={8'd0,(restart_j==15),16'hffff,restart_descriptor_words[restart_j],txn};ih10_valid=1;
  @(posedge clk);while(!ih10_ready)@(posedge clk);@(negedge clk);ih10_valid=0;
 end
 while(host_count==restart_before_h)@(negedge clk);txn=txn+1;
 $display("RESTART_DESCRIPTOR_HOST_UPLOADED epoch=1 bytes=256");
 for(restart_frame=0;restart_frame<`V2_FRAME_COUNT;restart_frame=restart_frame+1)begin
  @(negedge clk);ih10c_payload={32'd1,32'd478,frame_bases[restart_frame],8'd1,txn};ih10c_valid=1;
  @(posedge clk);while(!ih10c_ready)@(posedge clk);@(negedge clk);ih10c_valid=0;
  for(restart_i=0;restart_i<30;restart_i=restart_i+1)begin
   ih10_payload={8'd0,(restart_i==29),(restart_i==29?16'h3fff:16'hffff),frame[restart_frame*30+restart_i],txn};ih10_valid=1;
   @(posedge clk);while(!ih10_ready)@(posedge clk);@(negedge clk);ih10_valid=0;
  end
  txn=txn+1;
 end
 $display("RESTART_NEW_EPOCH_INPUT_SUBMITTED epoch=1; await actual Golden outputs");
end
`endif

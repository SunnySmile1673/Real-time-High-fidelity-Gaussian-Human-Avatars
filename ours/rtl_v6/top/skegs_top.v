// Fixed V7 T3_Q500 production module; see external release documentation.
module skegs_top #(parameter INITIAL_LOCAL=0,parameter SAMPLE_TILE_COUNT=0,parameter [511:0]SAMPLE_TILE_IDS=0)(
 input wire clk,rst_n,flush_valid,
 input wire [31:0] flush_epoch,
 output wire flush_ack,
 input wire  ih10c_valid,
 output wire  ih10c_ready,
 input wire [167:0] ih10c_payload,
 input wire  ih10_valid,
 output wire  ih10_ready,
 input wire [184:0] ih10_payload,
 output wire  i10host_valid,
 input wire  i10host_ready,
 output wire [231:0] i10host_payload,
 output wire  i10ddr_valid,
 input wire  i10ddr_ready,
 output wire [167:0] i10ddr_payload,
 output wire  i10ddrw_valid,
 input wire  i10ddrw_ready,
 output wire [616:0] i10ddrw_payload,
 input wire  iddr10_valid,
 output wire  iddr10_ready,
 input wire [616:0] iddr10_payload
);
 reg [2:0] flush_state;
 wire host_command_ready,host_data_ready;
 wire block_host=flush_valid||flush_state!=0;
 assign ih10c_ready=host_command_ready&&!block_host;
 assign ih10_ready=host_data_ready&&!block_host;
 wire  ack1;
 wire  i1001_valid;
 wire  i1001_ready;
 wire [320:0] i1001_payload;
 wire  i0103_valid;
 wire  i0103_ready;
 wire [320:0] i0103_payload;
 wire  i0301_valid;
 wire  i0301_ready;
 wire [409:0] i0301_payload;
 wire  i0401_valid;
 wire  i0401_ready;
 wire [255:0] i0401_payload;
 wire  i0501_valid;
 wire  i0501_ready;
 wire [255:0] i0501_payload;
 wire  i0701_valid;
 wire  i0701_ready;
 wire [255:0] i0701_payload;
 wire  i0110_valid;
 wire  i0110_ready;
 wire [255:0] i0110_payload;
 wire  i1001d_valid;
 wire  i1001d_ready;
 wire [321:0] i1001d_payload;
 wire  i0104_valid;
 wire  i0104_ready;
 wire [321:0] i0104_payload;
 wire  i0105_valid;
 wire  i0105_ready;
 wire [321:0] i0105_payload;
 wire  i0107_valid;
 wire  i0107_ready;
 wire [321:0] i0107_payload;
 wire  i1001e_valid;
 wire  i1001e_ready;
 wire [231:0] i1001e_payload;
 wire  i0104e_valid;
 wire  i0104e_ready;
 wire [231:0] i0104e_payload;
 wire  i0105e_valid;
 wire  i0105e_ready;
 wire [231:0] i0105e_payload;
 wire  i0107e_valid;
 wire  i0107e_ready;
 wire [231:0] i0107e_payload;
 wire [31:0] m01_protocol_errors;
 wire [31:0] m01_completed_m04;
 wire [31:0] m01_completed_m05;
 wire [31:0] m01_completed_m07;
 wire  m02_bones_release_valid;
 wire [95:0] m02_bones_release_tag;
 wire  m02_bones_owned;
 wire [95:0] m02_bones_owner_tag;
 wire  ack2;
 wire  i0302_valid;
 wire  i0302_ready;
 wire [409:0] i0302_payload;
 wire  i0203_valid;
 wire  i0203_ready;
 wire [231:0] i0203_payload;
 wire  i0210r_valid;
 wire  i0210r_ready;
 wire [255:0] i0210r_payload;
 wire  i1002d_valid;
 wire  i1002d_ready;
 wire [321:0] i1002d_payload;
 wire  i0210a_valid;
 wire  i0210a_ready;
 wire [255:0] i0210a_payload;
 wire  i0210w_valid;
 wire  i0210w_ready;
 wire [321:0] i0210w_payload;
 wire  i1002e_valid;
 wire  i1002e_ready;
 wire [231:0] i1002e_payload;
 wire [63:0] m02_cycles;
 wire [31:0] m02_overflow_count;
 wire [31:0] m02_read_transactions;
 wire [31:0] m02_write_transactions;
 wire [31:0] m02_read_bytes;
 wire [31:0] m02_write_bytes;
 wire  ack3;
 wire  i0603_valid;
 wire  i0603_ready;
 wire [231:0] i0603_payload;
 wire  i1003_valid;
 wire  i1003_ready;
 wire [231:0] i1003_payload;
 wire  i0304_valid;
 wire  i0304_ready;
 wire [409:0] i0304_payload;
 wire  i0306_valid;
 wire  i0306_ready;
 wire [409:0] i0306_payload;
 wire  i0310_valid;
 wire  i0310_ready;
 wire [409:0] i0310_payload;
 wire [31:0] m03_protocol_errors;
 wire  m03_error_hold;
 wire  ack4;
 wire  i1004e_valid;
 wire  i1004e_ready;
 wire [231:0] i1004e_payload;
 wire  i0804_valid;
 wire  i0804_ready;
 wire [401:0] i0804_payload;
 wire  i0408_valid;
 wire  i0408_ready;
 wire [151:0] i0408_payload;
 wire  i0410a_valid;
 wire  i0410a_ready;
 wire [255:0] i0410a_payload;
 wire  i0410w_valid;
 wire  i0410w_ready;
 wire [321:0] i0410w_payload;
 wire  i0406_valid;
 wire  i0406_ready;
 wire [231:0] i0406_payload;
 wire  i0410e_valid;
 wire  i0410e_ready;
 wire [231:0] i0410e_payload;
 wire [63:0] m04_cycles;
 wire [31:0] m04_read_bytes;
 wire [31:0] m04_write_bytes;
 wire [31:0] m04_read_transactions;
 wire [31:0] m04_write_transactions;
 wire [31:0] m04_switches;
 wire  m04_error_hold;
 wire  ack5;
 wire  i0605_valid;
 wire  i0605_ready;
 wire [409:0] i0605_payload;
 wire  i1005c_valid;
 wire  i1005c_ready;
 wire [409:0] i1005c_payload;
 wire  i1005e_valid;
 wire  i1005e_ready;
 wire [231:0] i1005e_payload;
 wire [47:0] i0905_valid;
 wire [47:0] i0905_ready;
 wire [10751:0] i0905_payload;
 wire [47:0] i0509_valid;
 wire [47:0] i0509_ready;
 wire [10463:0] i0509_payload;
 wire  i0510a_valid;
 wire  i0510a_ready;
 wire [255:0] i0510a_payload;
 wire  i0510w_valid;
 wire  i0510w_ready;
 wire [321:0] i0510w_payload;
 wire  i0506_valid;
 wire  i0506_ready;
 wire [321:0] i0506_payload;
 wire  i0506e_valid;
 wire  i0506e_ready;
 wire [231:0] i0506e_payload;
 wire  i0510e_valid;
 wire  i0510e_ready;
 wire [231:0] i0510e_payload;
 wire [63:0] m05_cycles;
 wire [31:0] m05_read_bytes;
 wire [31:0] m05_write_bytes;
 wire [31:0] m05_read_transactions;
 wire [31:0] m05_write_transactions;
 wire  m05_pre_active;
 wire  m05_kernel_active;
 wire  ack6;
 wire  i1006d_valid;
 wire  i1006d_ready;
 wire [321:0] i1006d_payload;
 wire  i1006e_valid;
 wire  i1006e_ready;
 wire [231:0] i1006e_payload;
 wire  i0610r_valid;
 wire  i0610r_ready;
 wire [255:0] i0610r_payload;
 wire  i0610w_valid;
 wire  i0610w_ready;
 wire [321:0] i0610w_payload;
 wire  i0610a_valid;
 wire  i0610a_ready;
 wire [255:0] i0610a_payload;
 wire  ack7;
 wire  m07_cfg_valid;
 wire  m07_cfg_ready;
 wire [447:0] m07_cfg_payload;
 wire  i0710a_valid;
 wire  i0710a_ready;
 wire [255:0] i0710a_payload;
 wire  i0710w_valid;
 wire  i0710w_ready;
 wire [321:0] i0710w_payload;
 wire  i1007e_valid;
 wire  i1007e_ready;
 wire [231:0] i1007e_payload;
 wire  m07_sealed_valid;
 wire  m07_sealed_ready;
 wire [231:0] m07_sealed_payload;
 wire [63:0] m07_cycles;
 wire [31:0] m07_references;
 wire [31:0] m07_protocol_errors;
 wire  ack8;
 wire  m08_sort_valid;
 wire  m08_sort_ready;
 wire [231:0] m08_sort_payload;
 wire  i0810r_valid;
 wire  i0810r_ready;
 wire [255:0] i0810r_payload;
 wire  i1008d_valid;
 wire  i1008d_ready;
 wire [321:0] i1008d_payload;
 wire  i0810a_valid;
 wire  i0810a_ready;
 wire [255:0] i0810a_payload;
 wire  i0810w_valid;
 wire  i0810w_ready;
 wire [321:0] i0810w_payload;
 wire  i1008e_valid;
 wire  i1008e_ready;
 wire [231:0] i1008e_payload;
 wire  i0809_valid;
 wire  i0809_ready;
 wire [231:0] i0809_payload;
 wire [63:0] m08_cycles;
 wire [63:0] m08_read_bytes;
 wire [63:0] m08_write_bytes;
 wire [31:0] m08_transactions;
 wire [31:0] m08_tiles_accepted;
 wire [31:0] m08_compare_count0;
 wire [31:0] m08_compare_count1;
 wire  ack9;
 wire  i1009c_valid;
 wire  i1009c_ready;
 wire [409:0] i1009c_payload;
 wire  i0910r_valid;
 wire  i0910r_ready;
 wire [255:0] i0910r_payload;
 wire  i1009d_valid;
 wire  i1009d_ready;
 wire [321:0] i1009d_payload;
 wire  i1009e_valid;
 wire  i1009e_ready;
 wire [231:0] i1009e_payload;
 wire  i0910e_valid;
 wire  i0910e_ready;
 wire [231:0] i0910e_payload;
 wire [7:0] i0910p_valid;
 wire [7:0] i0910p_ready;
 wire [1607:0] i0910p_payload;
 wire [3:0] m09_frame_done;
 wire [63:0] m09_cycles;
 wire [47:0] m09_lane_idle;
 wire  ack10;
 wire [63:0] m10_bus_read_bytes;
 wire [63:0] m10_bus_write_bytes;
 wire [31:0] m10_protocol_errors;
 // Drain compute readers while M01/M10 still service accepted requests.
 // M03's acknowledgement depends on the final M10 epoch notification.

 reg [9:0] flush_seen;
 reg scheduler_flush_sent,transport_flush_sent;
 reg [31:0] saved_flush_epoch;
 wire flush_clients=flush_state>=1&&flush_state<=3;
 // M09 must retire its already-issued kernels while M05 is still alive.
 // Clearing both together loses those returns and deadlocks lane DRAIN.
 wire flush_kernel=flush_clients&&(flush_seen[8]||ack9);
 wire flush_dispatch=flush_state==2||flush_state==3;
 wire flush_scheduler=flush_state==1&&!scheduler_flush_sent;
 wire flush_transport=flush_state==3&&!transport_flush_sent;
 wire [9:0] flush_acks={ack10,ack9,ack8,ack7,ack6,ack5,ack4,ack3,ack2,ack1};
 assign flush_ack=flush_state==4;
 always @(posedge clk)begin
  if(!rst_n)begin flush_state<=0;saved_flush_epoch<=0;flush_seen<=0;scheduler_flush_sent<=0;transport_flush_sent<=0;end
  else begin
   if(flush_state!=0)flush_seen<=flush_seen|flush_acks;
   if(flush_scheduler)scheduler_flush_sent<=1;
   if(flush_transport)transport_flush_sent<=1;
   case(flush_state)
    0:if(flush_valid)begin saved_flush_epoch<=flush_epoch;flush_seen<=0;scheduler_flush_sent<=0;transport_flush_sent<=0;flush_state<=1;end
    1:if(((flush_seen|flush_acks)&10'b0111111010)==10'b0111111010)flush_state<=2;
    2:if(flush_seen[0]||ack1)flush_state<=3;
    3:if((flush_seen[9]||ack10)&&(flush_seen[2]||ack3))flush_state<=4;
    4:if(!flush_valid)flush_state<=0;
   endcase
  end
 end
 assign m02_bones_release_valid=i0603_valid&&i0603_ready&&i0603_payload[127:96]==7;
 assign m02_bones_release_tag=i0603_payload[95:0];
 assign i0804_valid=1'b0;assign i0804_payload=402'b0;assign i0408_ready=1'b1;
 m01_dispatch #(.M04_MODEL_OBJECTS_ENABLE(1),.M05_MODEL_OBJECTS_ENABLE(1)) u01(
 .clk(clk),
 .rst_n(rst_n),
 .flush_valid(flush_dispatch),
 .flush_epoch(saved_flush_epoch),
 .flush_ack(ack1),
 .i1001_valid(i1001_valid),
 .i1001_ready(i1001_ready),
 .i1001_payload(i1001_payload),
 .i0103_valid(i0103_valid),
 .i0103_ready(i0103_ready),
 .i0103_payload(i0103_payload),
 .i0301_valid(i0301_valid),
 .i0301_ready(i0301_ready),
 .i0301_payload(i0301_payload),
 .i0401_valid(i0401_valid),
 .i0401_ready(i0401_ready),
 .i0401_payload(i0401_payload),
 .i0501_valid(i0501_valid),
 .i0501_ready(i0501_ready),
 .i0501_payload(i0501_payload),
 .i0701_valid(i0701_valid),
 .i0701_ready(i0701_ready),
 .i0701_payload(i0701_payload),
 .i0110_valid(i0110_valid),
 .i0110_ready(i0110_ready),
 .i0110_payload(i0110_payload),
 .i1001d_valid(i1001d_valid),
 .i1001d_ready(i1001d_ready),
 .i1001d_payload(i1001d_payload),
 .i0104_valid(i0104_valid),
 .i0104_ready(i0104_ready),
 .i0104_payload(i0104_payload),
 .i0105_valid(i0105_valid),
 .i0105_ready(i0105_ready),
 .i0105_payload(i0105_payload),
 .i0107_valid(i0107_valid),
 .i0107_ready(i0107_ready),
 .i0107_payload(i0107_payload),
 .i1001e_valid(i1001e_valid),
 .i1001e_ready(i1001e_ready),
 .i1001e_payload(i1001e_payload),
 .i0104e_valid(i0104e_valid),
 .i0104e_ready(i0104e_ready),
 .i0104e_payload(i0104e_payload),
 .i0105e_valid(i0105e_valid),
 .i0105e_ready(i0105e_ready),
 .i0105e_payload(i0105e_payload),
 .i0107e_valid(i0107e_valid),
 .i0107e_ready(i0107e_ready),
 .i0107e_payload(i0107e_payload),
 .protocol_errors(m01_protocol_errors),
 .completed_m04(m01_completed_m04),
 .completed_m05(m01_completed_m05),
 .completed_m07(m01_completed_m07));
 m02_pose_skeleton  u02(
 .bones_release_valid(m02_bones_release_valid),
 .bones_release_tag(m02_bones_release_tag),
 .bones_owned(m02_bones_owned),
 .bones_owner_tag(m02_bones_owner_tag),
 .clk(clk),
 .rst_n(rst_n),
 .flush_valid(flush_clients),
 .flush_epoch(saved_flush_epoch),
 .flush_ack(ack2),
 .i0302_valid(i0302_valid),
 .i0302_ready(i0302_ready),
 .i0302_payload(i0302_payload),
 .i0203_valid(i0203_valid),
 .i0203_ready(i0203_ready),
 .i0203_payload(i0203_payload),
 .i0210r_valid(i0210r_valid),
 .i0210r_ready(i0210r_ready),
 .i0210r_payload(i0210r_payload),
 .i1002d_valid(i1002d_valid),
 .i1002d_ready(i1002d_ready),
 .i1002d_payload(i1002d_payload),
 .i0210a_valid(i0210a_valid),
 .i0210a_ready(i0210a_ready),
 .i0210a_payload(i0210a_payload),
 .i0210w_valid(i0210w_valid),
 .i0210w_ready(i0210w_ready),
 .i0210w_payload(i0210w_payload),
 .i1002e_valid(i1002e_valid),
 .i1002e_ready(i1002e_ready),
 .i1002e_payload(i1002e_payload),
 .cycles(m02_cycles),
 .overflow_count(m02_overflow_count),
 .read_transactions(m02_read_transactions),
 .write_transactions(m02_write_transactions),
 .read_bytes(m02_read_bytes),
 .write_bytes(m02_write_bytes));
 m03_temporal #(.INITIAL_LOCAL(INITIAL_LOCAL)) u03(
 .clk(clk),
 .rst_n(rst_n),
 .flush_valid(flush_scheduler),
 .flush_epoch(saved_flush_epoch),
 .flush_ack(ack3),
 .i0103_valid(i0103_valid),
 .i0103_ready(i0103_ready),
 .i0103_payload(i0103_payload),
 .i0203_valid(i0203_valid),
 .i0203_ready(i0203_ready),
 .i0203_payload(i0203_payload),
 .i0603_valid(i0603_valid),
 .i0603_ready(i0603_ready),
 .i0603_payload(i0603_payload),
 .i1003_valid(i1003_valid),
 .i1003_ready(i1003_ready),
 .i1003_payload(i1003_payload),
 .i0301_valid(i0301_valid),
 .i0301_ready(i0301_ready),
 .i0301_payload(i0301_payload),
 .i0302_valid(i0302_valid),
 .i0302_ready(i0302_ready),
 .i0302_payload(i0302_payload),
 .i0304_valid(i0304_valid),
 .i0304_ready(i0304_ready),
 .i0304_payload(i0304_payload),
 .i0306_valid(i0306_valid),
 .i0306_ready(i0306_ready),
 .i0306_payload(i0306_payload),
 .i0310_valid(i0310_valid),
 .i0310_ready(i0310_ready),
 .i0310_payload(i0310_payload),
 .protocol_errors(m03_protocol_errors),
 .error_hold(m03_error_hold));
 m04_array  u04(
 .clk(clk),
 .rst_n(rst_n),
 .flush_valid(flush_clients),
 .flush_epoch(saved_flush_epoch),
 .flush_ack(ack4),
 .i0304_valid(i0304_valid),
 .i0304_ready(i0304_ready),
 .i0304_payload(i0304_payload),
 .i0104_valid(i0104_valid),
 .i0104_ready(i0104_ready),
 .i0104_payload(i0104_payload),
 .i0104e_valid(i0104e_valid),
 .i0104e_ready(i0104e_ready),
 .i0104e_payload(i0104e_payload),
 .i1004e_valid(i1004e_valid),
 .i1004e_ready(i1004e_ready),
 .i1004e_payload(i1004e_payload),
 .i0804_valid(i0804_valid),
 .i0804_ready(i0804_ready),
 .i0804_payload(i0804_payload),
 .i0408_valid(i0408_valid),
 .i0408_ready(i0408_ready),
 .i0408_payload(i0408_payload),
 .i0401_valid(i0401_valid),
 .i0401_ready(i0401_ready),
 .i0401_payload(i0401_payload),
 .i0410a_valid(i0410a_valid),
 .i0410a_ready(i0410a_ready),
 .i0410a_payload(i0410a_payload),
 .i0410w_valid(i0410w_valid),
 .i0410w_ready(i0410w_ready),
 .i0410w_payload(i0410w_payload),
 .i0406_valid(i0406_valid),
 .i0406_ready(i0406_ready),
 .i0406_payload(i0406_payload),
 .i0410e_valid(i0410e_valid),
 .i0410e_ready(i0410e_ready),
 .i0410e_payload(i0410e_payload),
 .cycles(m04_cycles),
 .read_bytes(m04_read_bytes),
 .write_bytes(m04_write_bytes),
 .read_transactions(m04_read_transactions),
 .write_transactions(m04_write_transactions),
 .switches(m04_switches),
 .error_hold(m04_error_hold));
 m05_array  u05(
 .clk(clk),
 .rst_n(rst_n),
 .flush_valid(flush_kernel),
 .flush_epoch(saved_flush_epoch),
 .flush_ack(ack5),
 .i0605_valid(i0605_valid),
 .i0605_ready(i0605_ready),
 .i0605_payload(i0605_payload),
 .i1005c_valid(i1005c_valid),
 .i1005c_ready(i1005c_ready),
 .i1005c_payload(i1005c_payload),
 .i0105_valid(i0105_valid),
 .i0105_ready(i0105_ready),
 .i0105_payload(i0105_payload),
 .i0105e_valid(i0105e_valid),
 .i0105e_ready(i0105e_ready),
 .i0105e_payload(i0105e_payload),
 .i1005e_valid(i1005e_valid),
 .i1005e_ready(i1005e_ready),
 .i1005e_payload(i1005e_payload),
 .i0905_valid(i0905_valid),
 .i0905_ready(i0905_ready),
 .i0905_payload(i0905_payload),
 .i0509_valid(i0509_valid),
 .i0509_ready(i0509_ready),
 .i0509_payload(i0509_payload),
 .i0501_valid(i0501_valid),
 .i0501_ready(i0501_ready),
 .i0501_payload(i0501_payload),
 .i0510a_valid(i0510a_valid),
 .i0510a_ready(i0510a_ready),
 .i0510a_payload(i0510a_payload),
 .i0510w_valid(i0510w_valid),
 .i0510w_ready(i0510w_ready),
 .i0510w_payload(i0510w_payload),
 .i0506_valid(i0506_valid),
 .i0506_ready(i0506_ready),
 .i0506_payload(i0506_payload),
 .i0506e_valid(i0506e_valid),
 .i0506e_ready(i0506e_ready),
 .i0506e_payload(i0506e_payload),
 .i0510e_valid(i0510e_valid),
 .i0510e_ready(i0510e_ready),
 .i0510e_payload(i0510e_payload),
 .cycles(m05_cycles),
 .read_bytes(m05_read_bytes),
 .write_bytes(m05_write_bytes),
 .read_transactions(m05_read_transactions),
 .write_transactions(m05_write_transactions),
 .pre_active(m05_pre_active),
 .kernel_active(m05_kernel_active));
 m06_gaussian_temporal  u06(
 .clk(clk),
 .rst_n(rst_n),
 .flush_valid(flush_clients),
 .flush_epoch(saved_flush_epoch),
 .flush_ack(ack6),
 .i0306_valid(i0306_valid),
 .i0306_ready(i0306_ready),
 .i0306_payload(i0306_payload),
 .i0406_valid(i0406_valid),
 .i0406_ready(i0406_ready),
 .i0406_payload(i0406_payload),
 .i0506_valid(i0506_valid),
 .i0506_ready(i0506_ready),
 .i0506_payload(i0506_payload),
 .i0506e_valid(i0506e_valid),
 .i0506e_ready(i0506e_ready),
 .i0506e_payload(i0506e_payload),
 .i1006d_valid(i1006d_valid),
 .i1006d_ready(i1006d_ready),
 .i1006d_payload(i1006d_payload),
 .i1006e_valid(i1006e_valid),
 .i1006e_ready(i1006e_ready),
 .i1006e_payload(i1006e_payload),
 .i0603_valid(i0603_valid),
 .i0603_ready(i0603_ready),
 .i0603_payload(i0603_payload),
 .i0605_valid(i0605_valid),
 .i0605_ready(i0605_ready),
 .i0605_payload(i0605_payload),
 .i0610r_valid(i0610r_valid),
 .i0610r_ready(i0610r_ready),
 .i0610r_payload(i0610r_payload),
 .i0610w_valid(i0610w_valid),
 .i0610w_ready(i0610w_ready),
 .i0610w_payload(i0610w_payload),
 .i0610a_valid(i0610a_valid),
 .i0610a_ready(i0610a_ready),
 .i0610a_payload(i0610a_payload));
 m07_binning  u07(
 .clk(clk),
 .rst_n(rst_n),
 .flush_valid(flush_clients),
 .flush_epoch(saved_flush_epoch),
 .flush_ack(ack7),
 .cfg_valid(m07_cfg_valid),
 .cfg_ready(m07_cfg_ready),
 .cfg_payload(m07_cfg_payload),
 .i0701_valid(i0701_valid),
 .i0701_ready(i0701_ready),
 .i0701_payload(i0701_payload),
 .i0107_valid(i0107_valid),
 .i0107_ready(i0107_ready),
 .i0107_payload(i0107_payload),
 .i0107e_valid(i0107e_valid),
 .i0107e_ready(i0107e_ready),
 .i0107e_payload(i0107e_payload),
 .i0710a_valid(i0710a_valid),
 .i0710a_ready(i0710a_ready),
 .i0710a_payload(i0710a_payload),
 .i0710w_valid(i0710w_valid),
 .i0710w_ready(i0710w_ready),
 .i0710w_payload(i0710w_payload),
 .i1007e_valid(i1007e_valid),
 .i1007e_ready(i1007e_ready),
 .i1007e_payload(i1007e_payload),
 .i0708_valid(m07_sealed_valid),
 .i0708_ready(m07_sealed_ready),
 .i0708_payload(m07_sealed_payload),
 .cycles(m07_cycles),
 .references(m07_references),
 .protocol_errors(m07_protocol_errors));
 m08_sort  u08(
 .clk(clk),
 .rst_n(rst_n),
 .flush_valid(flush_clients),
 .flush_epoch(saved_flush_epoch-32'd1),
 .flush_ack(ack8),
 .i0708_valid(m08_sort_valid),
 .i0708_ready(m08_sort_ready),
 .i0708_payload(m08_sort_payload),
 .i0810r_valid(i0810r_valid),
 .i0810r_ready(i0810r_ready),
 .i0810r_payload(i0810r_payload),
 .i1008d_valid(i1008d_valid),
 .i1008d_ready(i1008d_ready),
 .i1008d_payload(i1008d_payload),
 .i0810a_valid(i0810a_valid),
 .i0810a_ready(i0810a_ready),
 .i0810a_payload(i0810a_payload),
 .i0810w_valid(i0810w_valid),
 .i0810w_ready(i0810w_ready),
 .i0810w_payload(i0810w_payload),
 .i1008e_valid(i1008e_valid),
 .i1008e_ready(i1008e_ready),
 .i1008e_payload(i1008e_payload),
 .i0809_valid(i0809_valid),
 .i0809_ready(i0809_ready),
 .i0809_payload(i0809_payload),
 .cycles(m08_cycles),
 .read_bytes(m08_read_bytes),
 .write_bytes(m08_write_bytes),
 .transactions(m08_transactions),
 .tiles_accepted(m08_tiles_accepted),
 .compare_count0(m08_compare_count0),
 .compare_count1(m08_compare_count1));
 m09_raster #(.SAMPLE_TILE_COUNT(SAMPLE_TILE_COUNT),.SAMPLE_TILE_IDS(SAMPLE_TILE_IDS)) u09(
 .clk(clk),
 .rst_n(rst_n),
 .flush_valid(flush_clients),
 .flush_epoch(saved_flush_epoch),
 .flush_ack(ack9),
 .i1009c_valid(i1009c_valid),
 .i1009c_ready(i1009c_ready),
 .i1009c_payload(i1009c_payload),
 .i0809_valid(i0809_valid),
 .i0809_ready(i0809_ready),
 .i0809_payload(i0809_payload),
 .i0910r_valid(i0910r_valid),
 .i0910r_ready(i0910r_ready),
 .i0910r_payload(i0910r_payload),
 .i1009d_valid(i1009d_valid),
 .i1009d_ready(i1009d_ready),
 .i1009d_payload(i1009d_payload),
 .i1009e_valid(i1009e_valid),
 .i1009e_ready(i1009e_ready),
 .i1009e_payload(i1009e_payload),
 .i0910e_valid(i0910e_valid),
 .i0910e_ready(i0910e_ready),
 .i0910e_payload(i0910e_payload),
 .i0905_valid(i0905_valid),
 .i0905_ready(i0905_ready),
 .i0905_payload(i0905_payload),
 .i0509_valid(i0509_valid),
 .i0509_ready(i0509_ready),
 .i0509_payload(i0509_payload),
 .i0910p_valid(i0910p_valid),
 .i0910p_ready(i0910p_ready),
 .i0910p_payload(i0910p_payload),
 .frame_done(m09_frame_done),
 .cycles(m09_cycles),
 .lane_idle(m09_lane_idle));
 m10_store #(.INITIAL_LOCAL(INITIAL_LOCAL)) u10(
 .clk(clk),
 .rst_n(rst_n),
 .flush_valid(flush_transport),
 .i0310_valid(i0310_valid),
 .i0310_ready(i0310_ready),
 .i0310_payload(i0310_payload),
 .i0910p_valid(i0910p_valid),
 .i0910p_ready(i0910p_ready),
 .i0910p_payload(i0910p_payload),
 .i0410e_valid(i0410e_valid),
 .i0410e_ready(i0410e_ready),
 .i0410e_payload(i0410e_payload),
 .i0510e_valid(i0510e_valid),
 .i0510e_ready(i0510e_ready),
 .i0510e_payload(i0510e_payload),
 .i0910e_valid(i0910e_valid),
 .i0910e_ready(i0910e_ready),
 .i0910e_payload(i0910e_payload),
 .i1005c_valid(i1005c_valid),
 .i1005c_ready(i1005c_ready),
 .i1005c_payload(i1005c_payload),
 .i1009c_valid(i1009c_valid),
 .i1009c_ready(i1009c_ready),
 .i1009c_payload(i1009c_payload),
 .i1003_valid(i1003_valid),
 .i1003_ready(i1003_ready),
 .i1003_payload(i1003_payload),
 .flush_epoch(saved_flush_epoch),
 .flush_ack(ack10),
 .ih10c_valid(ih10c_valid&&!block_host),
 .ih10c_ready(host_command_ready),
 .ih10c_payload(ih10c_payload),
 .ih10_valid(ih10_valid&&!block_host),
 .ih10_ready(host_data_ready),
 .ih10_payload(ih10_payload),
 .i1001_valid(i1001_valid),
 .i1001_ready(i1001_ready),
 .i1001_payload(i1001_payload),
 .i10host_valid(i10host_valid),
 .i10host_ready(i10host_ready),
 .i10host_payload(i10host_payload),
 .i10ddr_valid(i10ddr_valid),
 .i10ddr_ready(i10ddr_ready),
 .i10ddr_payload(i10ddr_payload),
 .i10ddrw_valid(i10ddrw_valid),
 .i10ddrw_ready(i10ddrw_ready),
 .i10ddrw_payload(i10ddrw_payload),
 .iddr10_valid(iddr10_valid),
 .iddr10_ready(iddr10_ready),
 .iddr10_payload(iddr10_payload),
 .bus_read_bytes(m10_bus_read_bytes),
 .bus_write_bytes(m10_bus_write_bytes),
 .protocol_errors(m10_protocol_errors),
 .i0110_valid(i0110_valid),
 .i0110_ready(i0110_ready),
 .i0110_payload(i0110_payload),
 .i0210r_valid(i0210r_valid),
 .i0210r_ready(i0210r_ready),
 .i0210r_payload(i0210r_payload),
 .i0610r_valid(i0610r_valid),
 .i0610r_ready(i0610r_ready),
 .i0610r_payload(i0610r_payload),
 .i0810r_valid(i0810r_valid),
 .i0810r_ready(i0810r_ready),
 .i0810r_payload(i0810r_payload),
 .i0910r_valid(i0910r_valid),
 .i0910r_ready(i0910r_ready),
 .i0910r_payload(i0910r_payload),
 .i0210a_valid(i0210a_valid),
 .i0210a_ready(i0210a_ready),
 .i0210a_payload(i0210a_payload),
 .i0210w_valid(i0210w_valid),
 .i0210w_ready(i0210w_ready),
 .i0210w_payload(i0210w_payload),
 .i0410a_valid(i0410a_valid),
 .i0410a_ready(i0410a_ready),
 .i0410a_payload(i0410a_payload),
 .i0410w_valid(i0410w_valid),
 .i0410w_ready(i0410w_ready),
 .i0410w_payload(i0410w_payload),
 .i0510a_valid(i0510a_valid),
 .i0510a_ready(i0510a_ready),
 .i0510a_payload(i0510a_payload),
 .i0510w_valid(i0510w_valid),
 .i0510w_ready(i0510w_ready),
 .i0510w_payload(i0510w_payload),
 .i0610a_valid(i0610a_valid),
 .i0610a_ready(i0610a_ready),
 .i0610a_payload(i0610a_payload),
 .i0610w_valid(i0610w_valid),
 .i0610w_ready(i0610w_ready),
 .i0610w_payload(i0610w_payload),
 .i0710a_valid(i0710a_valid),
 .i0710a_ready(i0710a_ready),
 .i0710a_payload(i0710a_payload),
 .i0710w_valid(i0710w_valid),
 .i0710w_ready(i0710w_ready),
 .i0710w_payload(i0710w_payload),
 .m07_cfg_valid(m07_cfg_valid),
 .m07_cfg_ready(m07_cfg_ready),
 .m07_cfg_payload(m07_cfg_payload),
 .m07_sealed_valid(m07_sealed_valid),
 .m07_sealed_ready(m07_sealed_ready),
 .m07_sealed_payload(m07_sealed_payload),
 .m08_sort_valid(m08_sort_valid),
 .m08_sort_ready(m08_sort_ready),
 .m08_sort_payload(m08_sort_payload),
 .i0810a_valid(i0810a_valid),
 .i0810a_ready(i0810a_ready),
 .i0810a_payload(i0810a_payload),
 .i0810w_valid(i0810w_valid),
 .i0810w_ready(i0810w_ready),
 .i0810w_payload(i0810w_payload),
 .i1001d_valid(i1001d_valid),
 .i1001d_ready(i1001d_ready),
 .i1001d_payload(i1001d_payload),
 .i1002d_valid(i1002d_valid),
 .i1002d_ready(i1002d_ready),
 .i1002d_payload(i1002d_payload),
 .i1006d_valid(i1006d_valid),
 .i1006d_ready(i1006d_ready),
 .i1006d_payload(i1006d_payload),
 .i1008d_valid(i1008d_valid),
 .i1008d_ready(i1008d_ready),
 .i1008d_payload(i1008d_payload),
 .i1009d_valid(i1009d_valid),
 .i1009d_ready(i1009d_ready),
 .i1009d_payload(i1009d_payload),
 .i1001e_valid(i1001e_valid),
 .i1001e_ready(i1001e_ready),
 .i1001e_payload(i1001e_payload),
 .i1002e_valid(i1002e_valid),
 .i1002e_ready(i1002e_ready),
 .i1002e_payload(i1002e_payload),
 .i1004e_valid(i1004e_valid),
 .i1004e_ready(i1004e_ready),
 .i1004e_payload(i1004e_payload),
 .i1005e_valid(i1005e_valid),
 .i1005e_ready(i1005e_ready),
 .i1005e_payload(i1005e_payload),
 .i1006e_valid(i1006e_valid),
 .i1006e_ready(i1006e_ready),
 .i1006e_payload(i1006e_payload),
 .i1007e_valid(i1007e_valid),
 .i1007e_ready(i1007e_ready),
 .i1007e_payload(i1007e_payload),
 .i1008e_valid(i1008e_valid),
 .i1008e_ready(i1008e_ready),
 .i1008e_payload(i1008e_payload),
 .i1009e_valid(i1009e_valid),
 .i1009e_ready(i1009e_ready),
 .i1009e_payload(i1009e_payload));
endmodule

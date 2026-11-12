// Exercise the transaction SRAM with unaligned, multi-beat traffic and stalls.
module tb_dma_sram;
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0;
 reg [1:0] req_valid=0,wr_valid=0,rd_ready=0;
 wire [1:0] req_ready,wr_ready,rd_valid,ev_valid;
 reg [511:0] req_payload=0;
 reg [643:0] wr_payload=0;
 wire [643:0] rd_payload;
 wire [463:0] ev_payload;
 wire ddr_valid,ddrw_valid,ddrr_ready;
 reg ddr_ready=0,ddrw_ready=0,ddrr_valid=0;
 wire [167:0] ddr_payload;
 wire [616:0] ddrw_payload;
 reg [616:0] ddrr_payload=0;
 wire [63:0] bus_read_bytes,bus_write_bytes;
 wire [31:0] errors;
 m10_dma #(.OWNERS(2)) dut(
  .clk(clk),.rst_n(rst_n),.flush_valid(1'b0),.flush_epoch(32'd0),.flush_ack(),
  .cancel_valid(1'b0),.cancel_tag(96'd0),.cancel_busy(),
  .rejected_write_valid(1'b0),.rejected_write_owner(8'd0),.rejected_write_identity(144'd0),
  .req_valid(req_valid),.req_ready(req_ready),.req_payload(req_payload),.req_nbits(64'd0),
  .image_line_data(512'd0),.image_line_keep(64'd0),
  .wr_valid(wr_valid),.wr_ready(wr_ready),.wr_payload(wr_payload),
  .rd_valid(rd_valid),.rd_ready(rd_ready),.rd_payload(rd_payload),
  .ev_valid(ev_valid),.ev_ready(2'b00),.ev_payload(ev_payload),
  .ddr_valid(ddr_valid),.ddr_ready(ddr_ready),.ddr_payload(ddr_payload),
  .ddrw_valid(ddrw_valid),.ddrw_ready(ddrw_ready),.ddrw_payload(ddrw_payload),
  .ddrr_valid(ddrr_valid),.ddrr_ready(ddrr_ready),.ddrr_payload(ddrr_payload),
  .bus_read_bytes(bus_read_bytes),.bus_write_bytes(bus_write_bytes),.protocol_errors(errors));
 task fail;
  input [255:0] reason;
  begin $display("FAIL %0s",reason);$finish;end
 endtask
 task request;
  input integer who;
  input [7:0] kind;
  input [63:0] addr;
  input [31:0] count;
  input [127:0] token;
  begin
   @(negedge clk);
   req_payload[who*256+:256]={8'd0,count,addr,16'd1,kind,token};
   req_valid[who]=1;
   @(posedge clk);while(!req_ready[who])@(posedge clk);
   @(negedge clk);req_valid[who]=0;
  end
 endtask
 task command;
  input [63:0] addr;
  input [7:0] kind;
  output [31:0] id;
  begin
   @(negedge clk);while(!ddr_valid)@(negedge clk);
   if(ddr_payload[103:40]!==addr||ddr_payload[39:32]!==kind)fail("DDR command");
   id=ddr_payload[31:0];ddr_ready=1;
   @(negedge clk);ddr_ready=0;
  end
 endtask
 task reply;
  input [31:0] id;
  input [7:0] start;
  integer j;
  reg [511:0] data;
  begin
   for(j=0;j<64;j=j+1)data[j*8+:8]=start+j;
   @(negedge clk);ddrr_payload={8'd0,1'b1,64'hffffffffffffffff,data,id};ddrr_valid=1;
   @(posedge clk);while(!ddrr_ready)@(posedge clk);
   @(negedge clk);ddrr_valid=0;
  end
 endtask
 task receive;
  input integer who,offset,count;
  input [7:0] start;
  input last;
  reg [321:0] packet;
  reg [127:0] data;
  integer j;
  begin
   @(negedge clk);while(!rd_valid[who])@(negedge clk);
   packet=rd_payload[who*322+:322];data=0;
   for(j=0;j<count;j=j+1)data[j*8+:8]=start+j;
   if(packet[321:194]!==data||packet[183:176]!==count*8||packet[175:144]!==offset*8||
      packet[185]!==last||packet[184]!==(offset==0))fail("DDR read data/tag/offset");
   repeat(4)begin
    @(negedge clk);if(!rd_valid[who]||rd_payload[who*322+:322]!==packet)fail("read payload stall");
   end
   rd_ready[who]=1;@(negedge clk);rd_ready[who]=0;
  end
 endtask
 reg [31:0] id0,id1;
 integer i;
 initial begin
  repeat(3)@(negedge clk);rst_n=1;
  request(0,0,64'd57,32'd77,128'h100000000);
  command(64'd0,0,id0);
  request(1,0,64'd131,32'd8,128'h200000000);
  command(64'd128,0,id1);
  reply(id0,0);reply(id1,128);
  receive(1,0,8,131,1);
  command(64'd64,0,id0);reply(id0,64);
  for(i=0;i<4;i=i+1)receive(0,i*16,16,57+i*16,0);
  command(64'd128,0,id0);reply(id0,128);receive(0,64,13,121,1);
  request(1,1,64'd260,32'd4,128'h300000000);
  @(negedge clk);
  wr_payload[643:322]={128'h44332211,8'd0,1'b1,1'b1,8'd32,32'd0,16'd1,128'h300000000};
  wr_valid[1]=1;
  @(posedge clk);while(!wr_ready[1])@(posedge clk);
  @(negedge clk);wr_valid=0;
  command(64'd256,1,id1);
  if(!ddrw_valid||ddrw_payload[607:544]!==64'hf0||
     ddrw_payload[95:32]!==64'h4433221100000000||ddrw_payload[31:0]!==id1)fail("write data or mask");
  ddrw_ready=1;@(negedge clk);ddrw_ready=0;reply(id1,0);
  // The two reads retain their completion packets until acknowledged.
  if(ev_valid!==2'b11||bus_read_bytes!==64'd256||bus_write_bytes!==64'd64||errors!==0)fail("DMA completion/counters");
  $display("PASS transaction SRAM read, write, alignment and backpressure");$finish;
 end
 initial begin #30000;fail("timeout");end
endmodule

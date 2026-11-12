// 16 KiB scratchpad. Eight interleaved four-byte banks allow any
// contiguous 28-byte read or 16-byte masked write, including unaligned beats.
module m06_work_sram (
 input clk,
 input read_enable,input [13:0] read_address,output [223:0] read_data,
 input write_enable,input [13:0] write_address,input [15:0] write_mask,input [127:0] write_data
);
 wire [255:0] bank_data;
 reg [4:0] read_offset;
 always @(posedge clk) if(read_enable)read_offset<=read_address[4:0];
 wire [511:0] rotated={bank_data,bank_data}>>({read_offset,3'b0});
 assign read_data=rotated[223:0];
 genvar bank,byte_index;
 generate for(bank=0;bank<8;bank=bank+1)begin:banks
  localparam [2:0] BANK=bank;
  wire [8:0] read_row=read_address[13:5]+(BANK<read_address[4:2]);
  wire [8:0] write_row=write_address[13:5]+(BANK<write_address[4:2]);
  wire [2:0] word_distance=BANK-write_address[4:2];
  wire [31:0] d,mask;
  for(byte_index=0;byte_index<4;byte_index=byte_index+1)begin:bytes
   localparam [1:0] BYTE_INDEX=byte_index;
   wire [5:0] offset={1'b0,word_distance,BYTE_INDEX}-{4'b0,write_address[1:0]};
   wire byte_we=offset<16&&write_mask[offset[3:0]];
   assign d[byte_index*8+:8]=write_data[offset[3:0]*8+:8];
   assign mask[byte_index*8+:8]={8{byte_we}};
  end
  skegs_sram_masked #(.WIDTH(32),.DEPTH(512),.AW(9)) store(
   .clk(clk),.re(read_enable),.ra(read_row),.q(bank_data[bank*32+:32]),
   .we(write_enable&&|mask),.wa(write_row),.d(d),.wmask(mask));
 end endgenerate
endmodule

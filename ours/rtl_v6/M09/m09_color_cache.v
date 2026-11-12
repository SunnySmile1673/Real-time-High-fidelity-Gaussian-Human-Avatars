// Fixed V7 T3_Q500 production module; see external release documentation.
module m09_color_cache #(parameter BITS=10,COMPACT=1)(
 input clk,rst_n,clear,alloc_valid,lookup_enable,input[1:0]alloc_slot,
 input[15:0]lookup_gid,input[1:0]lookup_slot,input[95:0]lookup_identity,input[63:0]lookup_base,
 output hit,output[47:0]rgb,output[95:0]params,output[31:0]lookup_generation,
 input fill_valid,input[15:0]fill_gid,input[1:0]fill_slot,input[31:0]fill_generation,
 input[95:0]fill_identity,input[63:0]fill_base,input[47:0]fill_rgb,input[95:0]fill_params,
 output fill_stale);
 reg [(1<<BITS)-1:0] valid;
 wire tag_match,fill_allowed,wrap_clear;
 wire [BITS-1:0] ri=lookup_gid[BITS-1:0],wi=fill_gid[BITS-1:0];
 wire store_write=rst_n&&fill_valid&&fill_allowed;
 wire read_collision=store_write&&wi==ri;
 wire store_read=rst_n&&lookup_enable&&!clear&&!read_collision;
 reg response_valid;
 wire [159:0] entry;
 assign {params,rgb}=entry[159:16];
 assign hit=response_valid&&valid[ri]&&entry[15:0]==lookup_gid&&tag_match&&
  !clear&&!wrap_clear&&!(alloc_valid&&alloc_slot==lookup_slot);
 assign fill_stale=fill_valid&&!fill_allowed;
 generate if(COMPACT)begin:compact
  reg [31:0] generation[0:3];
  wire [33:0] tag;
  integer j;
  assign lookup_generation=generation[lookup_slot];
  assign wrap_clear=alloc_valid&&generation[alloc_slot]==32'hffffffff;
  assign tag_match=tag=={generation[lookup_slot],lookup_slot};
  assign fill_allowed=!clear&&!wrap_clear&&!(alloc_valid&&alloc_slot==fill_slot)&&fill_generation==generation[fill_slot];
  skegs_sram #(.WIDTH(194),.DEPTH(1<<BITS),.AW(BITS)) cache_data(
   .clk(clk),.re(store_read),.ra(ri),.q({tag,entry}),
   .we(store_write),.wa(wi),.d({fill_generation,fill_slot,fill_params,fill_rgb,fill_gid}));
  always @(posedge clk)begin
   if(!rst_n)for(j=0;j<4;j=j+1)generation[j]<=0;
   else if(alloc_valid)generation[alloc_slot]<=generation[alloc_slot]+1'b1;
  end
 end else begin:full
  wire [159:0] tag;
  assign lookup_generation=0;
  assign wrap_clear=0;
  assign tag_match=tag=={lookup_identity,lookup_base};
  assign fill_allowed=!clear;
  skegs_sram #(.WIDTH(320),.DEPTH(1<<BITS),.AW(BITS)) cache_data(
   .clk(clk),.re(store_read),.ra(ri),.q({tag,entry}),
   .we(store_write),.wa(wi),.d({fill_identity,fill_base,fill_params,fill_rgb,fill_gid}));
 end endgenerate
 // The raster holds the lookup key until it consumes this synchronous result.
 always @(posedge clk)begin
  if(!rst_n||clear||wrap_clear)begin valid<=0;response_valid<=0;end
  else begin
   if(lookup_enable)response_valid<=store_read;
   else if(store_write)response_valid<=0;
   if(store_write)valid[wi]<=1;
  end
 end
endmodule

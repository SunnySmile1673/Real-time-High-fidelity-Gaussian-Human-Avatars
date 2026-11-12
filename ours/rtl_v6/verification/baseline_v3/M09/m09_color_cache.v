// Fixed V7 T3_Q500 production module; see external release documentation.
module m09_color_cache #(parameter BITS=10,COMPACT=1)(
 input clk,rst_n,clear,alloc_valid,lookup_enable,input[1:0]alloc_slot,
 input[15:0]lookup_gid,input[1:0]lookup_slot,input[95:0]lookup_identity,input[63:0]lookup_base,
 output hit,output[47:0]rgb,output[95:0]params,output[31:0]lookup_generation,
 input fill_valid,input[15:0]fill_gid,input[1:0]fill_slot,input[31:0]fill_generation,
 input[95:0]fill_identity,input[63:0]fill_base,input[47:0]fill_rgb,input[95:0]fill_params,
 output fill_stale);
 reg[(1<<BITS)-1:0]valid;
 reg[15:0]gid[0:(1<<BITS)-1];reg[47:0]data_rgb[0:(1<<BITS)-1];reg[95:0]data_params[0:(1<<BITS)-1];
 wire tag_match,fill_allowed,wrap_clear;
 reg[BITS-1:0]last_read_index;
 wire[BITS-1:0]ri=lookup_enable?lookup_gid[BITS-1:0]:last_read_index,wi=fill_gid[BITS-1:0];
 always @(posedge clk)if(!rst_n)last_read_index<=0;else if(lookup_enable)last_read_index<=lookup_gid[BITS-1:0];
 assign rgb=data_rgb[ri];assign params=data_params[ri];
 assign hit=lookup_enable&&valid[ri]&&gid[ri]==lookup_gid&&tag_match&&!clear&&!wrap_clear&&!(alloc_valid&&alloc_slot==lookup_slot);
 assign fill_stale=fill_valid&&!fill_allowed;
 generate if(COMPACT)begin:compact
  reg[31:0]generation[0:3];reg[1:0]slot[0:(1<<BITS)-1];reg[31:0]entry_generation[0:(1<<BITS)-1];integer j;
  assign lookup_generation=generation[lookup_slot];
  assign wrap_clear=alloc_valid&&generation[alloc_slot]==32'hffffffff;
  assign tag_match=slot[ri]==lookup_slot&&entry_generation[ri]==generation[lookup_slot];
  assign fill_allowed=!clear&&!wrap_clear&&!(alloc_valid&&alloc_slot==fill_slot)&&fill_generation==generation[fill_slot];
  always @(posedge clk)begin
   if(!rst_n)begin for(j=0;j<4;j=j+1)generation[j]<=0;end
   else begin
    if(alloc_valid)generation[alloc_slot]<=generation[alloc_slot]+1;
    if(fill_valid&&fill_allowed)begin slot[wi]<=fill_slot;entry_generation[wi]<=fill_generation;end
   end
  end
 end else begin:full
  reg[95:0]identity[0:(1<<BITS)-1];reg[63:0]base[0:(1<<BITS)-1];
  assign lookup_generation=0;assign wrap_clear=0;
  assign tag_match=identity[ri]==lookup_identity&&base[ri]==lookup_base;
  assign fill_allowed=!clear;
  always @(posedge clk)if(rst_n&&fill_valid&&fill_allowed)begin identity[wi]<=fill_identity;base[wi]<=fill_base;end
 end endgenerate
 always @(posedge clk)begin
  if(!rst_n||clear||wrap_clear)valid<=0;
  else if(fill_valid&&fill_allowed)begin valid[wi]<=1;gid[wi]<=fill_gid;data_rgb[wi]<=fill_rgb;data_params[wi]<=fill_params;end
 end
endmodule

// Fixed V7 T3_Q500 production module; see external release documentation.
module m05_param_cache #(parameter BITS=7)(input clk,rst_n,clear,lookup,
 input[175:0]key,output reg hit,output reg[127:0]data,
 input fill,input[175:0]fill_key,input[127:0]fill_data);
 reg[(1<<BITS)-1:0]valid;reg[175:0]tags[0:(1<<BITS)-1];reg[127:0]values[0:(1<<BITS)-1];
 always @(posedge clk)begin
  if(!rst_n||clear)begin valid<=0;hit<=0;end
  else begin
   hit<=0;
   if(lookup)begin
    hit<=valid[key[BITS-1:0]]&&tags[key[BITS-1:0]]==key;
    data<=values[key[BITS-1:0]];
    if(fill&&fill_key==key)begin hit<=1;data<=fill_data;end
   end
   if(fill)begin valid[fill_key[BITS-1:0]]<=1;tags[fill_key[BITS-1:0]]<=fill_key;values[fill_key[BITS-1:0]]<=fill_data;end
  end
 end
endmodule

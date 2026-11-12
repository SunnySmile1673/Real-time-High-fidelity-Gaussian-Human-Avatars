// Fixed V7 T3_Q500 production module; see external release documentation.
module m07_scatter_address(
 input wire clk,rst_n,cancel,
 input wire in_valid,output wire in_ready,input wire[63:0]base,input wire[31:0]cursor,input wire[63:0]key,
 output wire out_valid,input wire out_ready,output wire[63:0]out_addr,out_key,output wire empty
);
 wire[32:0]low_sum={1'b0,base[31:0]}+{1'b0,cursor[28:0],3'b0};
 wire[3:0]upper_offset={1'b0,cursor[31:29]}+{3'b0,low_sum[32]};
 wire lv,lr,hv;wire[131:0]lp;wire[127:0]hp;
 m07_fifo #(.W(132),.DEPTH(2)) low_stage(
 .clk(clk),.rst_n(rst_n),.clear(cancel),.in_valid(in_valid&&!cancel),.in_ready(in_ready),
 .in_data({key,upper_offset,base[63:32],low_sum[31:0]}),.out_valid(lv),.out_ready(lr),.out_data(lp),.level());
 wire[31:0]high_sum=lp[63:32]+{28'b0,lp[67:64]};
 m07_fifo #(.W(128),.DEPTH(2)) high_stage(
 .clk(clk),.rst_n(rst_n),.clear(cancel),.in_valid(lv&&!cancel),.in_ready(lr),
 .in_data({lp[131:68],high_sum,lp[31:0]}),.out_valid(hv),.out_ready(out_ready),.out_data(hp),.level());
 assign out_valid=hv&&!cancel;assign out_addr=hp[63:0];assign out_key=hp[127:64];
 assign empty=!lv&&!hv;
endmodule

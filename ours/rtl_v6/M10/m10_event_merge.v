// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_event_merge #(parameter INPUTS=2,W=232)(
 input wire clk,rst_n,clear,input wire[INPUTS-1:0]in_valid,
 output reg[INPUTS-1:0]in_ready,input wire[INPUTS*W-1:0]in_payload,
 output wire out_valid,input wire out_ready,output wire[W-1:0]out_payload
);
 reg[7:0]rr;integer i,j,selected;wire space;wire[3:0]level;reg push;reg[W-1:0]data;
 always @*begin
 selected=-1;in_ready=0;push=0;data=0;
 for(i=0;i<INPUTS;i=i+1)begin j=rr+i;if(j>=INPUTS)j=j-INPUTS;if(selected<0&&in_valid[j])selected=j;end
 if(selected>=0&&!clear)begin in_ready[selected]=space;push=in_valid[selected];data=in_payload[selected*W+:W];end
 end
 m10_fifo #(.W(W),.DEPTH(8)) queue(clk,rst_n,clear,push,space,data,out_valid,out_ready,out_payload,level);
 always @(posedge clk)begin
 if(!rst_n||clear)rr<=0;
 else if(push&&space)rr<=selected==INPUTS-1?0:selected+1;
 end
endmodule

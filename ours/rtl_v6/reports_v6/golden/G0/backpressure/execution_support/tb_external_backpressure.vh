// Optional reproducible external backpressure; never injects DUT results.
`ifdef TEST_EXTERNAL_BACKPRESSURE
reg [31:0] bp_rng=32'd29;
function [31:0] bp_next;
 input [31:0] value;reg [31:0] x;
 begin x=value^(value<<13);x=x^(x>>17);bp_next=x^(x<<5);end
endfunction
always @(negedge clk)begin
 if(!rst_n)begin bp_rng=32'd29;i10ddr_ready=1;i10ddrw_ready=1;i10host_ready=1;end
 else begin
  bp_rng=bp_next(bp_rng);
  i10ddr_ready=bp_rng[0]||bp_rng[3];
  i10ddrw_ready=bp_rng[7]||bp_rng[11];
  i10host_ready=bp_rng[13]||bp_rng[17];
 end
end
`endif

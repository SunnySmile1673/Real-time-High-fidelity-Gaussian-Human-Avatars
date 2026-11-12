// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_pixel_divider #(parameter TAG_W=203)(
 input wire clk,rst_n,clear,input wire in_valid,output wire in_ready,
 input wire[31:0]numerator,input wire[15:0]denominator,input wire[TAG_W-1:0]in_tag,
 output wire out_valid,input wire out_ready,output wire[31:0]quotient,
 output wire[15:0]remainder,output wire[TAG_W-1:0]out_tag
);
 reg[32:0]valid;reg[31:0]q[0:32];reg[15:0]r[0:32],d[0:32];reg[TAG_W-1:0]tag[0:32];
 wire ce=!valid[32]||out_ready;assign in_ready=ce;
 assign out_valid=valid[32];assign quotient=q[32];assign remainder=r[32];assign out_tag=tag[32];
 always @(posedge clk)begin
 if(!rst_n||clear)valid[0]<=0;
 else if(ce)begin valid[0]<=in_valid;if(in_valid)begin q[0]<=numerator;r[0]<=0;d[0]<=denominator==0?16'd1:denominator;tag[0]<=in_tag;end end
 end
 genvar g;
 generate for(g=0;g<32;g=g+1)begin:stages
 wire[16:0]trial={r[g],q[g][31]};wire ge=trial>={1'b0,d[g]};
 always @(posedge clk)begin
 if(!rst_n||clear)valid[g+1]<=0;
 else if(ce)begin
 valid[g+1]<=valid[g];
 if(valid[g])begin q[g+1]<={q[g][30:0],ge};r[g+1]<=ge?trial-{1'b0,d[g]}:trial;d[g+1]<=d[g];tag[g+1]<=tag[g];end
 end
 end
 end endgenerate
endmodule

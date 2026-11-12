// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_udiv32 #(parameter DIGITS_PER_CYCLE=4,parameter FAST_POWER2=1)(
 input wire clk,rst_n,clear,start,input wire[31:0]numerator,input wire[15:0]denominator,
 output reg busy,output reg done,output reg[31:0]quotient,output reg[15:0]remainder
);
 reg[31:0]q;reg[15:0]r,d;reg[5:0]step;
 wire[15:0]normalized_d=denominator==0?16'd1:denominator;
 wire power2=(normalized_d&(normalized_d-16'd1))==0;
 reg[3:0]power_shift;
 always @*begin
 case(normalized_d)
 16'h0001:power_shift=0;16'h0002:power_shift=1;
 16'h0004:power_shift=2;16'h0008:power_shift=3;
 16'h0010:power_shift=4;16'h0020:power_shift=5;
 16'h0040:power_shift=6;16'h0080:power_shift=7;
 16'h0100:power_shift=8;16'h0200:power_shift=9;
 16'h0400:power_shift=10;16'h0800:power_shift=11;
 16'h1000:power_shift=12;16'h2000:power_shift=13;
 16'h4000:power_shift=14;16'h8000:power_shift=15;
 default:power_shift=0;
 endcase
 end
 wire[31:0]q_digit[0:DIGITS_PER_CYCLE];wire[15:0]r_digit[0:DIGITS_PER_CYCLE];
 assign q_digit[0]=q;assign r_digit[0]=r;
 genvar g;
 generate
 if(DIGITS_PER_CYCLE<1||DIGITS_PER_CYCLE>8||32%DIGITS_PER_CYCLE!=0)begin:invalid_digits
  M10_DIV_DIGITS_MUST_DIVIDE_32 unsupported_configuration();
 end
 for(g=0;g<DIGITS_PER_CYCLE;g=g+1)begin:digits
  wire[16:0]trial={r_digit[g],q_digit[g][31]};wire ge=trial>={1'b0,d};
  assign q_digit[g+1]={q_digit[g][30:0],ge};
  assign r_digit[g+1]=ge?trial-{1'b0,d}:trial;
 end
 endgenerate
 always @(posedge clk)begin
 if(!rst_n||clear)begin busy<=0;done<=0;step<=0;end
 else begin
 done<=0;
 if(start&&!busy)begin
 step<=0;
 if(FAST_POWER2!=0&&power2)begin
 quotient<=numerator>>power_shift;remainder<=numerator[15:0]&(normalized_d-16'd1);
 busy<=0;done<=1;
 end else begin busy<=1;q<=numerator;r<=0;d<=normalized_d;end
 end
 else if(busy)begin
 q<=q_digit[DIGITS_PER_CYCLE];r<=r_digit[DIGITS_PER_CYCLE];
 if(step==32-DIGITS_PER_CYCLE)begin busy<=0;done<=1;quotient<=q_digit[DIGITS_PER_CYCLE];remainder<=r_digit[DIGITS_PER_CYCLE];end else step<=step+DIGITS_PER_CYCLE;
 end
 end
 end
endmodule

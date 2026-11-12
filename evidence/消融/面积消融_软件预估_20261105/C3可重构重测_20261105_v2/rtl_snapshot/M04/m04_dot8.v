// Fixed V7 T3_Q500 production module; see external release documentation.
module m04_dot8(input wire clk,rst_n,start,input wire [5:0] groups,
 input wire [2047:0] x,w,input wire [255:0] bias,
 output wire [5:0] group_index,output wire fetch,
 output reg busy,done,output reg [255:0] result,
 output reg [63:0] mul_valid,add_valid,output reg [2047:0] mul_a,mul_b,add_a,add_b,
 input wire [63:0] mul_ov,add_ov,input wire [2047:0] mul_y,add_y);
 reg fetch_delayed;reg [1:0] group_delayed;reg [5:0] issued,total;reg [4:0] tail;reg [3:0] state;
 reg [31:0] ps[0:31];reg [1:0] tags[0:14];reg [14:0] token;
 reg [255:0] final_bias;integer l,k,sl,sk;
 assign group_index=issued;assign fetch=busy&&state==1&&issued<total;
 always @*begin
  l=0;k=0;mul_valid=0;mul_a=0;mul_b=0;add_valid=0;add_a=0;add_b=0;
  if(state==1)begin
   if(fetch_delayed)begin mul_valid=64'hffffffffffffffff;mul_a=x;mul_b=w;end
   for(l=0;l<8;l=l+1)begin
    for(k=0;k<4;k=k+1)begin
     add_valid[l*8+k]=mul_ov[l*8+2*k];
     add_a[(l*8+k)*32 +: 32]=mul_y[(l*8+2*k)*32 +: 32];
     add_b[(l*8+k)*32 +: 32]=mul_y[(l*8+2*k+1)*32 +: 32];
    end
    for(k=0;k<2;k=k+1)begin
     add_valid[l*8+4+k]=add_ov[l*8+2*k];
     add_a[(l*8+4+k)*32 +: 32]=add_y[(l*8+2*k)*32 +: 32];
     add_b[(l*8+4+k)*32 +: 32]=add_y[(l*8+2*k+1)*32 +: 32];
    end
    add_valid[l*8+6]=add_ov[l*8+4];
    add_a[(l*8+6)*32 +: 32]=add_y[(l*8+4)*32 +: 32];
    add_b[(l*8+6)*32 +: 32]=add_y[(l*8+5)*32 +: 32];
    add_valid[l*8+7]=add_ov[l*8+6];
    add_a[(l*8+7)*32 +: 32]=add_y[(l*8+6)*32 +: 32];
    add_b[(l*8+7)*32 +: 32]=ps[l*4+tags[11]];
   end
  end
  if(state==2)for(l=0;l<8;l=l+1)begin
   add_valid[l*8]=1;add_valid[l*8+1]=1;
   add_a[l*256 +: 32]=ps[l*4];add_b[l*256 +: 32]=ps[l*4+1];
   add_a[l*256+32 +: 32]=ps[l*4+2];add_b[l*256+32 +: 32]=ps[l*4+3];
  end
  if(state==3)for(l=0;l<8;l=l+1)begin
   add_valid[l*8+2]=add_ov[l*8];
   add_a[l*256+64 +: 32]=add_y[l*256 +: 32];
   add_b[l*256+64 +: 32]=add_y[l*256+32 +: 32];
   add_valid[l*8+3]=add_ov[l*8+2];
   add_a[l*256+96 +: 32]=add_y[l*256+64 +: 32];
   add_b[l*256+96 +: 32]=final_bias[l*32 +: 32];
  end
 end
 always @(posedge clk)begin
  if(!rst_n)begin busy<=0;done<=0;state<=0;issued<=0;token<=0;fetch_delayed<=0;end
  else begin
   done<=0;token<={token[13:0],fetch};
   fetch_delayed<=fetch;group_delayed<=issued[1:0];tags[0]<=group_delayed;for(sk=1;sk<15;sk=sk+1)tags[sk]<=tags[sk-1];
   if(start&&!busy)begin
    busy<=1;state<=1;issued<=0;total<=groups;tail<=0;final_bias<=bias;
    token<=0;for(sk=0;sk<32;sk=sk+1)ps[sk]<=0;
   end else if(state==1)begin
    if(fetch)issued<=issued+1'b1;
    for(sl=0;sl<8;sl=sl+1)if(add_ov[sl*8+7])ps[sl*4+tags[14]]<=add_y[(sl*8+7)*32 +: 32];
    // Last group: product/tree/accumulator result reaches ps at tail=15.
    // Entering state 2 here presents the updated ps to the next clock edge.
    if(issued==total)begin tail<=tail+1'b1;if(tail==15)state<=2;end
   end else if(state==2)state<=3;
   else if(state==3&&add_ov[3])begin
    for(sl=0;sl<8;sl=sl+1)result[sl*32 +: 32]<=add_y[(sl*8+3)*32 +: 32];
    busy<=0;done<=1;state<=0;
   end
  end
 end
endmodule

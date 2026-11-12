// Fixed V7 T3_Q500 production module; see external release documentation.
module m02_matmul(input wire clk,rst_n,start,input wire [511:0] a,b,
 output reg busy,done,output reg [511:0] result,output reg numeric_error);
 reg [4:0] issue;reg [31:0] av[0:3],bv[0:3];
 reg v0;wire [3:0] vm;wire [31:0] m[0:3];
 wire [1:0] vp;wire [31:0] pair0,pair1;wire vf;wire [31:0] sum;
 reg [3:0] tags[0:9];reg [3:0] tag0;
 integer k;genvar g;
 generate for(g=0;g<4;g=g+1)begin:mul
  m02_fp32_mul u(clk,rst_n,1'b1,v0,av[g],bv[g],vm[g],m[g]);
 end endgenerate
 m02_fp32_add p0(clk,rst_n,1'b1,vm[0],m[0],m[1],vp[0],pair0);
 m02_fp32_add p1(clk,rst_n,1'b1,vm[0],m[2],m[3],vp[1],pair1);
 m02_fp32_add final_add(clk,rst_n,1'b1,vp[0],pair0,pair1,vf,sum);
 always @(posedge clk)begin
  if(!rst_n)begin busy<=0;done<=0;v0<=0;issue<=16;numeric_error<=0;end
  else begin
   done<=0;v0<=0;
   for(k=1;k<10;k=k+1)tags[k]<=tags[k-1];
   tags[0]<=tag0;
   if(start&&!busy)begin busy<=1;issue<=0;numeric_error<=0;end
   if(busy&&issue<16)begin
    for(k=0;k<4;k=k+1)begin
     av[k]<=a[32*(4*issue[3:2]+k)+:32];
     bv[k]<=b[32*(4*k+issue[1:0])+:32];
    end
    tag0<=issue[3:0];v0<=1;issue<=issue+1'b1;
   end
   if(vf)begin
    result[32*tags[8]+:32]<=sum;
    if(sum[30:23]==255)numeric_error<=1;
    if(tags[8]==15)begin done<=1;busy<=0;end
   end
  end
 end
endmodule

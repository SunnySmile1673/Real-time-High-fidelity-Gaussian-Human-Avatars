// Fixed V7 T3_Q500 production module; see external release documentation.
module m09_fp32_add(input wire clk,rst_n,ce,valid,input wire [31:0] a,b,
 output reg out_valid,output reg [31:0] y);
// Binary32 integer datapath helpers; RNE, gradual underflow.
function automatic [27:0] m09_jam;
 input [27:0] a; input integer n;
 integer k; reg sticky; reg [27:0] v;
 begin
  sticky=0; v=0;
  if(n<=0) v=a;
  else if(n>=28) v={27'b0,|a};
  else begin
   v=a>>n;
   for(k=0;k<28;k=k+1) if(k<n) sticky=sticky|a[k];
   v[0]=v[0]|sticky;
  end
  m09_jam=v;
 end
endfunction
function automatic [31:0] m09_pack;
 input s; input integer exponent; input [27:0] sig;
 reg [27:0] v; reg [24:0] rounded; integer e,k,top,n;
 begin
  v=sig; e=exponent;
  if(v[27]) begin v=m09_jam(v,1); e=e+1; end
  // Priority leading-one encoder + one barrel shift, rather than 27 serial shifts.
  top=0;for(k=0;k<27;k=k+1)if(v[k])top=k;
  n=26-top;
  if(n>e-1)n=e-1;
  if(v!=0&&e>1)begin v=v<<n;e=e-n;end
  if(e<1) begin v=m09_jam(v,1-e); e=1; end
  rounded={1'b0,v[26:3]}+(v[2]&&(v[1]||v[0]||v[3]));
  if(rounded[24]) begin rounded=rounded>>1; e=e+1; end
  if(e>=255) m09_pack={s,8'hff,23'b0};
  else if(rounded==0) m09_pack={s,31'b0};
  else if(!rounded[23]) m09_pack={s,8'b0,rounded[22:0]};
  else m09_pack={s,8'b0,rounded[22:0]} | (e<<23);
 end
endfunction
function automatic [31:0] m09_half;
 input [15:0] h; integer e,k; reg [23:0] m;
 begin
  e=h[14:10];m={14'b0,h[9:0]};
  if(e==0) begin
   e=113;
   for(k=0;k<10;k=k+1) if(m!=0&&!m[10]) begin m=m<<1;e=e-1;end
   m09_half=m==0?{h[15],31'b0}:({h[15],8'b0,m[9:0],13'b0}|(e<<23));
  end else if(e==31) m09_half={h[15],8'hff,h[9:0],13'b0};
  else m09_half={h[15],8'b0,h[9:0],13'b0}|((e+112)<<23);
 end
endfunction
function automatic [15:0] m09_to_half;
 input [31:0] a;
 reg [63:0] m,v;reg guard,sticky;integer e,n,k;
 begin
  e=a[30:23]-112;m={40'b0,(a[30:23]!=0),a[22:0]};
  n=e>0?13:14-e;v=0;guard=0;sticky=0;
  if(n<64)v=m>>n;
  for(k=0;k<64;k=k+1)begin if(k==n-1)guard=m[k];if(k<n-1)sticky=sticky|m[k];end
  v=v+(guard&&(sticky||v[0]));
  if(e<=0)begin e=0;if(v[10])e=1;end
  else if(v[11])begin v=v>>1;e=e+1;end
  if(a[30:23]==255)m09_to_half={a[31],5'h1f,(a[22:0]!=0?10'h200:10'b0)};
  else if(e>=31)m09_to_half={a[31],5'h1f,10'b0};
  else m09_to_half={a[31],5'b0,v[9:0]}|(e<<10);
 end
endfunction
function automatic m09_lt;
 input [31:0] a,b;
 begin
  if(a[30:0]==0&&b[30:0]==0)m09_lt=0;
  else if(a[31]!=b[31])m09_lt=a[31];
  else m09_lt=a[31]?(a[30:0]>b[30:0]):(a[30:0]<b[30:0]);
 end
endfunction
function automatic [31:0] m09_max;
 input [31:0] a,b;begin m09_max=m09_lt(a,b)?b:a;end
endfunction
function automatic [31:0] m09_min;
 input [31:0] a,b;begin m09_min=m09_lt(a,b)?a:b;end
endfunction
 reg v1,v2,s1,s2,subtract,bad1,bad2;reg [27:0] big,aligned_low,total;
 reg negative_zero1,negative_zero2;
 reg [8:0] e1,e2;reg [8:0] ea,eb;reg [27:0] am,bm;
 always @*begin
  ea=a[30:23]==0?9'd1:{1'b0,a[30:23]};
  eb=b[30:23]==0?9'd1:{1'b0,b[30:23]};
  am={1'b0,(a[30:23]!=0),a[22:0],3'b0};
  bm={1'b0,(b[30:23]!=0),b[22:0],3'b0};
 end
 always @(posedge clk)begin
  if(!rst_n)begin v1<=0;v2<=0;out_valid<=0;end
  else if(ce)begin
   v1<=valid;v2<=v1;out_valid<=v2;
   if(!1||valid)begin
   if(ea>eb||(ea==eb&&am>=bm))begin
    big<=am;aligned_low<=m09_jam(bm,ea-eb);e1<=ea;s1<=a[31];
   end else begin
    big<=bm;aligned_low<=m09_jam(am,eb-ea);e1<=eb;s1<=b[31];
   end
   subtract<=a[31]^b[31];bad1<=a[30:23]==255||b[30:23]==255;
   negative_zero1<=a[31]&&b[31]&&a[30:0]==0&&b[30:0]==0;
   end
   if(!1||v1)begin negative_zero2<=negative_zero1;
   total<=subtract?(big-aligned_low):(big+aligned_low);e2<=e1;s2<=s1;bad2<=bad1;end
   if(!1||v2)begin
   if(bad2)y<=32'h7fc00000;
   else if(total==0)y<={negative_zero2,31'b0};else y<=m09_pack(s2,e2,total);
   end
  end
 end
endmodule

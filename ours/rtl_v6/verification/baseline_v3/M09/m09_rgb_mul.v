// Fixed V7 T3_Q500 production module; see external release documentation.
module m09_rgb_mul #(parameter TOKEN_CE=1)(
 input clk,rst_n,ce,in_valid,input [31:0]a,b,output reg[31:0]y);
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
 reg[23:0]na,nb;integer ea,eb,ta,tb,k;
 reg[12:0]ma;reg[10:0]mb;reg[23:0]product;
 reg signed[11:0]exponent,e2;reg sign,zero,bad,s2,z2,bad2,v1,v2;
 // The omitted low bits are exact zeros, including after subnormal normalization.
 wire[47:0]expanded_product={product,24'b0};
 wire[27:0]sig=expanded_product[47:20];
 always @*begin
  na={(a[30:23]!=0),a[22:0]};nb={(b[30:23]!=0),b[22:0]};
  ea=a[30:23]==0?1:a[30:23];eb=b[30:23]==0?1:b[30:23];ta=0;tb=0;
  for(k=0;k<24;k=k+1)begin if(na[k])ta=k;if(nb[k])tb=k;end
  if(na!=0)begin na=na<<(23-ta);ea=ea-(23-ta);end
  if(nb!=0)begin nb=nb<<(23-tb);eb=eb-(23-tb);end
 end
 always @(posedge clk)begin
  if(!rst_n)begin v1<=0;v2<=0;end
  else if(ce)begin
   v1<=in_valid;v2<=v1;
   if(!TOKEN_CE||in_valid)begin
    ma<=na[23:11];mb<=nb[23:13];exponent<=ea+eb-127;sign<=a[31]^b[31];
    zero<=a[30:0]==0||b[30:0]==0;bad<=a[30:23]==255||b[30:23]==255;
   end
   if(!TOKEN_CE||v1)begin product<=ma*mb;e2<=exponent;s2<=sign;z2<=zero;bad2<=bad;end
   if(!TOKEN_CE||v2)y<=bad2?32'h7fc00000:(z2?{s2,31'b0}:m09_pack(s2,$signed(e2),sig));
  end
 end
endmodule

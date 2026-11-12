// Fixed V7 T3_Q500 production module; see external release documentation.
module m09_precision_mul #(parameter M=12,parameter SHARED=0,parameter TOKEN_CE=0)(
 input wire clk,rst_n,ce,kernel_mode,token_valid,input wire[31:0]a,b,output wire[31:0]y);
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
 localparam P=SHARED?23:M;
 function automatic[31:0] quantize;
  input[31:0]x;reg[M:0]r;reg[8:0]e;reg sticky;integer j;
  begin
   r={1'b0,x[22-:M]};e={1'b0,x[30:23]};sticky=0;
   for(j=0;j<23;j=j+1)if(j<22-M)sticky=sticky|x[j];
   if(M<23)r=r+(x[23-M-1]&&(sticky||r[0]));
   if(r[M])e=e+1'b1;
   if(x[30:23]==255)quantize=x;
   else quantize={x[31],e[7:0],r[M-1:0],{(23-M){1'b0}}};
  end
 endfunction
 function automatic[31:0] pack_narrow;
  input s;input integer exponent;input[27:0]sig;
  reg[27:0]v;reg[M+1:0]r;reg sticky;integer e,k,top,n;
  begin
   v=sig;e=exponent;
   if(v[27])begin v=m09_jam(v,1);e=e+1;end
   top=0;for(k=0;k<27;k=k+1)if(v[k])top=k;
   n=26-top;if(n>e-1)n=e-1;
   if(v!=0&&e>1)begin v=v<<n;e=e-n;end
   if(e<1)begin v=m09_jam(v,1-e);e=1;end
   sticky=0;for(k=0;k<28;k=k+1)if(k<25-M)sticky=sticky|v[k];
   r={1'b0,v[26-:(M+1)]}+(v[25-M]&&(sticky||v[26-M]));
   if(r[M+1])begin r=r>>1;e=e+1;end
   if(e>=255)pack_narrow={s,8'hff,23'b0};
   else if(r==0)pack_narrow={s,31'b0};
   else if(!r[M])pack_narrow={s,8'b0,r[M-1:0],{(23-M){1'b0}}};
   else pack_narrow={s,e[7:0],r[M-1:0],{(23-M){1'b0}}};
  end
 endfunction
 wire[31:0]qa=(SHARED&&!kernel_mode)?a:quantize(a);
 wire[31:0]qb=(SHARED&&!kernel_mode)?b:quantize(b);
 reg[P:0]ma,mb,na,nb;reg[2*P+1:0]product;
 reg signed[11:0]exponent,e2;
 reg sign,zero,bad,s2,z2,bad2,narrow1,narrow2,v1,v2;
 reg[27:0]sig;integer ea,eb,ta,tb,k;reg sticky;
 reg[31:0]shared_y;
 reg[M+8:0]narrow_y;
 // Isolate the added narrow rounder while a shared slot carries PRE.
 // The full-precision PRE rounder and all pipeline enables keep advancing.
 wire narrow_active=(!SHARED)||narrow2;
 wire[27:0]narrow_sig=narrow_active?sig:28'b0;
 wire signed[11:0]narrow_exponent=narrow_active?e2:12'sd0;
 wire[31:0]packed=!narrow_active?32'b0:(bad2?32'h7fc00000:(z2?{s2,31'b0}:pack_narrow(s2,$signed(narrow_exponent),narrow_sig)));
 always @*begin
  na={(qa[30:23]!=0),qa[22-:P]};nb={(qb[30:23]!=0),qb[22-:P]};
  ea=qa[30:23]==0?1:qa[30:23];eb=qb[30:23]==0?1:qb[30:23];ta=0;tb=0;
  for(k=0;k<=P;k=k+1)begin if(na[k])ta=k;if(nb[k])tb=k;end
  if(na!=0)begin na=na<<(P-ta);ea=ea-(P-ta);end
  if(nb!=0)begin nb=nb<<(P-tb);eb=eb-(P-tb);end
  if(2*P>=26)sig=product>>(2*P-26);else sig=product<<(26-2*P);
  sticky=0;
  for(k=0;k<2*P+2;k=k+1)if(k<2*P-26)sticky=sticky|product[k];
  sig[0]=sig[0]|sticky;
 end
 always @(posedge clk)begin
 if(!rst_n)begin v1<=0;v2<=0;end
 else if(ce)begin
  v1<=token_valid;v2<=v1;
  if(!TOKEN_CE||token_valid)begin ma<=na;mb<=nb;exponent<=ea+eb-127;sign<=qa[31]^qb[31];
  zero<=qa[30:0]==0||qb[30:0]==0;bad<=qa[30:23]==255||qb[30:23]==255;
  narrow1<=kernel_mode;end
  if(!TOKEN_CE||v1)begin narrow2<=narrow1;
  product<=ma*mb;e2<=exponent;s2<=sign;z2<=zero;bad2<=bad;end
  if(!TOKEN_CE||v2)begin narrow_y<={packed[31:23],packed[22-:M]};
  if(SHARED)shared_y<=narrow2?packed:(bad2?32'h7fc00000:(z2?{s2,31'b0}:m09_pack(s2,$signed(e2),sig)));
  end
 end end
 generate if(SHARED)begin assign y=shared_y;end
 else begin assign y={narrow_y,{(23-M){1'b0}}};end endgenerate
endmodule

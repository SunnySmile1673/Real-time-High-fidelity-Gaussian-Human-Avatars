// Fixed V7 T3_Q500 production module; see external release documentation.
module m02_iter(input wire clk,rst_n,start,reciprocal,input wire [31:0] a,
 output reg busy,done,output reg [31:0] y);
// IEEE binary32 helpers. Integer datapaths only; round to nearest, ties even.
function automatic [27:0] m02_jam;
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
  m02_jam=v;
 end
endfunction
function automatic [31:0] m02_pack;
 input s; input integer exponent; input [27:0] sig;
 reg [27:0] v; reg [24:0] rounded; integer e,k,top,n;
 begin
  v=sig; e=exponent;
  if(v[27]) begin v=m02_jam(v,1); e=e+1; end
  // Priority leading-one encoder + one barrel shift, rather than 27 serial shifts.
  top=0;for(k=0;k<27;k=k+1)if(v[k])top=k;
  n=26-top;
  if(n>e-1)n=e-1;
  if(v!=0&&e>1)begin v=v<<n;e=e-n;end
  if(e<1) begin v=m02_jam(v,1-e); e=1; end
  rounded={1'b0,v[26:3]}+(v[2]&&(v[1]||v[0]||v[3]));
  if(rounded[24]) begin rounded=rounded>>1; e=e+1; end
  if(e>=255) m02_pack={s,8'hff,23'b0};
  else if(rounded==0) m02_pack={s,31'b0};
  else if(!rounded[23]) m02_pack={s,8'b0,rounded[22:0]};
  else m02_pack={s,8'b0,rounded[22:0]} | (e<<23);
 end
endfunction
function automatic [31:0] m02_half;
 input [15:0] h; integer e,k; reg [23:0] m;
 begin
  e=h[14:10];m={14'b0,h[9:0]};
  if(e==0) begin
   e=113;
   for(k=0;k<10;k=k+1) if(m!=0&&!m[10]) begin m=m<<1;e=e-1;end
   m02_half=m==0?{h[15],31'b0}:({h[15],8'b0,m[9:0],13'b0}|(e<<23));
  end else if(e==31) m02_half={h[15],8'hff,h[9:0],13'b0};
  else m02_half={h[15],8'b0,h[9:0],13'b0}|((e+112)<<23);
 end
endfunction
function automatic [31:0] m02_fixed_float;
 input [63:0] v; input integer frac;
 reg s;reg [63:0] mag;reg [27:0] sig;reg sticky;integer top,k,n;
 begin
  s=v[63];mag=s?(~v+64'd1):v;top=0;sticky=0;n=0;
  for(k=0;k<64;k=k+1) if(mag[k]) top=k;
  if(top<=26) sig=mag<<(26-top);
  else begin
   n=top-26;sig=mag>>n;
   for(k=0;k<64;k=k+1) if(k<n) sticky=sticky|mag[k];
   sig[0]=sig[0]|sticky;
  end
  m02_fixed_float=mag==0?32'b0:m02_pack(s,top-frac+127,sig);
 end
endfunction
// {overflow, signed Q code[11:0]}; F=9 or 10. No silent wrapping.
function automatic [12:0] m02_q12;
 input [31:0] a;input integer frac;
 reg [63:0] mag,base;reg guard,sticky;integer n,k,e;
 begin
  e=a[30:23];mag={40'b0,(e!=0),a[22:0]};guard=0;sticky=0;base=0;
  n=150-e-frac;if(e==0)n=149-frac;
  if(n>0) begin
   base=n<64?mag>>n:0;
   for(k=0;k<64;k=k+1)begin
    if(k==n-1)guard=mag[k];if(k<n-1)sticky=sticky|mag[k];
   end
   mag=base+(guard&&(sticky||base[0]));
  end else if(n>=-31) mag=mag<<(-n); else mag=64'hffffffffffffffff;
  if(e==255 || (!a[31]&&mag>2047) || (a[31]&&mag>2048))
   m02_q12={1'b1,(a[31]?12'h800:12'h7ff)};
  else m02_q12={1'b0,(a[31]?(~mag[11:0]+12'd1):mag[11:0])};
 end
endfunction
 reg mode,sign;reg [5:0] step;reg [63:0] rad,rem;
 reg [31:0] root;reg [23:0] den;
 reg signed [11:0] exponent;
 reg [63:0] next_rem,trial,next_rad;reg [31:0] next_root;
 reg [23:0] mant;integer e,k;reg [27:0] sig;
 always @*begin
  mant={(a[30:23]!=0),a[22:0]};e=a[30:23]==0?-126:a[30:23]-127;
  for(k=0;k<23;k=k+1)if(mant!=0&&!mant[23])begin mant=mant<<1;e=e-1;end
  next_rad=rad;next_rem=rem;next_root=root;trial=0;
  if(mode)begin
   next_rem=(rem<<1)|rad[31];next_rad={rad[62:0],1'b0};
   if(next_rem>={40'b0,den})begin next_rem=next_rem-den;next_root=(root<<1)|1;end
   else next_root=root<<1;
  end else begin
   next_rem=(rem<<2)|rad[63:62];next_rad=rad<<2;
   trial=({32'b0,root}<<2)|64'd1;
   if(next_rem>=trial)begin next_rem=next_rem-trial;next_root=(root<<1)|1;end
   else next_root=root<<1;
  end
  sig=next_root[27:0];sig[0]=sig[0]|(next_rem!=0);
 end
 always @(posedge clk)begin
  if(!rst_n)begin busy<=0;done<=0;end
  else begin
   done<=0;
   if(start&&!busy)begin
    mode<=reciprocal;sign<=a[31];step<=0;root<=0;den<=mant;
    if(a[30:23]==255 || (reciprocal&&a[30:0]==0) || (!reciprocal&&a[31]&&a[30:0]!=0))begin
     y<=32'h7fc00000;done<=1;
    end else if(a[30:0]==0)begin y<=a;done<=1;end
    else begin
     busy<=1;
     if(reciprocal)begin rem<=64'd262144;rad<=0;exponent<=126-e;end
     else begin
      rem<=0;rad<={40'b0,mant}<<(29+(e&1));exponent<=(e>>>1)+127;
     end
    end
   end else if(busy)begin
    rem<=next_rem;rad<=next_rad;root<=next_root;step<=step+1'b1;
    if(step==31)begin busy<=0;done<=1;y<=m02_pack(mode&&sign,$signed(exponent),sig);end
   end
  end
 end
endmodule

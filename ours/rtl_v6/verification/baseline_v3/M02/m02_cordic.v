// Fixed V7 T3_Q500 production module; see external release documentation.
module m02_cordic(input wire clk,rst_n,start,input wire [31:0] theta,
 output reg busy,done,output reg [31:0] sine,cosine);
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
 reg [2:0] state;reg [4:0] iter;reg [4:0] reduce;
 reg [63:0] angle;reg signed [33:0] x,y,z;
 reg signed [33:0] nx,ny,nz,atan_v;
 reg signed [63:0] folded;reg [63:0] raw;
 integer shift;
 always @*begin
  shift=theta[30:23]-120;
  raw={40'b0,1'b1,theta[22:0]};
  if(theta[30:0]==0)raw=0;
  else if(shift>=0)raw=raw<<shift;
  else begin
   // RNE for the FP32 -> Q30 boundary (general branch theta >= 2^-10).
   raw=(raw>>(-shift))+((raw>>( -shift-1))&1 && (((raw&((64'd1<<(-shift-1))-1))!=0)||((raw>>(-shift))&1)));
  end
  case(iter)
   5'd0:atan_v=34'sd843314857;
   5'd1:atan_v=34'sd497837829;
   5'd2:atan_v=34'sd263043837;
   5'd3:atan_v=34'sd133525159;
   5'd4:atan_v=34'sd67021687;
   5'd5:atan_v=34'sd33543516;
   5'd6:atan_v=34'sd16775851;
   5'd7:atan_v=34'sd8388437;
   5'd8:atan_v=34'sd4194283;
   5'd9:atan_v=34'sd2097149;
   5'd10:atan_v=34'sd1048576;
   5'd11:atan_v=34'sd524288;
   5'd12:atan_v=34'sd262144;
   5'd13:atan_v=34'sd131072;
   5'd14:atan_v=34'sd65536;
   5'd15:atan_v=34'sd32768;
   5'd16:atan_v=34'sd16384;
   5'd17:atan_v=34'sd8192;
   5'd18:atan_v=34'sd4096;
   5'd19:atan_v=34'sd2048;
   5'd20:atan_v=34'sd1024;
   5'd21:atan_v=34'sd512;
   5'd22:atan_v=34'sd256;
   5'd23:atan_v=34'sd128;
   default:atan_v=0;
  endcase
  folded=$signed(angle);
  if(angle>64'd3373259426)folded=$signed(angle)-64'sd6746518852;
  if(z>=0)begin nx=x-(y>>>iter);ny=y+(x>>>iter);nz=z-atan_v;end
  else begin nx=x+(y>>>iter);ny=y-(x>>>iter);nz=z+atan_v;end
 end
 always @(posedge clk)begin
  if(!rst_n)begin state<=0;busy<=0;done<=0;end
  else begin
   done<=0;
   case(state)
    0:if(start)begin busy<=1;angle<=raw;reduce<=15;state<=1;end
    1:begin
     if(angle>=(64'd6746518852<<reduce))angle<=angle-(64'd6746518852<<reduce);
     if(reduce==0)state<=2;else reduce<=reduce-1'b1;
    end
    2:begin
     y<=0;iter<=0;state<=3;
     if(folded>64'sd1686629713)begin x<=-34'sd652032874;z<=folded-64'sd3373259426;end
     else if(folded< -64'sd1686629713)begin x<=-34'sd652032874;z<=folded+64'sd3373259426;end
     else begin x<=34'sd652032874;z<=folded;end
    end
    3:begin x<=nx;y<=ny;z<=nz;if(iter==23)state<=4;else iter<=iter+1'b1;end
    4:begin
     sine<=m02_fixed_float({{30{y[33]}},y},30);
     cosine<=m02_fixed_float({{30{x[33]}},x},30);
     busy<=0;done<=1;state<=0;
    end
    default:state<=0;
   endcase
  end
 end
endmodule

// Pure Verilog-2001. A reads, B writes; default selects real hard macros.
module skegs_sram #(parameter WIDTH=32, DEPTH=512, AW=9, PW=32, PD=512, PA=9)(
 input clk,re,input [AW-1:0] ra,output [WIDTH-1:0] q,
 input we,input [AW-1:0] wa,input [WIDTH-1:0] d);
 localparam NB=(DEPTH+PD-1)/PD, NS=(WIDTH+PW-1)/PW;
 function integer clog2;
 input integer n;integer v;begin v=n-1;clog2=0;while(v>0)begin clog2=clog2+1;v=v>>1;end if(clog2==0)clog2=1;end
 endfunction
 localparam BW=clog2(NB), SW=NS*PW;
 reg [BW-1:0] selected;
 wire [SW-1:0] padded_d={{(SW-WIDTH){1'b0}},d};
 wire [PA-1:0] read_row=ra,write_row=wa;
 wire [NB*SW-1:0] returns;
 always @(posedge clk) if(re&&ra<DEPTH) selected<=ra/PD;
 assign q=returns[selected*SW+:WIDTH];
 genvar b,s;
 generate for(b=0;b<NB;b=b+1)begin:banks
  for(s=0;s<NS;s=s+1)begin:slices
   wire [PW-1:0] unused_qb;
   wire ren=re&&(ra<DEPTH)&&(ra/PD==b), wen=we&&(wa<DEPTH)&&(wa/PD==b);
`ifdef SKEGS_SRAM_BEHAVIORAL
   skegs_sram_model #(.W(PW),.D(PD),.A(PA)) mem(
    .clk(clk),.re(ren),.ra(read_row),.q(returns[b*SW+s*PW+:PW]),
    .we(wen),.wa(write_row),.d(padded_d[s*PW+:PW]));
`else
   if(PD==128&&PW==64)begin:macro128
    TSDN28HPCPUHDB128X64M4MWA mem(.CLK(clk),.AA(read_row),.DA(64'b0),
     .QA(returns[b*SW+s*PW+:PW]),.CEBA(!ren),.WEBA(1'b1),.BWEBA({64{1'b1}}),
     .AB(write_row),.DB(padded_d[s*PW+:PW]),.QB(unused_qb),.CEBB(!wen),.WEBB(1'b0),
     .BWEBB(64'b0),.RTSEL(2'b00),.WTSEL(2'b00),.PTSEL(2'b00),.AWT(1'b0));
   end else begin:macro512
    TSDN28HPCPUHDB512X32M4MWA mem(.CLK(clk),.AA(read_row),.DA(32'b0),
     .QA(returns[b*SW+s*PW+:PW]),.CEBA(!ren),.WEBA(1'b1),.BWEBA({32{1'b1}}),
     .AB(write_row),.DB(padded_d[s*PW+:PW]),.QB(unused_qb),.CEBB(!wen),.WEBB(1'b0),
     .BWEBB(32'b0),.RTSEL(2'b00),.WTSEL(2'b00),.PTSEL(2'b00),.AWT(1'b0));
   end
`endif
  end
 end endgenerate
endmodule

// BWEBB is active-low per bit. An unwritten bit retains its prior value.
module skegs_sram_masked #(parameter WIDTH=32, DEPTH=512, AW=9, PW=32, PD=512, PA=9)(
 input clk,re,input [AW-1:0] ra,output [WIDTH-1:0] q,
 input we,input [AW-1:0] wa,input [WIDTH-1:0] d,wmask);
 localparam NB=(DEPTH+PD-1)/PD, NS=(WIDTH+PW-1)/PW;
 function integer clog2;
 input integer n;integer v;begin v=n-1;clog2=0;while(v>0)begin clog2=clog2+1;v=v>>1;end if(clog2==0)clog2=1;end
 endfunction
 localparam BW=clog2(NB), SW=NS*PW;
 reg [BW-1:0] selected;
 wire [SW-1:0] padded_d={{(SW-WIDTH){1'b0}},d};
 wire [SW-1:0] padded_mask={{(SW-WIDTH){1'b0}},wmask};
 wire [PA-1:0] read_row=ra,write_row=wa;
 wire [NB*SW-1:0] returns;
 always @(posedge clk) if(re&&ra<DEPTH) selected<=ra/PD;
 assign q=returns[selected*SW+:WIDTH];
 genvar b,s;
 generate for(b=0;b<NB;b=b+1)begin:banks
  for(s=0;s<NS;s=s+1)begin:slices
   wire [PW-1:0] unused_qb;
   wire ren=re&&(ra<DEPTH)&&(ra/PD==b), wen=we&&(wa<DEPTH)&&(wa/PD==b);
`ifdef SKEGS_SRAM_BEHAVIORAL
   skegs_sram_masked_model #(.W(PW),.D(PD),.A(PA)) mem(
    .clk(clk),.re(ren),.ra(read_row),.q(returns[b*SW+s*PW+:PW]),
    .we(wen),.wa(write_row),.d(padded_d[s*PW+:PW]),.wmask(padded_mask[s*PW+:PW]));
`else
   if(PD==128&&PW==64)begin:macro128
    TSDN28HPCPUHDB128X64M4MWA mem(.CLK(clk),.AA(read_row),.DA(64'b0),
     .QA(returns[b*SW+s*PW+:PW]),.CEBA(!ren),.WEBA(1'b1),.BWEBA({64{1'b1}}),
     .AB(write_row),.DB(padded_d[s*PW+:PW]),.QB(unused_qb),.CEBB(!wen),.WEBB(1'b0),
     .BWEBB(~padded_mask[s*PW+:PW]),.RTSEL(2'b00),.WTSEL(2'b00),.PTSEL(2'b00),.AWT(1'b0));
   end else begin:macro512
    TSDN28HPCPUHDB512X32M4MWA mem(.CLK(clk),.AA(read_row),.DA(32'b0),
     .QA(returns[b*SW+s*PW+:PW]),.CEBA(!ren),.WEBA(1'b1),.BWEBA({32{1'b1}}),
     .AB(write_row),.DB(padded_d[s*PW+:PW]),.QB(unused_qb),.CEBB(!wen),.WEBB(1'b0),
     .BWEBB(~padded_mask[s*PW+:PW]),.RTSEL(2'b00),.WTSEL(2'b00),.PTSEL(2'b00),.AWT(1'b0));
   end
`endif
  end
 end endgenerate
endmodule

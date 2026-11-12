// Fixed V7 T3_Q500 production module; see external release documentation.
module m05_transport(input wire clk,rst_n,flush,abort_write,
 input wire r_valid,output wire r_ready,input wire [255:0] r_request,
 output reg r_data_valid,output wire [127:0] r_data,output reg [31:0] r_offset,output reg r_last,r_done,r_error,
 output reg [7:0] r_status,
 input wire w_valid,output wire w_ready,input wire [255:0] w_request,input wire [31:0] w_bits,
 input wire wd_valid,input wire [127:0] wd_data,output wire [31:0] wd_offset,output wire wd_take,
 output reg w_done,w_error,output reg [7:0] w_status,
 output reg i0501_valid,input wire i0501_ready,output reg [255:0] i0501_payload,
 input wire i0105_valid,output wire i0105_ready,input wire [321:0] i0105_payload,
 input wire i0105e_valid,output wire i0105e_ready,input wire [231:0] i0105e_payload,
 output reg i0510a_valid,input wire i0510a_ready,output reg [255:0] i0510a_payload,
 output reg i0510w_valid,input wire i0510w_ready,output reg [321:0] i0510w_payload,
 input wire i1005e_valid,output wire i1005e_ready,input wire [231:0] i1005e_payload,
 output wire idle,output reg [31:0] read_bytes,write_bytes,read_transactions,write_transactions);
 reg [2:0] rs,ws;reg [255:0] rr,wr;
 reg [31:0] received,replay,total_bits,woff;reg end_seen,event_seen,read_bad,read_cancel,write_cancel;
 reg [7:0] bad_status;reg [8:0] nb;reg [31:0] remain;integer k;
 wire [7:0] rn=i0105_payload[183:176];
 // Events have no txn: correlate identity, object AND address with the sole active read.
 wire event_match=i0105e_payload[95:0]==rr[95:0]&&i0105e_payload[127:96]=={16'b0,rr[151:136]}&&i0105e_payload[231:168]==rr[215:152];
 wire ack_match=i1005e_payload[95:0]==wr[95:0]&&i1005e_payload[127:96]=={16'b0,wr[151:136]}&&i1005e_payload[231:168]==wr[215:152];
 wire drain_failed=rs==0&&read_bad&&event_seen&&i0105_valid&&i0105_payload[95:0]==rr[95:0];
 assign r_ready=rs==0&&!flush&&!drain_failed;assign w_ready=ws==0&&!flush;
 assign i0105_ready=rs==2||(flush&&rs==0)||drain_failed;assign i0105e_ready=1;
 assign i1005e_ready=1;assign wd_offset=woff;
 assign wd_take=i0510w_valid&&i0510w_ready&&i0510w_payload[193:186]==0;
 assign idle=rs==0&&ws==0&&!i0501_valid&&!i0510a_valid&&!i0510w_valid;
 // Receive and replay are mutually exclusive. SRAM QA replaces the old output register.
 skegs_sram #(.WIDTH(128),.DEPTH(256),.AW(8),.PW(64),.PD(128),.PA(7)) replay_mem(
  .clk(clk),.re(rst_n&&rs==4&&!read_cancel&&!flush),.ra(replay[14:7]),.q(r_data),
  .we(rst_n&&rs==2&&i0105_valid&&i0105_ready&&received<32768),.wa(received[14:7]),.d(i0105_payload[321:194]));
 always @*begin remain=total_bits-woff;nb=remain>=128?128:remain[8:0];end
 always @(posedge clk)begin
  if(!rst_n)begin
   rs<=0;ws<=0;i0501_valid<=0;i0510a_valid<=0;i0510w_valid<=0;
   r_data_valid<=0;r_last<=0;r_done<=0;r_error<=0;w_done<=0;w_error<=0;
   read_bytes<=0;write_bytes<=0;read_transactions<=0;write_transactions<=0;
   read_bad<=0;event_seen<=0;end_seen<=0;read_cancel<=0;write_cancel<=0;
  end else begin
   r_data_valid<=0;r_last<=0;r_done<=0;r_error<=0;w_done<=0;w_error<=0;
   if(flush)begin read_cancel<=1;write_cancel<=1;end
   if(abort_write)write_cancel<=1;
   if(r_valid&&r_ready)begin
    rr<=r_request;i0501_payload<=r_request;i0501_valid<=1;rs<=1;
    received<=0;replay<=0;end_seen<=0;event_seen<=0;read_bad<=0;read_cancel<=0;bad_status<=0;
   end
   if(i0501_valid&&i0501_ready)begin
    i0501_valid<=0;rs<=2;read_transactions<=read_transactions+1;
    read_bytes<=read_bytes+rr[247:216];
    if(rr[247:216]>4096||rr[215:152]+rr[247:216]<rr[215:152])begin read_bad<=1;bad_status<=1;end
   end
   if(i0105_valid&&i0105_ready&&rs==2)begin
    received<=received+rn;
    if(i0105_payload[185])end_seen<=1;
    if(i0105_payload[127:0]!=rr[127:0]||i0105_payload[143:128]!=rr[151:136]||i0105_payload[175:144]!=received||
       i0105_payload[184]!=(received==0)||rn>128||received+rn>rr[247:216]*8||
       (rn!=128&&!i0105_payload[185])||(i0105_payload[185]&&received+rn!=rr[247:216]*8)||
       (i0105_payload[321:194]>>rn)!=0)begin read_bad<=1;bad_status<=2;end
    if(i0105_payload[193:186]!=0)begin read_bad<=1;bad_status<=i0105_payload[193:186];end
   end
   if(i0105e_valid&&rs!=0&&rs!=4&&event_match)begin
     event_seen<=1;
     if(i0105e_payload[135:128]!=0)begin read_bad<=1;bad_status<=i0105e_payload[135:128];end_seen<=1;end
     if(i0105e_payload[167:136]!=rr[247:216]||i0105e_payload[231:168]!=rr[215:152])begin read_bad<=1;bad_status<=2;end
   end
   if(rs==2&&end_seen&&event_seen)rs<=3;
   if(rs==3)begin
    if(read_bad||read_cancel||flush)begin r_done<=1;r_error<=read_bad;r_status<=bad_status;rs<=0;end
    else begin replay<=0;rs<=4;end
   end
   if(rs==4)begin
    if(read_cancel||flush)begin r_done<=1;rs<=0;end
    else begin
     r_data_valid<=1;r_offset<=replay;
     r_last<=replay+128>=received;replay<=replay+128;
     if(replay+128>=received)begin r_done<=1;rs<=0;end
    end
   end
   if(w_valid&&w_ready)begin
    wr<=w_request;i0510a_payload<=w_request;i0510a_valid<=1;
    total_bits<=w_bits;woff<=0;ws<=1;write_cancel<=0;
   end
   if(i0510a_valid&&i0510a_ready)begin
    i0510a_valid<=0;ws<=2;write_transactions<=write_transactions+1;
   end
   if(ws==2&&!i0510w_valid&&(wd_valid||write_cancel||flush))begin
    i0510w_valid<=1;i0510w_payload<=0;
    i0510w_payload[127:0]<=wr[127:0];i0510w_payload[143:128]<=wr[151:136];
    i0510w_payload[175:144]<=woff;i0510w_payload[184]<=woff==0;
    if(write_cancel||flush)begin i0510w_payload[185]<=1;i0510w_payload[193:186]<=6;end
    else begin
     i0510w_payload[183:176]<=nb[7:0];i0510w_payload[185]<=woff+nb>=total_bits;
     i0510w_payload[321:194]<=wd_data&((128'hffffffffffffffffffffffffffffffff)>>(128-nb));
    end
   end
   if(i0510w_valid&&i0510w_ready)begin
    i0510w_valid<=0;woff<=woff+i0510w_payload[183:176];
    write_bytes<=write_bytes+((i0510w_payload[183:176]+7)>>3);
    if(i0510w_payload[185])ws<=3;
   end
   if(i1005e_valid&&ws!=0&&ack_match)begin
    // A legal endpoint may acknowledge on the terminal data handshake edge.
    if(ack_match&&(ws==3||(ws==2&&i0510w_valid&&i0510w_ready&&i0510w_payload[185])))begin
     w_done<=1;w_error<=!write_cancel&&(i1005e_payload[135:128]!=0||i1005e_payload[231:168]!=wr[215:152]||i1005e_payload[167:136]!=(total_bits+7)/8);
     w_status<=i1005e_payload[135:128]!=0?i1005e_payload[135:128]:8'd2;ws<=0;
    end else begin w_error<=1;w_status<=2;end
   end
  end
 end
endmodule

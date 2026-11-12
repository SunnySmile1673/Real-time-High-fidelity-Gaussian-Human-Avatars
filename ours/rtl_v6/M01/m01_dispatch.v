// Fixed V7 T3_Q500 production module; see external release documentation.
module m01_dispatch #(parameter M04_MODEL_OBJECTS_ENABLE=0, parameter M05_MODEL_OBJECTS_ENABLE=0) (

 input wire clk,rst_n,flush_valid,input wire [31:0] flush_epoch,output reg flush_ack,

 input wire i1001_valid,output wire i1001_ready,input wire [320:0] i1001_payload,

 output wire i0103_valid,input wire i0103_ready,output wire [320:0] i0103_payload,

 input wire i0301_valid,output wire i0301_ready,input wire [409:0] i0301_payload,

 input wire i0401_valid,output wire i0401_ready,input wire [255:0] i0401_payload,

 input wire i0501_valid,output wire i0501_ready,input wire [255:0] i0501_payload,

 input wire i0701_valid,output wire i0701_ready,input wire [255:0] i0701_payload,

 output wire i0110_valid,input wire i0110_ready,output wire [255:0] i0110_payload,

 input wire i1001d_valid,output wire i1001d_ready,input wire [321:0] i1001d_payload,

 output wire i0104_valid,input wire i0104_ready,output wire [321:0] i0104_payload,

 output wire i0105_valid,input wire i0105_ready,output wire [321:0] i0105_payload,

 output wire i0107_valid,input wire i0107_ready,output wire [321:0] i0107_payload,

 input wire i1001e_valid,output wire i1001e_ready,input wire [231:0] i1001e_payload,

 output wire i0104e_valid,input wire i0104e_ready,output wire [231:0] i0104e_payload,

 output wire i0105e_valid,input wire i0105e_ready,output wire [231:0] i0105e_payload,

 output wire i0107e_valid,input wire i0107e_ready,output wire [231:0] i0107e_payload,

 output reg [31:0] protocol_errors,

 output reg [31:0] completed_m04,completed_m05,completed_m07

);

 reg flushing; wire stop=flushing||flush_valid;wire drained;

 wire clear_all=flushing&&drained;

 wire dv,dr,dx_ready; wire [320:0] dp;

 m01_fifo #(.W(321),.DEPTH(8)) descq(.clk(clk),.rst_n(rst_n),.clear(stop),.in_valid(i1001_valid&&!stop),.in_ready(dr),.in_data(i1001_payload),.out_valid(dv),.out_ready(dx_ready),.out_data(dp),.level());

 // Two boundary registers also guarantee descriptor independence from permissions.



 m01_fifo #(.W(321),.DEPTH(2)) desc_boundary(.clk(clk),.rst_n(rst_n),.clear(stop),.in_valid(dv),.in_ready(dx_ready),.in_data(dp),.out_valid(i0103_valid),.out_ready(i0103_ready),.out_data(i0103_payload),.level());

 assign i1001_ready=dr&&!stop;



 wire [2:0] rqv,rqr,rqin; wire [255:0] rq[0:2];

 assign {i0701_ready,i0501_ready,i0401_ready}=rqin&{3{!stop}};

 m01_fifo #(.W(256)) q4(.clk(clk),.rst_n(rst_n),.clear(stop),.in_valid(i0401_valid&&!stop),.in_ready(rqin[0]),.in_data(i0401_payload),.out_valid(rqv[0]),.out_ready(rqr[0]),.out_data(rq[0]),.level());

 m01_fifo #(.W(256)) q5(.clk(clk),.rst_n(rst_n),.clear(stop),.in_valid(i0501_valid&&!stop),.in_ready(rqin[1]),.in_data(i0501_payload),.out_valid(rqv[1]),.out_ready(rqr[1]),.out_data(rq[1]),.level());

 m01_fifo #(.W(256)) q7(.clk(clk),.rst_n(rst_n),.clear(stop),.in_valid(i0701_valid&&!stop),.in_ready(rqin[2]),.in_data(i0701_payload),.out_valid(rqv[2]),.out_ready(rqr[2]),.out_data(rq[2]),.level());

 reg [7:0] permit_busy;
 reg [7:0] permit_pre,permit_render;

 reg [31:0] pe[0:7],pl[0:7],pt[0:7]; reg [7:0] pm[0:7],po[0:7];

 integer pc,pfree,pfound,j;

 integer k2;

 always @* begin

  pfree=-1;pfound=-1;

  for(k2=0;k2<8;k2=k2+1) begin

   if(!permit_busy[k2]) pfree=k2;

   if(permit_busy[k2]&&pe[k2]==i0301_payload[175:144]&&pl[k2]==i0301_payload[79:48]&&pt[k2]==i0301_payload[207:176]) pfound=k2;

  end

  pc=pfound>=0?pfound:pfree;

 end

 assign i0301_ready=!stop&&pc>=0;

 reg [7:0] busy,issued,terminal,delivered,mem_done;

 reg [31:0] te[0:7],tl[0:7],tt[0:7],orig_txn[0:7],wire_txn[0:7];

 reg [15:0] obj[0:7]; reg [1:0] dst[0:7];

 reg [31:0] expected_bytes[0:7],received_bits[0:7]; reg [63:0] base[0:7];

 reg [7:0] status[0:7]; reg [31:0] next_txn;

 reg [1:0] rr,sel; integer free_slot,chosen; reg [2:0] eligible,bad_req,long_req;

 reg [255:0] issue_payload; reg issue_valid; reg [2:0] issue_slot;

 assign i0110_valid=issue_valid&&!stop;

 assign i0110_payload=issue_payload;

 integer k4,n4,p4;

 always @* begin

  eligible=0;bad_req=0;long_req=0;free_slot=-1;chosen=-1;sel=0;

  for(k4=0;k4<8;k4=k4+1) if(!busy[k4]) free_slot=k4;

  for(p4=0;p4<3;p4=p4+1) begin

   for(k4=0;k4<8;k4=k4+1)

    if(permit_busy[k4]&&pe[k4]==rq[p4][31:0]&&pl[k4]==rq[p4][63:32]&&pt[k4]==rq[p4][95:64]&&

       ((permit_pre[k4]&&p4!=2)||(permit_render[k4]&&
        !(p4==0&&(rq[p4][151:136]==1||rq[p4][151:136]==16'h0401))&&
        !(p4==1&&(rq[p4][151:136]==3||rq[p4][151:136]==16'h0501))))) eligible[p4]=1;

   // Events lack txn: serialize identical object identity until M10 completion.

   for(k4=0;k4<8;k4=k4+1)

    if(busy[k4]&&te[k4]==rq[p4][31:0]&&tl[k4]==rq[p4][63:32]&&tt[k4]==rq[p4][95:64]&&obj[k4]==rq[p4][151:136]) eligible[p4]=0;

   // Optional M04 model atlas extension, authorized 2026-10-27. Other clients
   // and all unknown object IDs retain the original rejection behavior.
   bad_req[p4]=rq[p4][135:128]!=0||
    !((rq[p4][151:136]>=1&&rq[p4][151:136]<=15)||
      (M04_MODEL_OBJECTS_ENABLE!=0&&p4==0&&rq[p4][151:136]>=16'h0400&&rq[p4][151:136]<=16'h0402)||
      (M05_MODEL_OBJECTS_ENABLE!=0&&p4==1&&rq[p4][151:136]>=16'h0500&&rq[p4][151:136]<=16'h0501))||

    rq[p4][255:248]!=(p4==0?4:p4==1?5:7);

   long_req[p4]=rq[p4][247:216]>32'h1fffffff||next_txn==32'hffffffff;

  end

  case(rr)

   0:if(rqv[0]&&eligible[0])chosen=0;else if(rqv[1]&&eligible[1])chosen=1;else if(rqv[2]&&eligible[2])chosen=2;

   1:if(rqv[1]&&eligible[1])chosen=1;else if(rqv[2]&&eligible[2])chosen=2;else if(rqv[0]&&eligible[0])chosen=0;

   2:if(rqv[2]&&eligible[2])chosen=2;else if(rqv[0]&&eligible[0])chosen=0;else if(rqv[1]&&eligible[1])chosen=1;

   default:;

  endcase

  if(chosen>=0)sel=chosen;

 end

 assign rqr[0]=!stop&&!issue_valid&&free_slot>=0&&chosen==0;

 assign rqr[1]=!stop&&!issue_valid&&free_slot>=0&&chosen==1;

 assign rqr[2]=!stop&&!issue_valid&&free_slot>=0&&chosen==2;



 // The input boundary is two entries; each destination retains sixteen beats.

 wire inv,inr;wire [321:0] inp;

 m01_fifo #(.W(322),.DEPTH(2)) ingress(.clk(clk),.rst_n(rst_n),.clear(clear_all),.in_valid(i1001d_valid),.in_ready(i1001d_ready),.in_data(i1001d_payload),.out_valid(inv),.out_ready(inr),.out_data(inp),.level());

 integer hit;reg [321:0] routed;

 integer k6;

 always @* begin

  hit=-1;routed=inp;

  for(k6=0;k6<8;k6=k6+1)

   if(busy[k6]&&issued[k6]&&wire_txn[k6]==inp[127:96]&&te[k6]==inp[31:0]&&tl[k6]==inp[63:32]&&tt[k6]==inp[95:64]) hit=k6;

  if(hit>=0)routed[127:96]=orig_txn[hit];

 end

 wire [2:0] outr,outv,outpop;wire [321:0] outp[0:2];

 wire [2:0] outpush;

 // A registered route boundary separates the associative tag lookup from the

 // destination FIFO decode and write enables. The bus remains II=1.

 wire routev,router,route_accept;wire[323:0]route_data;

 wire[1:0]route_dst=route_data[323:322];

 m01_fifo #(.W(324),.DEPTH(2)) route_boundary(.clk(clk),.rst_n(rst_n),.clear(stop),

  .in_valid(inv&&hit>=0&&!stop),.in_ready(route_accept),.in_data({dst[hit],routed}),

  .out_valid(routev),.out_ready(router),.out_data(route_data),.level());

 assign outpush[0]=routev&&!stop&&route_dst==0;

 assign outpush[1]=routev&&!stop&&route_dst==1;

 assign outpush[2]=routev&&!stop&&route_dst==2;

 assign inr=(hit<0||stop)?1'b1:route_accept;

 assign router=stop?1'b1:outr[route_dst];

 m01_fifo #(.W(322),.DEPTH(16)) out4(.clk(clk),.rst_n(rst_n),.clear(stop),.in_valid(outpush[0]),.in_ready(outr[0]),.in_data(route_data[321:0]),.out_valid(outv[0]),.out_ready(outpop[0]),.out_data(outp[0]),.level());

 m01_fifo #(.W(322),.DEPTH(16)) out5(.clk(clk),.rst_n(rst_n),.clear(stop),.in_valid(outpush[1]),.in_ready(outr[1]),.in_data(route_data[321:0]),.out_valid(outv[1]),.out_ready(outpop[1]),.out_data(outp[1]),.level());

 m01_fifo #(.W(322),.DEPTH(16)) out7(.clk(clk),.rst_n(rst_n),.clear(stop),.in_valid(outpush[2]),.in_ready(outr[2]),.in_data(route_data[321:0]),.out_valid(outv[2]),.out_ready(outpop[2]),.out_data(outp[2]),.level());

 assign {i0107_valid,i0105_valid,i0104_valid}=outv&{3{!stop}};

 assign i0104_payload=outp[0];assign i0105_payload=outp[1];assign i0107_payload=outp[2];

 // Completion is generated only after both consumer delivery and M10 completion.

 wire [2:0] evr,evv,evpop;wire [231:0] evp[0:2];

 reg [2:0] evpush;reg [231:0] evdata[0:2];reg [7:0] complete;

 assign outpop[0]=i0104_ready;

 assign outpop[1]=i0105_ready;

 assign outpop[2]=i0107_ready;

 m01_fifo #(.W(232)) ev4(.clk(clk),.rst_n(rst_n),.clear(stop),.in_valid(evpush[0]),.in_ready(evr[0]),.in_data(evdata[0]),.out_valid(evv[0]),.out_ready(i0104e_ready),.out_data(evp[0]),.level());

 m01_fifo #(.W(232)) ev5(.clk(clk),.rst_n(rst_n),.clear(stop),.in_valid(evpush[1]),.in_ready(evr[1]),.in_data(evdata[1]),.out_valid(evv[1]),.out_ready(i0105e_ready),.out_data(evp[1]),.level());

 m01_fifo #(.W(232)) ev7(.clk(clk),.rst_n(rst_n),.clear(stop),.in_valid(evpush[2]),.in_ready(evr[2]),.in_data(evdata[2]),.out_valid(evv[2]),.out_ready(i0107e_ready),.out_data(evp[2]),.level());

 assign {i0107e_valid,i0105e_valid,i0104e_valid}=evv&{3{!stop}};

 assign i0104e_payload=evp[0];assign i0105e_payload=evp[1];assign i0107e_payload=evp[2];

 assign i1001e_ready=1'b1;

 assign drained=(busy==0)&&!inv&&!routev;

 integer k8,p8;

 always @* begin

  evpush=0;complete=0;

  for(p8=0;p8<3;p8=p8+1)begin

   evdata[p8]=0;

   for(k8=7;k8>=0;k8=k8-1)begin

    if(busy[k8]&&issued[k8]&&terminal[k8]&&delivered[k8]&&mem_done[k8]&&dst[k8]==p8&&!stop&&evr[p8]&&!evpush[p8])begin

     evpush[p8]=1;complete[k8]=1;

     evdata[p8]={base[k8],expected_bytes[k8],status[k8],16'b0,obj[k8],tt[k8],tl[k8],te[k8]};

    end

   end

  end

 end

 integer k10,p10;

 always @(posedge clk)begin

  if(!rst_n)begin

   flushing<=0;flush_ack<=0;permit_busy<=0;permit_pre<=0;permit_render<=0;busy<=0;issued<=0;terminal<=0;delivered<=0;mem_done<=0;

   issue_valid<=0;rr<=0;next_txn<=0;protocol_errors<=0;completed_m04<=0;completed_m05<=0;completed_m07<=0;

  end else begin

   flush_ack<=0;

   if(flush_valid&&!flushing)begin

    flushing<=1;permit_busy<=0;permit_pre<=0;permit_render<=0;

    if(issue_valid&&!issued[issue_slot])busy[issue_slot]<=0;

    issue_valid<=0;

   end

   if(clear_all)begin flushing<=0;flush_ack<=1;end

   if(i0301_valid&&i0301_ready)begin

    permit_busy[pc]<=i0301_payload[7:0]!=9;
    if(i0301_payload[7:0]==9)begin permit_pre[pc]<=0;permit_render[pc]<=0;end
    else if(i0301_payload[7:0]==0||i0301_payload[7:0]==1||i0301_payload[7:0]==2)begin
     permit_pre[pc]<=i0301_payload[7:0]==0;permit_render[pc]<=0;
    end else if(i0301_payload[7:0]==3||i0301_payload[7:0]==5)begin
     permit_render[pc]<=1;if(pfound<0)permit_pre[pc]<=0;
    end

    pe[pc]<=i0301_payload[175:144];pl[pc]<=i0301_payload[79:48];pt[pc]<=i0301_payload[207:176];

    pm[pc]<=i0301_payload[15:8];po[pc]<=i0301_payload[7:0];

   end

   if(|rqr)begin

    busy[free_slot]<=1;issued[free_slot]<=0;terminal[free_slot]<=0;delivered[free_slot]<=0;mem_done[free_slot]<=0;

    te[free_slot]<=rq[sel][31:0];tl[free_slot]<=rq[sel][63:32];tt[free_slot]<=rq[sel][95:64];

    orig_txn[free_slot]<=rq[sel][127:96];wire_txn[free_slot]<=next_txn;obj[free_slot]<=rq[sel][151:136];dst[free_slot]<=sel;

    base[free_slot]<=rq[sel][215:152];expected_bytes[free_slot]<=rq[sel][247:216];received_bits[free_slot]<=0;status[free_slot]<=0;

    issue_payload<=rq[sel];issue_payload[127:96]<=next_txn;issue_payload[255:248]<=sel==0?8'd4:sel==1?8'd5:8'd7;

    issue_slot<=free_slot;issue_valid<=1;next_txn<=next_txn+1'b1;rr<=sel==2?0:sel+1'b1;

    if(bad_req[sel]||long_req[sel])begin

     issue_valid<=0;issued[free_slot]<=1;terminal[free_slot]<=1;delivered[free_slot]<=1;mem_done[free_slot]<=1;

     status[free_slot]<=long_req[sel]?7:2;next_txn<=next_txn;

    end

   end

   if(i0110_valid&&i0110_ready)begin issued[issue_slot]<=1;issue_valid<=0;end

   if(inv&&inr)begin

    if(hit<0)protocol_errors<=protocol_errors+1'b1;

    else begin

     if(inp[175:144]!=received_bits[hit]||inp[183:176]>128||inp[143:128]!=obj[hit]||inp[184]!=(received_bits[hit]==0))begin

      protocol_errors<=protocol_errors+1'b1;status[hit]<=2;

     end

     received_bits[hit]<=received_bits[hit]+inp[183:176];

     if(inp[193:186]!=0)status[hit]<=inp[193:186];

     if(inp[185])begin

      terminal[hit]<=1;

      // Flush still owns the read until the M10 terminal event arrives.

      if(({3'b0,received_bits[hit]}+inp[183:176]+7)>>3!=expected_bytes[hit])status[hit]<=2;

     end

    end

   end

   for(p10=0;p10<3;p10=p10+1)begin

    if(outv[p10]&&outpop[p10]&&!stop&&outp[p10][185])

     for(k10=0;k10<8;k10=k10+1)

      if(busy[k10]&&dst[k10]==p10&&orig_txn[k10]==outp[p10][127:96]&&te[k10]==outp[p10][31:0]&&tl[k10]==outp[p10][63:32]&&tt[k10]==outp[p10][95:64])delivered[k10]<=1;

   end

   if(i1001e_valid)begin

    for(k10=0;k10<8;k10=k10+1)

     if(busy[k10]&&issued[k10]&&!mem_done[k10]&&base[k10]==i1001e_payload[231:168]&&te[k10]==i1001e_payload[31:0]&&tl[k10]==i1001e_payload[63:32]&&tt[k10]==i1001e_payload[95:64]&&{16'b0,obj[k10]}==i1001e_payload[127:96])begin

      mem_done[k10]<=1;

      if(i1001e_payload[135:128]!=0)begin status[k10]<=i1001e_payload[135:128];terminal[k10]<=1;delivered[k10]<=1;end

      if(stop&&(terminal[k10]||i1001e_payload[135:128]!=0))busy[k10]<=0;

     end

   end

   if(stop)for(k10=0;k10<8;k10=k10+1)if(busy[k10]&&terminal[k10]&&mem_done[k10])busy[k10]<=0;

   for(k10=0;k10<8;k10=k10+1)if(complete[k10])busy[k10]<=0;

   if(evpush[0])completed_m04<=completed_m04+1'b1;

   if(evpush[1])completed_m05<=completed_m05+1'b1;

   if(evpush[2])completed_m07<=completed_m07+1'b1;

  end

 end

endmodule

// Fixed V7 T3_Q500 production module; see external release documentation.
module m08_memory(
 input clk,input rst_n,input stop,input read_pending,input [31:0] epoch,local_id,task_id,
 input [16:0] c_valid,output reg [16:0] c_ready,input [16:0] c_write,
 input [1087:0] c_addr,input [543:0] c_bytes,input [271:0] c_object,
 output reg [16:0] c_rvalid,input [16:0] c_rready,output [127:0] c_rdata,
 input [16:0] c_wvalid,output reg [16:0] c_wready,input [2175:0] c_wdata,
 output reg [16:0] c_done,output reg [7:0] c_status,output idle,
 output i0810r_valid,input i0810r_ready,output [255:0] i0810r_payload,
 input i1008d_valid,output i1008d_ready,input [321:0] i1008d_payload,
 output i0810a_valid,input i0810a_ready,output [255:0] i0810a_payload,
 output i0810w_valid,input i0810w_ready,output [321:0] i0810w_payload,
 input i1008e_valid,output i1008e_ready,input [231:0] i1008e_payload,
 output reg [63:0] read_bytes,write_bytes,output reg [31:0] transactions);
 localparam [2:0] FREE=0,RREQ=1,READING=2,WREQ=3,WRITING=4,ACK=5,FINISH=6,DRAIN=7;
 reg [2:0] state[0:16];reg [255:0] request[0:16];
 reg [16:0] data_end,event_end;
 reg conflict;
 reg [31:0] pos[0:16],remaining[0:16];reg [7:0] failure[0:16];
 reg [31:0] txn;reg [4:0] rr,rr_r,rr_a,rr_w,rr_done;
 reg r_hold,a_hold,w_hold;reg [4:0] r_owner,a_owner;
 reg [321:0] w_payload;
 integer x;
 integer k,n,pick,rpick,apick,wpick,dpick,rmatch,amatch,ematch;
 reg [4:0] nread,nwrite,active;
 reg [16:0] admit_mask,read_mask,addr_mask,write_mask,done_mask;
 reg [7:0] rbits,wbits;reg rbad;
 // Fixed-index request decode followed by a 17-bit masked priority encoder.
 // Avoid 17 copies of a dynamically indexed 17-client selector per arbiter.
 function [4:0] select_rr;
  input [16:0] mask;input [4:0] start;
  reg [16:0] eligible;integer b;
  begin
   eligible=mask&(17'h1ffff<<start);if(eligible==0)eligible=mask;
   select_rr=5'd31;
   for(b=16;b>=0;b=b-1)if(eligible[b])select_rr=b[4:0];
  end
 endfunction
 assign idle=active==0&&!r_hold&&!a_hold&&!w_hold;
 assign i0810r_valid=r_hold;assign i0810r_payload=request[r_owner];
 assign i0810a_valid=a_hold;assign i0810a_payload=request[a_owner];
 assign i0810w_valid=w_hold;assign i0810w_payload=w_payload;
 assign i1008d_ready=rmatch<0?1'b1:((state[rmatch]==DRAIN||stop)?1'b1:c_rready[rmatch]);
 assign i1008e_ready=1'b1;
 assign c_rdata=i1008d_payload[321:194];
 always @*begin
  nread=0;nwrite=0;active=0;pick=-1;rpick=-1;apick=-1;wpick=-1;dpick=-1;rmatch=-1;amatch=-1;ematch=-1;conflict=0;
  c_ready=0;c_rvalid=0;c_wready=0;rbits=0;wbits=0;rbad=0;
  admit_mask=0;read_mask=0;addr_mask=0;write_mask=0;done_mask=0;
  for(k=0;k<17;k=k+1)begin
   if(state[k]!=FREE)begin active=active+5'd1;
    if(request[k][128])nwrite=nwrite+5'd1;else nread=nread+5'd1;end
   if((state[k]==READING||state[k]==DRAIN)&&request[k][127:0]==i1008d_payload[127:0])rmatch=k;
   if((state[k]==ACK||state[k]==READING||state[k]==WRITING||
      (state[k]==WREQ&&a_hold&&a_owner==k&&i0810a_ready))&&request[k][95:0]==i1008e_payload[95:0]&&
      {16'b0,request[k][151:136]}==i1008e_payload[127:96]&&request[k][215:152]==i1008e_payload[231:168])begin ematch=k;if(state[k]==ACK)amatch=k;end
  end
  for(k=0;k<17;k=k+1)begin
   conflict=0;
   for(x=0;x<17;x=x+1)if(state[x]!=FREE&&request[x][95:0]=={task_id,local_id,epoch}&&
    request[x][151:136]==c_object[k*16+:16]&&request[x][215:152]==c_addr[k*64+:64])conflict=1;
   admit_mask[k]=!conflict&&state[k]==FREE&&c_valid[k]&&((c_write[k]&&nwrite<8)||(!c_write[k]&&nread<8));
   read_mask[k]=state[k]==RREQ;addr_mask[k]=state[k]==WREQ;
   write_mask[k]=state[k]==WRITING&&(c_wvalid[k]||stop||(event_end[k]&&failure[k]!=0));done_mask[k]=state[k]==FINISH;
  end
  pick=select_rr(admit_mask,rr);if(pick==31)pick=-1;
  rpick=select_rr(read_mask,rr_r);if(rpick==31)rpick=-1;
  apick=select_rr(addr_mask,rr_a);if(apick==31)apick=-1;
  wpick=select_rr(write_mask,rr_w);if(wpick==31)wpick=-1;
  dpick=select_rr(done_mask,rr_done);if(dpick==31)dpick=-1;
  if(pick>=0&&!stop)c_ready[pick]=1;
  if(rmatch>=0)begin
   c_rvalid[rmatch]=i1008d_valid&&state[rmatch]==READING&&!data_end[rmatch]&&!stop;
   rbits=remaining[rmatch]>=16?8'd128:{remaining[rmatch][4:0],3'b0};
   rbad=i1008d_payload[143:128]!=request[rmatch][151:136]||i1008d_payload[175:144]!=pos[rmatch]||
    i1008d_payload[183:176]!=rbits||i1008d_payload[184]!=(pos[rmatch]==0)||
    i1008d_payload[185]!=(remaining[rmatch]<=16)||(c_rdata>>rbits)!=0;
  end
  if(wpick>=0&&(!w_hold||i0810w_ready))begin
   c_wready[wpick]=1;wbits=remaining[wpick]>=16?8'd128:{remaining[wpick][4:0],3'b0};end
 end
 always @(posedge clk)begin
  if(!rst_n)begin
   data_end<=0;event_end<=0;
   txn<=0;rr<=0;rr_r<=0;rr_a<=0;rr_w<=0;rr_done<=0;
   r_hold<=0;a_hold<=0;w_hold<=0;r_owner<=0;a_owner<=0;
   c_done<=0;c_status<=0;read_bytes<=0;write_bytes<=0;transactions<=0;
   for(n=0;n<17;n=n+1)begin state[n]<=FREE;failure[n]<=0;end
  end else begin
   c_done<=0;c_status<=0;
   if(pick>=0&&!stop)begin
    request[pick]<={8'd8,c_bytes[pick*32+:32],c_addr[pick*64+:64],c_object[pick*16+:16],
       7'd0,c_write[pick],txn,task_id,local_id,epoch};
    data_end[pick]<=0;event_end[pick]<=0;pos[pick]<=0;remaining[pick]<=c_bytes[pick*32+:32];failure[pick]<=0;rr<=pick==16?5'd0:pick[4:0]+5'd1;
    if(txn==32'hffffffff)begin failure[pick]<=7;state[pick]<=FINISH;end
    else if(c_bytes[pick*32+:32]==0||c_bytes[pick*32+:32]>512)begin failure[pick]<=2;state[pick]<=FINISH;end
    else begin state[pick]<=c_write[pick]?WREQ:RREQ;txn<=txn+1'b1;transactions<=transactions+1'b1;end
   end
   if(!r_hold&&rpick>=0&&!stop)begin r_owner<=rpick[4:0];r_hold<=1;end
   if(r_hold&&i0810r_ready)begin
    r_hold<=0;state[r_owner]<=READING;rr_r<=r_owner==16?5'd0:r_owner+5'd1;
    read_bytes<=read_bytes+request[r_owner][247:216];end
   if(!a_hold&&apick>=0&&!stop)begin a_owner<=apick[4:0];a_hold<=1;end
   if(a_hold&&i0810a_ready)begin
    a_hold<=0;state[a_owner]<=WRITING;rr_a<=a_owner==16?5'd0:a_owner+5'd1;
    write_bytes<=write_bytes+request[a_owner][247:216];end
   if(i1008d_valid&&i1008d_ready)begin
    if(rmatch>=0&&state[rmatch]!=DRAIN)begin
     if(rbad)failure[rmatch]<=2;
     if(i1008d_payload[193:186]!=0)failure[rmatch]<=5;
     pos[rmatch]<=pos[rmatch]+rbits;remaining[rmatch]<=remaining[rmatch]-(rbits>>3);
     if(i1008d_payload[185])data_end[rmatch]<=1;
    end else if(rmatch<0)begin c_done[16]<=1;c_status<=2;end
   end
   if(w_hold&&i0810w_ready)w_hold<=0;
   if(wpick>=0&&c_wready[wpick])begin
    w_hold<=1;
    if(stop||(event_end[wpick]&&failure[wpick]!=0))begin
     // The compute producer has stopped. Close the admitted write explicitly;
     // a held ordinary beat remains stable until accepted before this marker.
     w_payload<={128'd0,8'd6,1'b1,(pos[wpick]==0),8'd0,pos[wpick],request[wpick][151:136],request[wpick][127:0]};
     remaining[wpick]<=0;data_end[wpick]<=1;state[wpick]<=ACK;
     if(failure[wpick]==0)failure[wpick]<=6;
    end else begin
     w_payload<={((c_wdata[wpick*128+:128]<<(128-wbits))>>(128-wbits)),8'd0,
       (remaining[wpick]<=16),(pos[wpick]==0),wbits,pos[wpick],request[wpick][151:136],request[wpick][127:0]};
     pos[wpick]<=pos[wpick]+wbits;remaining[wpick]<=remaining[wpick]-(wbits>>3);
     if(remaining[wpick]<=16)begin data_end[wpick]<=1;state[wpick]<=ACK;end
    end
    rr_w<=wpick==16?5'd0:wpick[4:0]+5'd1;
   end
   if(i1008e_valid)begin
    if(ematch>=0)begin
     event_end[ematch]<=1;
     if(i1008e_payload[135:128]!=0)begin
      failure[ematch]<=i1008e_payload[135:128];
      if(!request[ematch][128])state[ematch]<=DRAIN;
     end else if(i1008e_payload[167:136]!=request[ematch][247:216])begin
      failure[ematch]<=2;if(!request[ematch][128])state[ematch]<=DRAIN;
     end
     // An early write error does not close our data producer. Keep WRITING
     // until its terminal marker is queued, then retire using the saved ACK.
     if(request[ematch][128]&&state[ematch]==ACK)state[ematch]<=FINISH;
    end else begin c_done[16]<=1;c_status<=2;end
   end
   for(n=0;n<17;n=n+1)begin
    if(state[n]==READING&&data_end[n]&&event_end[n])state[n]<=FINISH;
    if(state[n]==ACK&&event_end[n])state[n]<=FINISH;
    // A terminal error promises no further producer beats. Drain the boundary
    // FIFO before returning ownership; error does not require a data EOP.
    if(state[n]==DRAIN&&!read_pending)state[n]<=FINISH;
   end
   if(dpick>=0)begin
    c_done[dpick]<=1;
    if(!(i1008d_valid&&i1008d_ready&&rmatch<0)&&!(i1008e_valid&&ematch<0))c_status<=failure[dpick];
    state[dpick]<=FREE;rr_done<=dpick==16?5'd0:dpick[4:0]+5'd1;
   end
   // A queued client request that has not asserted external valid can be
   // cancelled. Held external requests must still complete their handshake.
   if(stop)for(n=0;n<17;n=n+1)begin
    if((state[n]==RREQ&&!(r_hold&&r_owner==n))||
       (state[n]==WREQ&&!(a_hold&&a_owner==n)))begin state[n]<=FINISH;failure[n]<=6;end
   end
  end
 end
endmodule

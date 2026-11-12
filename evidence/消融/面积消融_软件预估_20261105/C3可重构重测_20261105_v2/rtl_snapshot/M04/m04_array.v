// Fixed V7 T3_Q500 production module; see external release documentation.
module m04_array #(parameter M08_SHARED_CMP_ENABLE=0)(
 input wire clk,rst_n,flush_valid,input wire [31:0] flush_epoch,output reg flush_ack,
 input wire i0304_valid,output wire i0304_ready,input wire [409:0] i0304_payload,
 input wire i0104_valid,output wire i0104_ready,input wire [321:0] i0104_payload,
 input wire i0104e_valid,output wire i0104e_ready,input wire [231:0] i0104e_payload,
 input wire i1004e_valid,output wire i1004e_ready,input wire [231:0] i1004e_payload,
 input wire i0804_valid,output wire i0804_ready,input wire [401:0] i0804_payload,
 output wire i0408_valid,input wire i0408_ready,output wire [151:0] i0408_payload,
 output wire i0401_valid,input wire i0401_ready,output wire [255:0] i0401_payload,
 output wire i0410a_valid,input wire i0410a_ready,output wire [255:0] i0410a_payload,
 output wire i0410w_valid,input wire i0410w_ready,output wire [321:0] i0410w_payload,
 output wire i0406_valid,input wire i0406_ready,output wire [231:0] i0406_payload,
 output wire i0410e_valid,input wire i0410e_ready,output wire [231:0] i0410e_payload,
 output reg [63:0] cycles,output wire [31:0] read_bytes,write_bytes,read_transactions,write_transactions,
 output reg [31:0] switches,output wire error_hold);
 generate if(M08_SHARED_CMP_ENABLE!=0)begin:unsupported
  M04_SHARED_COMPARISON_IS_NOT_IMPLEMENTED illegal_configuration();
 end endgenerate
 assign i0804_ready=0;assign i0408_valid=0;assign i0408_payload=0;
 wire cv,cr,ci_ready;wire [409:0] cp;wire [3:0] command_level;
 reg flushing;reg [31:0] epoch_floor;reg [2:0] ctx_state[0:1];reg [409:0] cmd[0:1];reg [639:0] desc[0:1];
 reg [1:0] failed,recovering;reg [31:0] failed_task[0:1];reg [1:0] starts,cancels;
 wire transport_idle;
 wire [4:0] din_level,dout_level;
 wire mode_in=i0304_payload[7:0]==3;wire mode_head=cp[7:0]==3;
 wire permitted=!flushing&&!flush_valid&&(!error_hold||(failed[mode_in]&&i0304_payload[207:176]!=failed_task[mode_in]&&transport_idle&&din_level==0&&dout_level==0));
 // Recovery bypasses ordinary queued work, so an occupied same-mode context
 // cannot put a valid recovery command behind an unserviceable queue head.
 assign i0304_ready=(error_hold||ci_ready)&&permitted;
 m04_fifo #(.W(410),.DEPTH(8)) commands(.clk(clk),.rst_n(rst_n),.clear(flushing),
  .in_valid(i0304_valid&&permitted&&!error_hold),.in_ready(ci_ready),.in_data(i0304_payload),.out_valid(cv),.out_ready(cr),.out_data(cp),.level(command_level));
 wire din_valid,din_ready,dout_valid,dout_ready;wire [321:0] din_payload,dout_payload;
 m04_fifo #(.W(322),.DEPTH(16)) input_stream(.clk(clk),.rst_n(rst_n),.clear(1'b0),
  .in_valid(i0104_valid),.in_ready(i0104_ready),.in_data(i0104_payload),.out_valid(din_valid),.out_ready(din_ready),.out_data(din_payload),.level(din_level));
 m04_fifo #(.W(322),.DEPTH(16)) output_stream(.clk(clk),.rst_n(rst_n),.clear(1'b0),
  .in_valid(dout_valid),.in_ready(dout_ready),.in_data(dout_payload),.out_valid(i0410w_valid),.out_ready(i0410w_ready),.out_data(i0410w_payload),.level(dout_level));
 assign cr=!error_hold&&!flushing&&!flush_valid&&ctx_state[mode_head]==0;
 assign error_hold=(|failed)||(|recovering);
 wire [1:0] eng_busy,eng_done,eng_error,block_ready,block_done;
 wire [7:0] estatus[0:1];reg [1:0] grant;
 wire [15:0] eobject[0:1];wire [31:0] eindex[0:1];wire [63:0] eref[0:1];
 reg owner_valid,owner,last_owner;
 wire [63:0] nm,na,gm,ga;wire [2047:0] nma,nmb,naa,nab,gma,gmb,gaa,gab;
 wire [63:0] mo,ao;wire [2047:0] my,ay;
 wire geometry=owner_valid&&owner;
 genvar g;
 generate for(g=0;g<64;g=g+1)begin:arithmetic
  m04_mul_slot mul(.clk(clk),.rst_n(rst_n&&!flushing),.ce(1'b1),.geometry(geometry),
   .valid(owner_valid&&(geometry?gm[g]:nm[g])),.a(geometry?gma[g*32 +: 32]:nma[g*32 +: 32]),.b(geometry?gmb[g*32 +: 32]:nmb[g*32 +: 32]),.out_valid(mo[g]),.y(my[g*32 +: 32]));
  m04_fp32_add add(.clk(clk),.rst_n(rst_n&&!flushing),.ce(1'b1),
   .valid(owner_valid&&(geometry?ga[g]:na[g])),.a(geometry?gaa[g*32 +: 32]:naa[g*32 +: 32]),.b(geometry?gab[g*32 +: 32]:nab[g*32 +: 32]),.out_valid(ao[g]),.y(ay[g*32 +: 32]));
 end endgenerate
 wire [1:0] rq_valid,rq_ready,wr_valid,wr_ready;wire [63:0] rq_addr[0:1],wr_addr[0:1];
 wire [31:0] rq_bytes[0:1],wr_bits[0:1];wire [15:0] rq_object[0:1];wire [15:0] geo_write_object;wire [127:0] wr_data[0:1];wire geo_data_valid,net_data_valid;
 reg rv,wv;wire rrdy,wrdy;reg [255:0] rp,wp;reg [31:0] wbits;
 wire rdv,rlast,rdone,rerror,wdone,werror;wire [127:0] rdata;wire [31:0] roff,woff;wire [7:0] rstatus,wstatus;wire wtake;
 reg [1:0] read_owner;reg write_owner,read_round,write_round;
 reg [1:0] pick_read;reg pick_write;reg read_choice,write_choice;
 reg [255:0] saved_read,saved_write;reg [31:0] txn_next;reg [31:0] req_txn;
 reg [231:0] event_data;wire [231:0] error_data;reg event_valid;wire error_valid;
 reg [1:0] error_pending;reg [231:0] error_payload[0:1];
 wire error_pick= !error_pending[0];
 assign error_valid=|error_pending;assign error_data=error_payload[error_pick];wire event_ready,error_ready;
 wire [3:0] evlevel,erlevel;
 m04_fifo #(.W(232),.DEPTH(8)) events(.clk(clk),.rst_n(rst_n),.clear(flushing),.in_valid(event_valid),.in_ready(event_ready),.in_data(event_data),.out_valid(i0406_valid),.out_ready(i0406_ready),.out_data(i0406_payload),.level(evlevel));
 m04_fifo #(.W(232),.DEPTH(8)) errors(.clk(clk),.rst_n(rst_n),.clear(flushing),.in_valid(error_valid),.in_ready(error_ready),.in_data(error_data),.out_valid(i0410e_valid),.out_ready(i0410e_ready),.out_data(i0410e_payload),.level(erlevel));
 function [255:0] request;
  input [409:0] c;input [31:0] txn;input [7:0] op;input [15:0] obj;input [63:0] addr;input [31:0] bytes;
  begin request={8'd4,bytes,addr,obj,op,txn,c[207:176],c[79:48],c[175:144]};end
 endfunction
 function [231:0] event_payload;
  input [409:0] c;input [31:0] obj;input [7:0] status;input [31:0] count;input [63:0] refaddr;
  begin event_payload={refaddr,count,status,obj,c[207:176],c[79:48],c[175:144]};end
 endfunction
 always @*begin
  pick_read=0;read_choice=0;
  if(ctx_state[0]==1)begin pick_read=0;read_choice=1;end
  if(ctx_state[1]==1)begin pick_read=1;read_choice=1;end
  if(!read_choice)begin
   if(rq_valid[read_round]&&!failed[read_round])begin pick_read={1'b1,read_round};read_choice=1;end
   else if(rq_valid[!read_round]&&!failed[!read_round])begin pick_read={1'b1,!read_round};read_choice=1;end
  end
  rv=read_choice&&!flushing&&!flush_valid&&txn_next!=32'hffffffff;
  if(pick_read[1])rp=request(cmd[pick_read[0]],txn_next,0,rq_object[pick_read[0]],rq_addr[pick_read[0]],rq_bytes[pick_read[0]]);
  else rp=request(cmd[pick_read[0]],txn_next,0,16'h0400,cmd[pick_read[0]][345:282],cmd[pick_read[0]][409:378]==32'h04000002 ? 80 : 64);
  pick_write=write_round;write_choice=0;
  if(wr_valid[write_round]&&!failed[write_round])write_choice=1;
  else if(wr_valid[!write_round]&&!failed[!write_round])begin pick_write=!write_round;write_choice=1;end
  // Read and write txn allocations are serialized only on the allocation edge.
  wv=write_choice&&!(rv&&rrdy)&&!flushing&&!flush_valid&&txn_next!=32'hffffffff;
  wp=request(cmd[pick_write],txn_next,1,pick_write?geo_write_object:16'd3,wr_addr[pick_write],(wr_bits[pick_write]+7)>>3);
  wbits=wr_bits[pick_write];
 end
 assign rq_ready[0]=rv&&rrdy&&pick_read==2;assign rq_ready[1]=rv&&rrdy&&pick_read==3;
 assign wr_ready[0]=wv&&wrdy&&!pick_write;assign wr_ready[1]=wv&&wrdy&&pick_write;
 m04_transport io(.clk(clk),.rst_n(rst_n),.flush(flushing||flush_valid),.abort_write(failed[write_owner]),
  .r_valid(rv),.r_ready(rrdy),.r_request(rp),.r_data_valid(rdv),.r_data(rdata),.r_offset(roff),.r_last(rlast),.r_done(rdone),.r_error(rerror),.r_status(rstatus),
  .w_valid(wv),.w_ready(wrdy),.w_request(wp),.w_bits(wbits),.wd_valid(write_owner?geo_data_valid:net_data_valid),.wd_data(wr_data[write_owner]),.wd_offset(woff),.wd_take(wtake),.w_done(wdone),.w_error(werror),.w_status(wstatus),
  .i0401_valid(i0401_valid),.i0401_ready(i0401_ready),.i0401_payload(i0401_payload),
  .i0104_valid(din_valid),.i0104_ready(din_ready),.i0104_payload(din_payload),.i0104e_valid(i0104e_valid),.i0104e_ready(i0104e_ready),.i0104e_payload(i0104e_payload),
  .i0410a_valid(i0410a_valid),.i0410a_ready(i0410a_ready),.i0410a_payload(i0410a_payload),.i0410w_valid(dout_valid),.i0410w_ready(dout_ready),.i0410w_payload(dout_payload),
  .i1004e_valid(i1004e_valid),.i1004e_ready(i1004e_ready),.i1004e_payload(i1004e_payload),.idle(transport_idle),
  .read_bytes(read_bytes),.write_bytes(write_bytes),.read_transactions(read_transactions),.write_transactions(write_transactions));
 m04_network net(.clk(clk),.rst_n(rst_n),.start(starts[0]),.cancel(cancels[0]||flushing),
  .pose_base(desc[0][191:128]),.model_base(desc[0][255:192]),.coeff_base(desc[0][319:256]),.model_id(desc[0][95:64]),.empty(cmd[0][377:346]==0),
  .busy(eng_busy[0]),.done(eng_done[0]),.error(eng_error[0]),.error_status(estatus[0]),
  .error_object(eobject[0]),.error_index(eindex[0]),.error_ref(eref[0]),
  .req_valid(rq_valid[0]),.req_ready(rq_ready[0]),.req_addr(rq_addr[0]),.req_bytes(rq_bytes[0]),.req_object(rq_object[0]),
  .data_valid(rdv&&read_owner==2),.data(rdata),.data_offset(roff),.data_last(rlast),
  .block_ready(block_ready[0]),.grant(grant[0]),.block_done(block_done[0]),
  .write_valid(wr_valid[0]),.write_ready(wr_ready[0]),.write_addr(wr_addr[0]),.write_bits(wr_bits[0]),.write_data(wr_data[0]),.write_data_valid(net_data_valid),.write_take(wtake&&!write_owner),.write_offset(woff),.write_done(wdone&&!write_owner&&!werror),
  .mul_valid(nm),.add_valid(na),.mul_a(nma),.mul_b(nmb),.add_a(naa),.add_b(nab),.mul_ov(mo),.add_ov(ao),.mul_y(my),.add_y(ay));
 m04_geometry geo(.clk(clk),.rst_n(rst_n),.start(starts[1]),.cancel(cancels[1]||flushing),
  .world_base(desc[1][383:320]),.camera_base(desc[1][447:384]),.screen_base(desc[1][511:448]),.kernel_base(desc[1][575:512]),.count(cmd[1][377:346]),
  .busy(eng_busy[1]),.done(eng_done[1]),.error(eng_error[1]),.error_status(estatus[1]),
  .error_object(eobject[1]),.error_index(eindex[1]),.error_ref(eref[1]),
  .req_valid(rq_valid[1]),.req_ready(rq_ready[1]),.req_addr(rq_addr[1]),.req_bytes(rq_bytes[1]),.req_object(rq_object[1]),
  .data_valid(rdv&&read_owner==3),.data(rdata),.data_offset(roff),.data_last(rlast),
  .block_ready(block_ready[1]),.grant(grant[1]),.block_done(block_done[1]),
  .write_valid(wr_valid[1]),.write_ready(wr_ready[1]),.write_addr(wr_addr[1]),.write_bits(wr_bits[1]),
  .write_object(geo_write_object),.write_data_valid(geo_data_valid),.write_data(wr_data[1]),.write_offset(woff),.write_take(wtake&&write_owner),.write_done(wdone&&write_owner&&!werror),
  .mul_valid(gm),.add_valid(ga),.mul_a(gma),.mul_b(gmb),.add_a(gaa),.add_b(gab),.mul_y(my),.add_y(ay));
 integer k,fi;reg [7:0] fault_code[0:1];reg [1:0] faults;
 wire fault_now=|faults;reg [31:0] fault_object[0:1],fault_index[0:1];reg [63:0] fault_ref[0:1];
 always @*begin
  faults=0;
  for(fi=0;fi<2;fi=fi+1)begin
   fault_code[fi]=0;fault_object[fi]=0;fault_ref[fi]=0;fault_index[fi]=32'hffffffff;
   if(eng_error[fi]&&!failed[fi])begin faults[fi]=1;fault_code[fi]=estatus[fi];fault_object[fi]={16'b0,eobject[fi]};fault_ref[fi]=eref[fi];fault_index[fi]=eindex[fi];end
   if(rerror&&read_owner[0]==fi)begin faults[fi]=1;fault_code[fi]=rstatus;fault_object[fi]={16'b0,saved_read[151:136]};fault_ref[fi]=saved_read[215:152];end
   if(werror&&write_owner==fi)begin faults[fi]=1;fault_code[fi]=wstatus;fault_object[fi]={16'b0,saved_write[151:136]};fault_ref[fi]=saved_write[215:152];end
   if(ctx_state[fi]==3)begin
    if(desc[fi][31:0]!=32'h4d303444||!((desc[fi][63:32]==1&&cmd[fi][409:378]==32'h04000001&&fi==0)||(desc[fi][63:32]==2&&cmd[fi][409:378]==32'h04000002))||
     (fi==1&&(desc[fi][607:576]<cmd[fi][377:346]*16||desc[fi][639:608]!=2||desc[fi][575:512]>64'hffffffffffffffff-cmd[fi][377:346]*16))||
     cmd[fi][7:0]!=(fi==0?0:3)||cmd[fi][15:8]!=(fi==0?0:1)||
     (fi==0&&cmd[fi][377:346]!=300&&cmd[fi][377:346]!=0)||(fi==1&&cmd[fi][377:346]>20000))begin
      faults[fi]=1;fault_code[fi]=2;fault_object[fi]=16'h0400;fault_ref[fi]=cmd[fi][345:282];
    end
    if(cmd[fi][175:144]<epoch_floor)begin faults[fi]=1;fault_code[fi]=6;end
   end
   if(txn_next==32'hffffffff&&ctx_state[fi]!=0&&ctx_state[fi]!=5&&ctx_state[fi]!=6)begin faults[fi]=1;fault_code[fi]=7;end
  end
 end
 always @(posedge clk)begin
  if(!rst_n)begin
   cycles<=0;switches<=0;ctx_state[0]<=0;ctx_state[1]<=0;failed<=0;recovering<=0;starts<=0;cancels<=0;grant<=0;
   owner_valid<=0;owner<=0;last_owner<=0;txn_next<=1;read_round<=0;write_round<=1;
   event_valid<=0;error_pending<=0;flushing<=0;flush_ack<=0;epoch_floor<=0;
  end else begin
   cycles<=cycles+1'b1;starts<=0;cancels<=0;grant<=0;flush_ack<=0;
   if(event_valid&&event_ready)event_valid<=0;if(error_valid&&error_ready)error_pending[error_pick]<=0;
   if(flush_valid)begin flushing<=1;epoch_floor<=flush_epoch;owner_valid<=0;end
   if(flushing&&transport_idle&&din_level==0&&dout_level==0)begin
    flushing<=0;error_pending<=0;event_valid<=0;txn_next<=1;ctx_state[0]<=0;ctx_state[1]<=0;failed<=0;recovering<=0;flush_ack<=1;owner_valid<=0;
   end
   if(cv&&cr)begin
    cmd[mode_head]<=cp;ctx_state[mode_head]<=cp[175:144]<epoch_floor?3:1;desc[mode_head]<=0;failed[mode_head]<=0;
   end
   if(i0304_valid&&i0304_ready&&error_hold)begin
    cmd[mode_in]<=i0304_payload;ctx_state[mode_in]<=i0304_payload[175:144]<epoch_floor?3:1;
    desc[mode_in]<=0;failed[mode_in]<=0;recovering[mode_in]<=1;
   end
   if(rv&&rrdy)begin
    read_owner<=pick_read;saved_read<=rp;txn_next<=txn_next+1'b1;read_round<=!pick_read[0];
    if(!pick_read[1])ctx_state[pick_read[0]]<=2;
   end else if(wv&&wrdy)begin write_owner<=pick_write;saved_write<=wp;txn_next<=txn_next+1'b1;write_round<=!pick_write;end
   if(rdv&&!read_owner[1])begin desc[read_owner[0]][roff +: 128]<=rdata;if(rlast)ctx_state[read_owner[0]]<=3;end
   for(k=0;k<2;k=k+1)begin
    if(ctx_state[k]==3&&!fault_now&&!flushing&&!flush_valid&&(!error_hold||recovering[k]))begin starts[k]<=1;ctx_state[k]<=4;end
    if(recovering[k]&&block_ready[k]&&!fault_now)recovering[k]<=0;
    if(eng_done[k]&&!failed[k])begin ctx_state[k]<=5;recovering[k]<=0;end
    if(ctx_state[k]==5&&!flushing&&!flush_valid)begin
     if(k==1)ctx_state[k]<=0; // SCREEN becomes visible at the M10 whole-object acknowledgement.
     else if(!event_valid)begin event_valid<=1;event_data<=event_payload(cmd[0],3,0,cmd[0][377:346],desc[0][319:256]);ctx_state[0]<=0;end
    end
   end
   if(owner_valid&&block_done[owner])begin owner_valid<=0;last_owner<=owner;end
   if(!owner_valid&&!error_hold&&!fault_now&&!flushing&&!flush_valid)begin
    if(block_ready[!last_owner])begin owner<=!last_owner;owner_valid<=1;grant[!last_owner]<=1;switches<=switches+1;end
    else if(block_ready[last_owner])begin owner<=last_owner;owner_valid<=1;grant[last_owner]<=1;end
   end
   for(k=0;k<2;k=k+1)if(faults[k]&&!failed[k]&&!flushing&&!flush_valid)begin
    failed[k]<=1;recovering[k]<=0;failed_task[k]<=cmd[k][207:176];ctx_state[k]<=6;cancels[k]<=1;
    if(owner_valid&&owner==k)owner_valid<=0;
    error_pending[k]<=1;error_payload[k]<=event_payload(cmd[k],fault_object[k],fault_code[k],fault_index[k],fault_ref[k]);
   end
  end
 end
endmodule

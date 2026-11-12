// Fixed V7 T3_Q500 production module; see external release documentation.
module m09_raster #(parameter ALPHA_FORMAT=1,parameter SAMPLE_TILE_COUNT=0,parameter [511:0]SAMPLE_TILE_IDS=0)(
 input clk,rst_n,flush_valid,input [31:0] flush_epoch,output reg flush_ack,
 input i1009c_valid,output i1009c_ready,input [409:0] i1009c_payload,
 input i0809_valid,output i0809_ready,input [231:0] i0809_payload,
 output i0910r_valid,input i0910r_ready,output [255:0] i0910r_payload,
 input i1009d_valid,output i1009d_ready,input [321:0] i1009d_payload,
 input i1009e_valid,output i1009e_ready,input [231:0] i1009e_payload,
 output i0910e_valid,input i0910e_ready,output [231:0] i0910e_payload,
 output [47:0] i0905_valid,input [47:0] i0905_ready,output [10751:0] i0905_payload,
 input [47:0] i0509_valid,output [47:0] i0509_ready,input [10463:0] i0509_payload,
 output [7:0] i0910p_valid,input [7:0] i0910p_ready,output [1607:0] i0910p_payload,
 output reg [3:0] frame_done,output reg [63:0] cycles,
 output [47:0] lane_idle);
 wire cv,cr,ev,er,cmd_space,tile_space;wire [409:0] cp;wire [231:0] ep;
 // Top flush_epoch is the next admitted generation. Old M08 notifications
 // may retire after global drain; consume only those older than this floor.
 reg [31:0] cancel_epoch_floor;reg cancel_floor_valid;
 wire stale_event=cancel_floor_valid&&(ep[31:0]<cancel_epoch_floor);
 reg paused,flushing,flush_seen;reg [95:0] yield_tag;reg yield_report;
 assign i1009c_ready=cmd_space&&!flushing&&!flush_valid;
 assign i0809_ready=tile_space&&!flushing&&!flush_valid;
 m09_fifo #(.W(410)) commands(.clk(clk),.rst_n(rst_n),.clear(flushing),.in_valid(i1009c_valid&&!flush_valid&&!flushing),.in_ready(cmd_space),.in_data(i1009c_payload),.out_valid(cv),.out_ready(cr),.out_data(cp));
 m09_fifo events(.clk(clk),.rst_n(rst_n),.clear(flushing),.in_valid(i0809_valid&&!flush_valid&&!flushing),.in_ready(tile_space),.in_data(i0809_payload),.out_valid(ev),.out_ready(er),.out_data(ep));
 reg out_event_valid;reg [231:0] out_event;wire event_space;
 m09_fifo reports(.clk(clk),.rst_n(rst_n),.clear(1'b0),.in_valid(out_event_valid),.in_ready(event_space),.in_data(out_event),.out_valid(i0910e_valid),.out_ready(i0910e_ready),.out_data(i0910e_payload));
 reg [3:0] frame_valid,frame_sort,frame_fail,frame_reported,frame_config;
 reg [31:0] fe[0:3],fl[0:3],ft[0:3],fn[0:3],written[0:3],tile_seen[0:3],frame_refs[0:3];
 reg [15:0] fw[0:3],fh[0:3];reg [47:0] fb[0:3];reg [63:0] fs[0:3],fi[0:3];
 reg [7:0] error_code[0:3];
 reg [47:0] lane_start,finish_grant,cancel_lane;
 reg [1:0] lane_frame[0:47];reg [15:0] lane_tile[0:47];reg [31:0] lane_count[0:47];
 reg[15:0]lane_origin_x[0:47],lane_origin_y[0:47];
 reg [63:0] lane_base[0:47];reg [31:0] lane_offset[0:47];reg [2:0] lane_slot[0:47];
 reg[63:0]lane_descriptor[0:47];reg[95:0]lane_identity[0:47];reg[47:0]lease_pending;
 wire [47:0] lane_drained,lane_done,fetch_valid,gid_ready,finish_request,pixel_valid;
 wire [47:0] fetch_ready;reg [47:0] gid_valid;reg [15:0] loaded_gid;reg [47:0] loaded_color;reg[3:0]loaded_keep;
 wire [1535:0] fetch_index;wire [383:0] failure,pixel_index;wire [3071:0] pixel_data;
 wire [1535:0] unused_issued,unused_committed,unused_busy,unused_credit;
 localparam POOL_CTW=96+12+9,POOL_IW=POOL_CTW+75,POOL_OW=POOL_CTW+76;
 wire [47:0] blend_valid,blend_ready,blend_result_valid,blend_result_ready,blend_empty;
 wire [48*POOL_IW-1:0] blend_payload;wire [48*POOL_OW-1:0] blend_result;
 m09_blend_pool #(.ALPHA_FORMAT(ALPHA_FORMAT)) pool(.clk(clk),.rst_n(rst_n),
  .in_valid(blend_valid),.in_ready(blend_ready),.requests(blend_payload),
  .out_valid(blend_result_valid),.out_ready(blend_result_ready),.responses(blend_result),.empty(blend_empty));
 genvar g;
 generate for(g=0;g<48;g=g+1)begin:lanes
  wire [1:0] f=lane_frame[g];
  m09_lane #(.EXTERNAL_BLEND(1),.ALPHA_FORMAT(ALPHA_FORMAT),.SUBTILE_GATE(1),.SAMPLE_TILE_COUNT(SAMPLE_TILE_COUNT),.SAMPLE_TILE_IDS(SAMPLE_TILE_IDS)) lane(.clk(clk),.rst_n(rst_n),.start(lane_start[g]),.epoch(fe[f]),.local_id(fl[f]),.task_id(ft[f]),
   .tile(lane_tile[g]),.width(fw[f]),.height(fh[f]),.count(lane_count[g]),.background(fb[f]),
   .pause(paused),.cancel(cancel_lane[g]),.idle(lane_idle[g]),.drained(lane_drained[g]),.done(lane_done[g]),.failure(failure[g*8+:8]),
   .finish_request(finish_request[g]),.finish_grant(finish_grant[g]),
   .fetch_valid(fetch_valid[g]),.fetch_ready(fetch_ready[g]),.fetch_index(fetch_index[g*32+:32]),
   .gid_valid(gid_valid[g]),.gid_ready(gid_ready[g]),.gid(loaded_gid),.color(loaded_color),.keep_mask(loaded_keep),
   .req_valid(i0905_valid[g]),.req_ready(i0905_ready[g]),.req_payload(i0905_payload[g*224+:224]),
   .rsp_valid(i0509_valid[g]),.rsp_ready(i0509_ready[g]),.rsp_payload(i0509_payload[g*218+:218]),
   .pixel_valid(pixel_valid[g]),.pixel_ready(1'b1),.pixel_index(pixel_index[g*8+:8]),.pixel_data(pixel_data[g*64+:64]),
   .blend_valid(blend_valid[g]),.blend_ready_external(blend_ready[g]),.blend_payload(blend_payload[g*POOL_IW+:POOL_IW]),
   .blend_result_valid(blend_result_valid[g]),.blend_result_ready(blend_result_ready[g]),.blend_result(blend_result[g*POOL_OW+:POOL_OW]),.blend_empty(blend_empty[g]),
   .issued(unused_issued[g*32+:32]),.committed(unused_committed[g*32+:32]),.stall_busy(unused_busy[g*32+:32]),.stall_credit(unused_credit[g*32+:32]));
 end endgenerate
 // Eight persistent 2KiB image slots, independent of lane ownership.
 reg [7:0] slot_valid,slot_complete;
 reg [1:0] slot_frame[0:7];reg [15:0] slot_tile[0:7];reg [5:0] slot_lane[0:7];
 reg [255:0] slot_visible[0:7],slot_sent[0:7],slot_ack[0:7],slot_reserved[0:7];
 wire [63:0] pixel_bank_q[0:7];
 reg[7:0] pixel_read_pending;reg[200:0] pixel_read_header[0:7];
 reg[2:0] pixel_read_slot[0:7];reg[7:0] pixel_read_index[0:7];
 reg[15:0] slot_origin_x[0:7],slot_origin_y[0:7];reg [8:0] slot_expected[0:7];
 reg [8:0] slot_acked[0:7];
 reg [7:0] pv;reg [200:0] pp[0:7];reg [7:0] pp_index[0:7];reg [2:0] pp_slot[0:7],output_rr;
 reg [7:0] schedule_valid;reg [2:0] schedule_slot[0:7];reg [7:0] schedule_pixel[0:7];
 reg [7:0] bank_selected;reg [2:0] next_output_rr;reg [255:0] output_eligible;
 integer oi,oj,os,chosen;
// Lowest-set-bit selection in eight balanced decisions, not a 256-way chain.
function automatic [7:0] m09_first_pixel;
 input [255:0] value;
 reg [255:0] v;reg [7:0] p;
 begin
  v=value;p=0;
  if(v[127:0]==0)begin v=v>>128;p=p+128;end
  if(v[63:0]==0)begin v=v>>64;p=p+64;end
  if(v[31:0]==0)begin v=v>>32;p=p+32;end
  if(v[15:0]==0)begin v=v>>16;p=p+16;end
  if(v[7:0]==0)begin v=v>>8;p=p+8;end
  if(v[3:0]==0)begin v=v>>4;p=p+4;end
  if(v[1:0]==0)begin v=v>>2;p=p+2;end
  if(v[0]==0)p=p+1;
  m09_first_pixel=p;
 end
endfunction
 generate for(g=0;g<8;g=g+1)begin:outputs
  assign i0910p_valid[g]=pv[g];assign i0910p_payload[g*201+:201]=pp[g];
 end endgenerate
 // Empty tiles have descriptors, but do not consume the eight data slots.
 reg [7:0] bg_valid;reg [1:0] bg_frame[0:7];reg [15:0] bg_tile[0:7];reg [31:0] bg_count[0:7];
 reg [63:0] bg_addr[0:7];
 reg [255:0] bg_ack[0:7];
 // Read sequencer: header, tile descriptor, key, RGB. All tags checked.
 reg [3:0] state;localparam WAIT=0,REQ=1,READ=2,CONFIG=3,DESC=4,KEY=5,COLOR=6,BGFILL=7,DRAIN=8,GATEWAIT=9,KEY_FETCH_Q=10,COLOR_PROBE=11;
 function automatic sample_tile_selected;
 input[15:0]tile_id;integer sample_scan;
 begin
 sample_tile_selected=(SAMPLE_TILE_COUNT==0);
 for(sample_scan=0;sample_scan<SAMPLE_TILE_COUNT;sample_scan=sample_scan+1)
  if(tile_id==SAMPLE_TILE_IDS[sample_scan*16+:16])sample_tile_selected=1'b1;
 end endfunction
 reg read_eop,read_terminal;
 reg [3:0] after_read;reg rv,read_bad;reg [255:0] request;reg [511:0] buffer;
 reg [31:0] txn,expected_offset,read_bits;reg [15:0] object_id;reg [31:0] re,rl,rt;
 reg [1:0] job_frame;reg [5:0] job_lane;reg [231:0] tile_event;
 // Eight sorted keys per logical context, valid only for its current lease.
 reg [47:0] key_cache_valid;
 wire [511:0] key_cache_q;
 reg [31:0] key_cache_first[0:47];reg [3:0] key_cache_count[0:47];
 reg key_cache_read;reg [31:0] key_fetch_first;reg [3:0] key_fetch_count;
 // SCREEN is immutable after geometry publication; identity and base are
 // part of every exact cache key. Failed/partial reads never fill it.
 localparam COLOR_BITS=10;
 integer i,j,k,free_frame,command_frame,event_frame,free_lane,free_slot,finish_lane,fetch_lane,free_bg,pick,x,y,tw,pixeladdr,ack_pixel,ack_slot,ack_bg,error_frame;
 wire cmd_take,event_take;
 reg[15:0]key_gid;
 wire color_cache_hit;wire[47:0]color_rgb_value;wire[95:0]color_params_value;
 wire[31:0]color_current_generation;reg[31:0]color_read_generation;
 wire cache_alloc=state==WAIT&&cmd_take&&cp[7:0]==5&&command_frame<0&&free_frame>=0;
 wire cache_fill=state==COLOR&&!read_bad&&!frame_fail[job_frame]&&!flushing&&!flush_valid;
 wire cache_stale;
 wire color_success=!read_bad&&!frame_fail[job_frame]&&!flushing&&!flush_valid&&!cache_stale;
 m09_color_cache #(.BITS(COLOR_BITS),.COMPACT(1)) color_store(
  .clk(clk),.rst_n(rst_n),.clear(flush_valid),.alloc_valid(cache_alloc),.alloc_slot(free_frame[1:0]),
  .lookup_enable(state==COLOR_PROBE),.lookup_gid(buffer[15:0]),.lookup_slot(job_frame),.lookup_identity({ft[job_frame],fl[job_frame],fe[job_frame]}),.lookup_base(fs[job_frame]),
  .hit(color_cache_hit),.rgb(color_rgb_value),.params(color_params_value),.lookup_generation(color_current_generation),
  .fill_valid(cache_fill),.fill_gid(key_gid),.fill_slot(job_frame),.fill_generation(color_read_generation),
  .fill_identity({ft[job_frame],fl[job_frame],fe[job_frame]}),.fill_base(fs[job_frame]),.fill_rgb(buffer[143:96]),.fill_params(buffer[95:0]),.fill_stale(cache_stale));
 wire key_fetch_hit=fetch_lane>=0&&key_cache_valid[fetch_lane]&&
  fetch_index[fetch_lane*32+:32]>=key_cache_first[fetch_lane]&&
  fetch_index[fetch_lane*32+:32]<key_cache_first[fetch_lane]+key_cache_count[fetch_lane];
 skegs_sram #(.WIDTH(512),.DEPTH(48),.AW(6),.PW(64),.PD(128),.PA(7)) key_store(
  .clk(clk),.re(rst_n&&state==WAIT&&!cmd_take&&!event_take&&!flushing&&key_fetch_hit),
  .ra(fetch_lane[5:0]),.q(key_cache_q),
  .we(rst_n&&state==KEY&&!key_cache_read&&!read_bad&&!frame_fail[job_frame]&&!flushing&&!flush_valid),
  .wa(job_lane),.d(buffer));
 reg gate_owner_valid;wire gate_input_ready,gate_take,gate_cancel,gate_can_accept_owner;



 wire[31:0]v5_color_hits=0,v5_color_misses=0;






 reg[31:0]job_fetch_seq;reg[165:0]gate_expected;
 reg gate_color_valid;reg[1:0]gate_frame;reg[5:0]gate_lane;
 reg[15:0]gate_gid;reg[47:0]gate_color;
 assign gate_can_accept_owner=!gate_owner_valid||(1&&gate_take&&!gate_cancel);
 wire gate_hit_start=state==KEY&&gate_can_accept_owner&&color_cache_hit&&!read_bad&&!frame_fail[job_frame]&&
  buffer[17:0]<fn[job_frame]&&buffer[17:16]==0&&buffer[63:50]==lane_tile[job_lane];
 wire gate_read_start=state==READ&&after_read==COLOR&&i1009d_valid&&i1009d_ready&&gate_can_accept_owner&&!read_eop&&expected_offset==0&&!read_bad;
 wire gate_start=1&&(gate_hit_start||gate_read_start)&&!flushing&&!flush_valid&&!frame_fail[job_frame];
 wire[95:0]gate_params=gate_hit_start?color_params_value:i1009d_payload[194+:96];
 wire[165:0]gate_tag={job_lane,ft[job_frame],fl[job_frame],fe[job_frame],lane_tile[job_lane],(state==KEY?buffer[15:0]:key_gid),job_fetch_seq};
 wire gate_output_valid,gate_busy;wire[3:0]gate_keep;wire[165:0]gate_output_tag;
 assign gate_cancel=gate_owner_valid&&(flushing||flush_valid||frame_fail[gate_frame]);
 wire gate_clear=cache_stale||flushing||flush_valid||(gate_owner_valid&&frame_fail[gate_frame]);
 wire key_error=read_bad||frame_fail[job_frame]||buffer[17:0]>=fn[job_frame]||buffer[17:16]!=0||buffer[63:50]!=lane_tile[job_lane];
 wire gate_release_conflict=state==DRAIN||(state==REQ&&flushing)||(state==KEY&&key_error)||
  (state==COLOR&&(read_bad||frame_fail[job_frame]||flushing||flush_valid));
 wire gate_publish=gate_owner_valid&&gate_color_valid&&!gate_release_conflict&&(gate_cancel||gate_output_valid);
 assign gate_take=gate_publish&&!gate_cancel;
 generate if(1)begin:subtile_filter
 m09_subtile_gate gate(.clk(clk),.rst_n(rst_n),.clear(gate_clear),.in_valid(gate_start),.in_ready(gate_input_ready),
  .screen_params(gate_params),.in_tag(gate_tag),.origin_x(lane_origin_x[job_lane]),.origin_y(lane_origin_y[job_lane]),
  .width(fw[job_frame]),.height(fh[job_frame]),.out_valid(gate_output_valid),.out_ready(gate_take),
  .keep_mask(gate_keep),.out_tag(gate_output_tag),.busy(gate_busy));
 end else begin assign gate_input_ready=1;assign gate_output_valid=0;assign gate_keep=15;assign gate_output_tag=0;assign gate_busy=0;end endgenerate
 reg [2:0] job_bg;reg [5:0] fetch_rr;
 assign i0910r_valid=rv;assign i0910r_payload=request;
 assign i1009d_ready=state==DRAIN||(state==READ&&
  !(1&&after_read==COLOR&&expected_offset==0&&!gate_can_accept_owner));assign i1009e_ready=1'b1;
 wire read_event=state==READ&&i1009e_valid&&i1009e_payload[95:0]=={rt,rl,re}&&
  i1009e_payload[127:96]=={16'b0,object_id}&&i1009e_payload[231:168]==request[215:152];
 reg [3:0] frame_busy;
 reg [255:0] mask;reg [8:0] npix;reg all_idle;reg [31:0] aepoch,alocal,atask,acount;reg [63:0] aref;
 assign cmd_take=cv&&cr;assign event_take=ev&&er;
 generate for(g=0;g<48;g=g+1)begin:fetch_ports
  assign fetch_ready[g]=state==WAIT&&!cmd_take&&!event_take&&!flushing&&fetch_lane==g;
 end endgenerate
 assign cr=state==WAIT&&!flushing&&(!out_event_valid||event_space)&&(!cv||cp[7:0]!=5||free_frame>=0||command_frame>=0);
 assign er=state==WAIT&&!flushing&&!cmd_take&&ev&&
  (stale_event||(event_frame>=0&&(!paused||ep[127:96]!=17)&&
   (ep[127:96]!=17||free_lane>=0)&&(!out_event_valid||event_space)));
 // At most one read per 2KiB output bank each cycle. Held external words
 // reserve their pixel, allowing the same tile to use other ready ports.
 always @*begin
  schedule_valid=0;bank_selected=0;next_output_rr=output_rr;output_eligible=0;
  // A stalled return owns its bank's QA until the output stage accepts it.
  for(oi=0;oi<8;oi=oi+1)
   if(pixel_read_pending[oi]&&pv[oi]&&!i0910p_ready[oi])bank_selected[pixel_read_slot[oi]]=1;
  for(oi=0;oi<8;oi=oi+1)begin
   schedule_slot[oi]=0;schedule_pixel[oi]=0;chosen=-1;
   if(!pixel_read_pending[oi]||!pv[oi]||i0910p_ready[oi])begin
    for(oj=0;oj<8;oj=oj+1)begin
     os=(output_rr+oj)&7;
     if(chosen<0&&slot_valid[os]&&slot_complete[os]&&!frame_fail[slot_frame[os]]&&!bank_selected[os]&&
      (slot_visible[os]&~slot_sent[os]&~slot_reserved[os])!=0)chosen=os;
    end
    if(chosen>=0)begin
     output_eligible=slot_visible[chosen]&~slot_sent[chosen]&~slot_reserved[chosen];
     schedule_valid[oi]=1;schedule_slot[oi]=chosen;schedule_pixel[oi]=m09_first_pixel(output_eligible);
     bank_selected[chosen]=1;next_output_rr=chosen+1;
    end
   end
  end
 end
 always @*begin
  free_frame=-1;command_frame=-1;event_frame=-1;free_lane=-1;free_slot=-1;finish_lane=-1;fetch_lane=-1;free_bg=-1;
  for(i=0;i<4;i=i+1)begin
   if(!frame_valid[i]&&free_frame<0)free_frame=i;
   if(frame_valid[i]&&fe[i]==cp[175:144]&&fl[i]==cp[79:48]&&ft[i]==cp[207:176])command_frame=i;
   if(frame_valid[i]&&frame_config[i]&&fe[i]==ep[31:0]&&fl[i]==ep[63:32]&&ft[i]==ep[95:64])event_frame=i;
  end
  for(i=0;i<48;i=i+1)begin
   if(lane_idle[i]&&!lane_start[i]&&!lease_pending[i]&&free_lane<0)free_lane=i;
   if(finish_request[i]&&finish_lane<0)finish_lane=i;
   k=(fetch_rr+i)%48;if(fetch_valid[k]&&fetch_lane<0)fetch_lane=k;
  end
  for(i=0;i<8;i=i+1)begin
   if(!slot_valid[i]&&free_slot<0)free_slot=i;
   if(!bg_valid[i]&&free_bg<0)free_bg=i;
  end
  all_idle=&lane_idle;
  cancel_lane=0;for(i=0;i<48;i=i+1)cancel_lane[i]=flushing||frame_fail[lane_frame[i]];
  frame_busy=0;error_frame=-1;
  for(i=0;i<48;i=i+1)if(!lane_idle[i]||lane_start[i])frame_busy[lane_frame[i]]=1;
  for(i=0;i<8;i=i+1)begin if(slot_valid[i])frame_busy[slot_frame[i]]=1;if(bg_valid[i])frame_busy[bg_frame[i]]=1;end
  if(state!=WAIT)frame_busy[job_frame]=1;
  for(i=0;i<4;i=i+1)if(frame_valid[i]&&frame_fail[i]&&!frame_reported[i]&&error_frame<0)error_frame=i;
 end
 task read_object;
 input [31:0] e,l,t;input [15:0] obj;input [63:0] addr;input [31:0] bytes;input [3:0] next_state;
 begin
  request<={8'b0,bytes,addr,obj,8'd0,txn,t,l,e};rv<=1;state<=REQ;after_read<=next_state;
  re<=e;rl<=l;rt<=t;object_id<=obj;read_bits<=bytes*8;expected_offset<=0;buffer<=0;read_bad<=0;read_eop<=0;read_terminal<=0;
 end endtask
 task report_error;
 input [1:0] f;input [7:0] status;
 begin frame_fail[f]<=1;error_code[f]<=status;end endtask
 // Each slot has exactly one lane owner and one scheduled read per cycle.
 genvar pb;
 generate for(pb=0;pb<8;pb=pb+1)begin:pixel_banks
  reg ren;reg[7:0] raddr;integer port;
  wire[5:0] owner=slot_lane[pb];
  wire wen=rst_n&&slot_valid[pb]&&pixel_valid[owner]&&lane_slot[owner]==pb&&!frame_fail[lane_frame[owner]]&&!flushing;
  always @*begin
   ren=0;raddr=0;
   for(port=0;port<8;port=port+1)if(schedule_valid[port]&&schedule_slot[port]==pb)begin ren=1;raddr=schedule_pixel[port];end
  end
  skegs_sram #(.WIDTH(64),.DEPTH(256),.AW(8),.PW(64),.PD(128),.PA(7)) store(
   .clk(clk),.re(rst_n&&ren),.ra(raddr),.q(pixel_bank_q[pb]),.we(wen),
   .wa(pixel_index[owner*8+:8]),.d(pixel_data[owner*64+:64]));
 end endgenerate
 integer si,sj,sk,hit;
 always @(posedge clk)begin
  if(!rst_n)begin
   key_cache_valid<=0;cancel_floor_valid<=0;cancel_epoch_floor<=0;state<=WAIT;rv<=0;txn<=0;frame_valid<=0;frame_sort<=0;frame_fail<=0;frame_reported<=0;frame_config<=0;
   slot_valid<=0;slot_complete<=0;bg_valid<=0;pv<=0;pixel_read_pending<=0;output_rr<=0;paused<=0;flushing<=0;flush_seen<=0;flush_ack<=0;
   gate_owner_valid<=0;gate_color_valid<=0;loaded_keep<=15;job_fetch_seq<=0;gate_expected<=0;lane_start<=0;finish_grant<=0;gid_valid<=0;out_event_valid<=0;yield_report<=0;frame_done<=0;cycles<=0;fetch_rr<=0;lease_pending<=0;read_eop<=0;read_terminal<=0;
   for(si=0;si<4;si=si+1)begin written[si]<=0;tile_seen[si]<=0;fw[si]<=1;fh[si]<=1;end
   for(si=0;si<48;si=si+1)begin lane_frame[si]<=0;lane_tile[si]<=0;lane_count[si]<=0;end
  end else begin
   cycles<=cycles+1;lane_start<=0;
   for(si=0;si<48;si=si+1)if(lane_start[si])key_cache_valid[si]<=0;
   if(flush_valid)begin key_cache_valid<=0;end
finish_grant<=0;gid_valid<=0;frame_done<=0;flush_ack<=0;
   if(out_event_valid&&event_space)out_event_valid<=0;
   if(!flush_valid)flush_seen<=0;
   if(flush_valid&&!flush_seen)begin cancel_floor_valid<=1;cancel_epoch_floor<=flush_epoch;flushing<=1;paused<=1;flush_seen<=1;frame_fail<=frame_valid;for(si=0;si<4;si=si+1)error_code[si]<=6;end
   if(finish_lane>=0&&free_slot>=0&&!finish_grant[finish_lane]&&!flushing)begin
    finish_grant[finish_lane]<=1;lane_slot[finish_lane]<=free_slot;slot_valid[free_slot]<=1;slot_complete[free_slot]<=0;
    lease_pending[finish_lane]<=1;
    slot_origin_x[free_slot]<=lane_origin_x[finish_lane];slot_origin_y[free_slot]<=lane_origin_y[finish_lane];
    slot_frame[free_slot]<=lane_frame[finish_lane];slot_tile[free_slot]<=lane_tile[finish_lane];slot_lane[free_slot]<=finish_lane;
    slot_visible[free_slot]<=0;slot_sent[free_slot]<=0;slot_ack[free_slot]<=0;slot_reserved[free_slot]<=0;slot_acked[free_slot]<=0;slot_expected[free_slot]<=0;
   end
   for(si=0;si<48;si=si+1)begin
    if(failure[si*8+:8]!=0&&!lane_idle[si])report_error(lane_frame[si],failure[si*8+:8]);
    if(pixel_valid[si]&&!frame_fail[lane_frame[si]]&&!flushing)begin
     // Data written only by the explicitly owned slot bank.
     slot_visible[lane_slot[si]][pixel_index[si*8+:8]]<=1;
     slot_expected[lane_slot[si]]<=slot_expected[lane_slot[si]]+1;
    end
    if(lane_done[si])begin
     for(sj=0;sj<8;sj=sj+1)if(slot_valid[sj]&&slot_lane[sj]==si&&!slot_complete[sj])slot_complete[sj]<=1;
    end
   end
   output_rr<=next_output_rr;
   for(si=0;si<8;si=si+1)begin
    if(pv[si]&&i0910p_ready[si])begin
     pv[si]<=0;slot_sent[pp_slot[si]][pp_index[si]]<=1;slot_reserved[pp_slot[si]][pp_index[si]]<=0;
    end
    if(pixel_read_pending[si]&&(!pv[si]||i0910p_ready[si]))begin
     pp[si]<={pixel_read_header[si][200:192],pixel_bank_q[pixel_read_slot[si]],pixel_read_header[si][127:0]};
     pv[si]<=1;pixel_read_pending[si]<=0;pp_slot[si]<=pixel_read_slot[si];pp_index[si]<=pixel_read_index[si];
    end
    if(schedule_valid[si])begin
     sk=schedule_slot[si];pick=schedule_pixel[si];
     x=slot_origin_x[sk]+pick%16;y=slot_origin_y[sk]+pick/16;pixeladdr=y*fw[slot_frame[sk]]+x;
     pixel_read_header[si]<={8'b0,(pixeladdr==fw[slot_frame[sk]]*fh[slot_frame[sk]]-1),64'b0,pixeladdr[31:0],ft[slot_frame[sk]],fl[slot_frame[sk]],fe[slot_frame[sk]]};
     pixel_read_index[si]<=pick;pixel_read_slot[si]<=sk;pixel_read_pending[si]<=1;slot_reserved[sk][$unsigned(pick)]<=1;
    end
    if(slot_valid[si]&&slot_complete[si]&&slot_acked[si]==slot_expected[si]&&slot_sent[si]==slot_visible[si]&&slot_reserved[si]==0)slot_valid[si]<=0;
    if(slot_valid[si]&&frame_fail[slot_frame[si]]&&slot_reserved[si]==0&&slot_ack[si]==slot_sent[si]&&lane_idle[slot_lane[si]])slot_valid[si]<=0;
   end
   if(i1009e_valid)begin
    aepoch=i1009e_payload[31:0];alocal=i1009e_payload[63:32];atask=i1009e_payload[95:64];acount=i1009e_payload[167:136];aref=i1009e_payload[231:168];
    ack_slot=-1;ack_bg=-1;ack_pixel=-1;
    for(si=0;si<8;si=si+1)begin
     if(slot_valid[si]&&fe[slot_frame[si]]==aepoch&&fl[slot_frame[si]]==alocal&&ft[slot_frame[si]]==atask)begin
      if(aref>=fi[slot_frame[si]]&&(aref-fi[slot_frame[si]])%8==0)begin
       pixeladdr=(aref-fi[slot_frame[si]])/8;tw=(fw[slot_frame[si]]+15)>>4;
       x=pixeladdr%fw[slot_frame[si]];y=pixeladdr/fw[slot_frame[si]];
       if((y/16)*tw+x/16==slot_tile[si])begin ack_slot=si;ack_pixel=(y%16)*16+x%16;end
      end
     end
     if(bg_valid[si]&&fe[bg_frame[si]]==aepoch&&fl[bg_frame[si]]==alocal&&ft[bg_frame[si]]==atask&&aref>=fi[bg_frame[si]]&&(aref-fi[bg_frame[si]])%8==0)begin
      pixeladdr=(aref-fi[bg_frame[si]])/8;tw=(fw[bg_frame[si]]+15)>>4;x=pixeladdr%fw[bg_frame[si]];y=pixeladdr/fw[bg_frame[si]];
      if((y/16)*tw+x/16==bg_tile[si])begin ack_bg=si;ack_pixel=(y%16)*16+x%16;end
     end
    end
    if(i1009e_payload[127:96]==13)begin
     if(ack_slot>=0)begin
      if(i1009e_payload[135:128]!=0)begin
       report_error(slot_frame[ack_slot],i1009e_payload[135:128]);
       // A failed write is terminal too. Release its accepted segment while
       // never adding failed pixels to the successful frame count.
       for(sj=0;sj<16;sj=sj+1)if(sj<acount&&ack_pixel+sj<256&&
        (ack_pixel%16)+sj<16&&slot_sent[ack_slot][ack_pixel+sj])slot_ack[ack_slot][$unsigned(ack_pixel+sj)]<=1;
      end
      else begin
       hit=0;
       if(acount<1||acount>16||(ack_pixel%16)+acount>16)hit=1;
       for(sj=0;sj<16;sj=sj+1)if(sj<acount&&(!slot_sent[ack_slot][ack_pixel+sj]||slot_ack[ack_slot][ack_pixel+sj]))hit=1;
       if(hit)report_error(slot_frame[ack_slot],2);
       else begin for(sj=0;sj<16;sj=sj+1)if(sj<acount)slot_ack[ack_slot][$unsigned(ack_pixel+sj)]<=1;
       slot_acked[ack_slot]<=slot_acked[ack_slot]+acount;written[slot_frame[ack_slot]]<=written[slot_frame[ack_slot]]+acount;end
      end
     end else if(ack_bg>=0)begin
      if(i1009e_payload[135:128]!=0)begin report_error(bg_frame[ack_bg],i1009e_payload[135:128]);bg_valid[ack_bg]<=0;end
      else begin
       hit=0;mask=bg_ack[ack_bg];
       if(acount<1||acount>16||(ack_pixel%16)+acount>16)hit=1;
       for(sj=0;sj<16;sj=sj+1)if(sj<acount)begin
        if(ack_pixel+sj>=256||mask[ack_pixel+sj]||x+sj>=fw[bg_frame[ack_bg]]||y>=fh[bg_frame[ack_bg]])hit=1;
        mask[ack_pixel+sj]=1;
       end
       if(hit)report_error(bg_frame[ack_bg],2);
       else begin
        bg_ack[ack_bg]<=mask;written[bg_frame[ack_bg]]<=written[bg_frame[ack_bg]]+acount;
        pick=0;for(sj=0;sj<256;sj=sj+1)if(mask[sj])pick=pick+1;
        if(pick==bg_count[ack_bg])bg_valid[ack_bg]<=0;
       end
      end
     end
    end
   end
   if(error_frame>=0&&!out_event_valid)begin
    out_event_valid<=1;out_event<={64'b0,written[error_frame],error_code[error_frame],32'd13,ft[error_frame],fl[error_frame],fe[error_frame]};frame_reported[error_frame]<=1;
   end
   hit=0;
   for(si=0;si<4;si=si+1)begin
    if(frame_valid[si]&&frame_fail[si]&&frame_reported[si]&&!frame_busy[si]&&!out_event_valid&&error_frame<0&&!hit)begin
     hit=1;
     out_event_valid<=1;out_event<={fi[si],32'hffffffff,8'd6,32'd13,ft[si],fl[si],fe[si]};frame_valid[si]<=0;frame_config[si]<=0;
    end
    if(frame_valid[si]&&frame_config[si]&&!frame_fail[si]&&!i1009e_valid&&!flush_valid&&!flushing&&frame_sort[si]&&written[si]==fw[si]*fh[si]&&tile_seen[si]==((fw[si]+15)/16)*((fh[si]+15)/16))begin frame_done[si]<=1;frame_valid[si]<=0;end
   end
   if(paused&&!yield_report&&(&lane_drained)&&state==WAIT&&!out_event_valid&&!flushing&&error_frame<0)begin
    out_event_valid<=1;out_event<={64'b0,32'd3,8'b0,32'd16,yield_tag};yield_report<=1;
   end
   if(!out_event_valid&&!cmd_take&&!event_take&&error_frame<0&&!hit&&!(paused&&!yield_report)&&!flushing)begin
    pick=-1;for(si=0;si<48;si=si+1)if(lease_pending[si]&&pick<0)pick=si;
    if(pick>=0)begin out_event_valid<=1;out_event<={lane_descriptor[pick],lane_count[pick],8'b0,32'd17,lane_identity[pick]};lease_pending[pick]<=0;end
   end
   if(flushing&&all_idle&&state==WAIT&&slot_valid==0&&bg_valid==0&&pv==0&&pixel_read_pending==0)begin flush_ack<=1;flushing<=0;frame_valid<=0;end
   case(state)
    WAIT:begin
     if(cmd_take)begin
      if(cp[7:0]==10)begin paused<=1;yield_report<=0;yield_tag<={cp[207:176],cp[79:48],cp[175:144]};end
      else if(cp[7:0]==11||cp[7:0]==13)begin paused<=0;yield_report<=0;end
      else if(cp[7:0]==9)begin
       if(command_frame>=0)report_error(command_frame,6);
       else begin out_event_valid<=1;out_event<={64'b0,32'hffffffff,8'd6,32'd13,cp[207:176],cp[79:48],cp[175:144]};end
      end
      else if(cp[7:0]==5&&command_frame>=0)report_error(command_frame,2);
      else if(cp[7:0]==5&&free_frame>=0)begin
       job_frame<=free_frame;fe[free_frame]<=cp[175:144];fl[free_frame]<=cp[79:48];ft[free_frame]<=cp[207:176];
       frame_valid[free_frame]<=1;frame_config[free_frame]<=0;frame_fail[free_frame]<=0;frame_reported[free_frame]<=0;
       frame_sort[free_frame]<=0;written[free_frame]<=0;tile_seen[free_frame]<=0;frame_refs[free_frame]<=0;
       read_object(cp[175:144],cp[79:48],cp[207:176],16'h0900,cp[345:282],64,CONFIG);
      end else if(command_frame>=0)report_error(command_frame,2);
     end else if(event_take&&stale_event)begin
      // Obsolete task: no frame index, descriptor read or new error event.
      // Future unknown tags still wait for their legitimate frame command.
     end else if(event_take)begin
      job_frame<=event_frame;tile_event<=ep;
      if(ep[135:128]!=0)report_error(event_frame,ep[135:128]);
      else if(ep[127:96]==9)begin
       if(ep[167:136]!=frame_refs[event_frame]||tile_seen[event_frame]!=((fw[event_frame]+15)/16)*((fh[event_frame]+15)/16))report_error(event_frame,2);
       else begin frame_sort[event_frame]<=1;out_event_valid<=1;out_event<=ep;end
      end
      else if(ep[127:96]==17)begin
       job_lane<=free_lane;read_object(ep[31:0],ep[63:32],ep[95:64],16'd17,ep[231:168],32,DESC);
      end else report_error(event_frame,2);
     end else if(fetch_lane>=0&&!flushing)begin
      job_fetch_seq<=fetch_index[fetch_lane*32+:32];job_lane<=fetch_lane;job_frame<=lane_frame[fetch_lane];fetch_rr<=fetch_lane==47?0:fetch_lane+1;
      key_cache_read<=key_fetch_hit;
      if(key_fetch_hit)begin
       read_bad<=0;state<=KEY_FETCH_Q;
      end else begin
       key_fetch_first<=fetch_index[fetch_lane*32+:32];
       key_fetch_count<=lane_count[fetch_lane]-fetch_index[fetch_lane*32+:32]<8?
        lane_count[fetch_lane]-fetch_index[fetch_lane*32+:32]:8;
       read_object(fe[lane_frame[fetch_lane]],fl[lane_frame[fetch_lane]],ft[lane_frame[fetch_lane]],16'd9,
        lane_base[fetch_lane]+8*fetch_index[fetch_lane*32+:32],
        8*(lane_count[fetch_lane]-fetch_index[fetch_lane*32+:32]<8?
          lane_count[fetch_lane]-fetch_index[fetch_lane*32+:32]:8),KEY);
      end
     end
    end
    REQ:begin
     if(rv&&i0910r_ready)begin rv<=0;state<=READ;end
     else if(flushing)begin
      // No external handshake occurred: retire only the internal fetch.
      rv<=0;state<=WAIT;
      if(after_read==KEY||after_read==COLOR)begin loaded_gid<=0;loaded_color<=0;gid_valid[job_lane]<=1;end
     end
    end
    READ:begin
     // EOP alone does not close ownership. M10 emits a separate terminal
     // event, also on successful reads; it may be delayed behind image ACKs.
     if(read_eop&&read_terminal)begin state<=after_read==KEY?COLOR_PROBE:after_read;txn<=txn+1;end
     if(i1009d_valid&&i1009d_ready&&!read_eop)begin
     if(i1009d_payload[31:0]!=re||i1009d_payload[63:32]!=rl||i1009d_payload[95:64]!=rt||
      i1009d_payload[127:96]!=txn||i1009d_payload[143:128]!=object_id||i1009d_payload[175:144]!=expected_offset||
      i1009d_payload[183:176]!=(read_bits-expected_offset>=128?128:read_bits-expected_offset)||
      i1009d_payload[184]!=(expected_offset==0)||i1009d_payload[185]!=(expected_offset+i1009d_payload[183:176]==read_bits)||i1009d_payload[193:186]!=0)begin
      report_error(job_frame,i1009d_payload[193:186]!=0?i1009d_payload[193:186]:8'd2);
      read_bad<=1;
     end
     buffer[expected_offset+:128]<=i1009d_payload[321:194];expected_offset<=expected_offset+i1009d_payload[183:176];
     if(i1009d_payload[185])read_eop<=1;
     end
    end
    DRAIN:if(!i1009d_valid)begin
     // Terminal error guarantees no new producer beats. Consume any beat
     // already held at this boundary before returning the read ownership.
     state<=WAIT;txn<=txn+1;
     if(after_read==KEY||after_read==COLOR)begin loaded_gid<=0;loaded_color<=0;gid_valid[job_lane]<=1;end
    end
    CONFIG:begin
     if(read_bad||buffer[31:0]!=32'h4d303931||buffer[63:32]!=1||buffer[79:64]==0||buffer[95:80]==0||
      ((buffer[79:64]+15)/16)*((buffer[95:80]+15)/16)>16384||buffer[127:96]>65535||buffer[127:96]==0)report_error(job_frame,2);
     else begin
      fw[job_frame]<=buffer[79:64];fh[job_frame]<=buffer[95:80];fn[job_frame]<=buffer[127:96];fs[job_frame]<=buffer[191:128];fi[job_frame]<=buffer[255:192];fb[job_frame]<=buffer[303:256];
      frame_config[job_frame]<=1;frame_sort[job_frame]<=0;written[job_frame]<=0;tile_seen[job_frame]<=0;frame_refs[job_frame]<=0;
     end state<=WAIT;
    end
    DESC:begin
     if(read_bad||buffer[31:17]!=0||buffer[16]!=(buffer[63:32]==0)||
      (buffer[63:32]==0&&buffer[127:64]!=0)||(buffer[63:32]!=0&&buffer[127:64]==0)||
      buffer[191:160]!=fe[job_frame]||buffer[223:192]!=fl[job_frame]||buffer[255:224]!=ft[job_frame]||buffer[63:32]!=tile_event[167:136]||buffer[15:0]>=((fw[job_frame]+15)/16)*((fh[job_frame]+15)/16))begin report_error(job_frame,2);state<=WAIT;end
     else if(({1'b0,frame_refs[job_frame]}+{1'b0,buffer[63:32]})>33'h0ffffffff)begin report_error(job_frame,7);state<=WAIT;end
     else if(buffer[63:32]==0&&!sample_tile_selected(buffer[15:0]))begin
      // Empty unrequested Tiles own no key range and generate no pixels in
      // the explicit sample build. Tile accounting still follows real M08.
      tile_seen[job_frame]<=tile_seen[job_frame]+1;state<=WAIT;
     end else if(buffer[63:32]==0)begin
      if(free_bg>=0)begin
       tw=(fw[job_frame]+15)/16;x=(buffer[15:0]%tw)*16;y=(buffer[15:0]/tw)*16;
       npix=(fw[job_frame]-x<16?fw[job_frame]-x:16)*(fh[job_frame]-y<16?fh[job_frame]-y:16);
       job_bg<=free_bg;bg_valid[free_bg]<=1;bg_ack[free_bg]<=0;bg_frame[free_bg]<=job_frame;bg_tile[free_bg]<=buffer[15:0];bg_count[free_bg]<=npix;bg_addr[free_bg]<=fi[job_frame]+8*(y*fw[job_frame]+x);
       request<={8'b0,({23'b0,npix}<<3),fi[job_frame]+64'd8*(y*fw[job_frame]+x),16'd13,8'd2,txn,ft[job_frame],fl[job_frame],fe[job_frame]};rv<=1;state<=BGFILL;
       tile_seen[job_frame]<=tile_seen[job_frame]+1;
      end
     end else begin
      tw=(fw[job_frame]+15)>>4;lane_origin_x[job_lane]<=(buffer[15:0]%tw)*16;lane_origin_y[job_lane]<=(buffer[15:0]/tw)*16;
      lane_frame[job_lane]<=job_frame;lane_tile[job_lane]<=buffer[15:0];lane_count[job_lane]<=buffer[63:32];lane_base[job_lane]<=buffer[127:64];lane_offset[job_lane]<=buffer[159:128];lane_start[job_lane]<=1;
      lane_descriptor[job_lane]<=tile_event[231:168];
      lane_identity[job_lane]<=tile_event[95:0];
      tile_seen[job_frame]<=tile_seen[job_frame]+1;frame_refs[job_frame]<=frame_refs[job_frame]+buffer[63:32];state<=WAIT;
     end
    end
    BGFILL:begin
     if(rv&&i0910r_ready)begin rv<=0;txn<=txn+1;state<=WAIT;end
     else if(flushing)begin rv<=0;bg_valid[job_bg]<=0;state<=WAIT;end
    end
    KEY_FETCH_Q:begin
     buffer<=key_cache_q>>(64*(job_fetch_seq-key_cache_first[job_lane]));
     state<=COLOR_PROBE;
    end
    COLOR_PROBE:state<=KEY;
    KEY:begin
     key_gid<=buffer[15:0];loaded_keep<=15;
     if(!key_cache_read&&!read_bad&&!frame_fail[job_frame]&&!flushing&&!flush_valid)begin
      key_cache_valid[job_lane]<=1;
      key_cache_first[job_lane]<=key_fetch_first;key_cache_count[job_lane]<=key_fetch_count;
     end
     if(read_bad||frame_fail[job_frame])begin loaded_gid<=0;loaded_color<=0;gid_valid[job_lane]<=1;state<=WAIT;end
     else if(buffer[17:0]>=fn[job_frame]||buffer[17:16]!=0||buffer[63:50]!=lane_tile[job_lane])begin report_error(job_frame,1);loaded_gid<=0;loaded_color<=0;gid_valid[job_lane]<=1;state<=WAIT;end
     else if(color_cache_hit)begin
      if(1)begin
       if(gate_can_accept_owner&&gate_input_ready)state<=WAIT;
      end else begin loaded_gid<=buffer[15:0];loaded_color<=color_rgb_value;gid_valid[job_lane]<=1;state<=WAIT;end
     end else begin color_read_generation<=color_current_generation;read_object(fe[job_frame],fl[job_frame],ft[job_frame],16'd8,fs[job_frame]+48*buffer[15:0],32,COLOR);end
    end
    COLOR:begin
     loaded_gid<=key_gid;loaded_color<=buffer[143:96];
     state<=WAIT;
     if(1&&color_success)begin
      gate_color<=buffer[143:96];gate_color_valid<=1;
     end else begin loaded_keep<=15;gid_valid[job_lane]<=1;
      if(1)begin gate_owner_valid<=0;gate_color_valid<=0;end
     end
     if(cache_stale)report_error(job_frame,2);
    end
   endcase
   // One owned gate result may retire while the read sequencer works on
   // a different lane. Shared publication bus has one explicit winner.
   if(1&&state==DRAIN&&!i1009d_valid&&after_read==COLOR)begin gate_owner_valid<=0;gate_color_valid<=0;end
   if(gate_publish)begin
    loaded_gid<=gate_gid;loaded_color<=gate_cancel?48'b0:gate_color;
    loaded_keep<=(gate_cancel||gate_color[14:10]==31||gate_color[30:26]==31||gate_color[46:42]==31)?4'hf:gate_keep;
    if(!gate_cancel&&gate_output_tag!=gate_expected)begin loaded_keep<=15;report_error(gate_frame,2);end
    gid_valid[gate_lane]<=1;gate_owner_valid<=0;gate_color_valid<=0;
   end
   if(gate_start&&gate_input_ready)begin
    gate_owner_valid<=1;gate_color_valid<=gate_hit_start;gate_frame<=job_frame;gate_lane<=job_lane;
    gate_gid<=state==KEY?buffer[15:0]:key_gid;gate_expected<=gate_tag;
    if(gate_hit_start)gate_color<=color_rgb_value;
   end
   // An error completion may truncate a read; waiting for an EOP data beat
   // would prevent the very cancellation drain acknowledged to M10.
   if(read_event)begin
    read_terminal<=1;
    if(i1009e_payload[135:128]!=0||i1009e_payload[167:136]!=request[247:216])begin
     report_error(job_frame,i1009e_payload[135:128]!=0?i1009e_payload[135:128]:8'd2);
     read_bad<=1;state<=DRAIN;rv<=0;
    end
   end
  end
 end
endmodule

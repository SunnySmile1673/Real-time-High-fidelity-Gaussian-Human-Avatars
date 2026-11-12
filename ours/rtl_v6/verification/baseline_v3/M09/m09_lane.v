// Fixed V7 T3_Q500 production module; see external release documentation.
module m09_lane #(parameter EXTERNAL_BLEND=0,parameter ALPHA_FORMAT=1,parameter SUBTILE_GATE=0,parameter SAMPLE_TILE_COUNT=0,parameter [511:0]SAMPLE_TILE_IDS=0)(
 input clk,rst_n,input start,input [31:0] epoch,local_id,task_id,
 input [15:0] tile,width,height,input [31:0] count,input [47:0] background,
 input pause,cancel,output idle,output drained,output reg done,output reg [7:0] failure,
 output finish_request,input finish_grant,
 output fetch_valid,input fetch_ready,output [31:0] fetch_index,
 input gid_valid,output gid_ready,input [15:0] gid,input [47:0] color,input[3:0]keep_mask,
 output req_valid,input req_ready,output [223:0] req_payload,
 input rsp_valid,output rsp_ready,input [217:0] rsp_payload,
 output pixel_valid,input pixel_ready,output [7:0] pixel_index,output [63:0] pixel_data,
 output reg [31:0] issued,committed,stall_busy,stall_credit,
 output blend_valid,input blend_ready_external,
 output [96+12+9+75-1:0] blend_payload,
 input blend_result_valid,output blend_result_ready,
 input [96+12+9+76-1:0] blend_result,input blend_empty);
 reg [3:0] state;localparam IDLE=0,INIT=1,RUN=2,FINISH_WAIT=3,FINISH=4,DRAIN=5,COMPLETE=6;
 reg [31:0] ep,loc,taskid,total,seq;reg [15:0] tid,w,h,generation;
 localparam CTW=96+12+9;
 reg [47:0] bg;reg [CTW-1:0] ct[0:255];
 reg [255:0] active,busy,pending,visible;reg [7:0] init_pixel,final_pixel;
 reg [63:0] wait_valid;reg [127:0] wait_meta[0:63];
 reg [15:0] current_gid,next_gid;reg [47:0] current_color,next_color;reg have_gid,fetching,next_valid;
 reg[3:0]next_keep;
 function automatic[255:0]expand_keep;
 input[3:0]m;integer p;begin for(p=0;p<256;p=p+1)expand_keep[p]=m[{p[7],p[3]}];end
 endfunction
 reg [6:0] outstanding;reg holding;reg [7:0] selected;
 reg [223:0] request;reg [31:0] requested_seq;
 wire [7:0] rp=rsp_payload[119:112];
 wire matching=wait_valid[rp[5:0]]&&!wait_meta[rp[5:0]][121]&&wait_meta[rp[5:0]][7:0]==rp&&
  wait_meta[rp[5:0]][39:8]==rsp_payload[159:128]&&wait_meta[rp[5:0]][55:40]==rsp_payload[175:160]&&
  rsp_payload[31:0]==ep&&rsp_payload[63:32]==loc&&rsp_payload[95:64]==taskid&&
  rsp_payload[111:96]==tid&&rsp_payload[127:120]==0&&rsp_payload[191:176]==generation;
 wire br,bv;wire [7:0] bt;wire [CTW-1:0] bc;wire [63:0] rgba;wire bs,bskip,be,bfinish,bempty;
 wire final_mode=state==FINISH||state==COMPLETE;
 wire valid_result=rsp_valid&&matching;
 wire safe_bypass=0&&state==RUN&&!pause&&!cancel&&failure==0&&valid_result&&rsp_payload[217:210]==0&&rsp_payload[209]&&
 (ALPHA_FORMAT==1?rsp_payload[207:192]<=16'hffdf:(!rsp_payload[207]&&rsp_payload[207:192]<=16'h3f7f))&&
 ct[rp][CTW-1:96]<={1'b0,8'h7f,{(12){1'b0}}}&&
 ct[rp][31:0]<=32'h3f800000&&ct[rp][63:32]<=32'h3f800000&&ct[rp][95:64]<=32'h3f800000&&
 wait_meta[rp[5:0]][71:56]<=16'h3c00&&wait_meta[rp[5:0]][87:72]<=16'h3c00&&wait_meta[rp[5:0]][103:88]<=16'h3c00;
 wire bypass_retire=safe_bypass&&rsp_valid&&rsp_ready;



 wire[31:0]v5_bypass_retired=0,v5_normal_retired=0,v5_discarded=0;

 wire submit=final_mode?(state==FINISH&&visible[final_pixel]&&!busy[final_pixel]):(valid_result&&!safe_bypass&&state!=DRAIN&&rsp_payload[217:210]==0);
 wire [7:0] bp=final_mode?final_pixel:rp;
 wire accepted=submit&&br;
 wire final_commit=bv&&final_mode;
 wire blend_ready=final_mode?pixel_ready:1'b1;
 assign blend_valid=submit;
 assign blend_payload={final_mode,rsp_payload[208],rsp_payload[209],rsp_payload[207:192],
  (final_mode?bg:wait_meta[rp[5:0]][103:56]),ct[bp],bp};
 assign blend_result_ready=blend_ready;
 generate if(EXTERNAL_BLEND!=0)begin:external_blend
  assign br=blend_ready_external;assign bv=blend_result_valid;
  assign {bfinish,be,bskip,bs,rgba,bc,bt}=blend_result;
  assign bempty=blend_empty;
 end else begin:internal_blend
 m09_blend #(.ALPHA_FORMAT(ALPHA_FORMAT)) blend(.clk(clk),.rst_n(rst_n),.in_valid(submit),.in_ready(br),.in_tag(bp),
  .finish(final_mode),.negative_q(rsp_payload[208]),.low_alpha(rsp_payload[209]),
  .alpha(rsp_payload[207:192]),.rgb(final_mode?bg:wait_meta[rp[5:0]][103:56]),.ct(ct[bp]),
  .out_valid(bv),.out_ready(blend_ready),.out_tag(bt),.out_ct(bc),.rgba(rgba),.out_stop(bs),.out_skip(bskip),.out_error(be),.out_finish(bfinish),.empty(bempty));
 end endgenerate
 assign pixel_valid=bv&&final_mode;assign pixel_data=rgba;assign pixel_index=bt;
 assign rsp_ready=state==DRAIN?1'b1:(!matching||safe_bypass||br);
 assign req_valid=holding;assign req_payload=request;
 assign idle=state==IDLE;assign drained=(outstanding==0&&!holding&&!fetching&&!have_gid);
 assign finish_request=state==FINISH_WAIT;
 assign fetch_valid=state==RUN&&!next_valid&&!fetching&&(have_gid?seq+1:seq)<total&&!pause&&!cancel&&failure==0&&active!=0;
 assign fetch_index=have_gid?seq+1:seq;
 assign gid_ready=fetching;
 integer i,x,y,tw,pick,sample_i;
 // Optional output Tile window. Zero count is the original full-render build.
 // Selected Tiles still process every visible pixel and every sorted Gaussian.
 reg tile_selected;
 always @*begin
  tile_selected=(SAMPLE_TILE_COUNT==0);
  for(sample_i=0;sample_i<SAMPLE_TILE_COUNT;sample_i=sample_i+1)
   if(tid==SAMPLE_TILE_IDS[sample_i*16+:16])tile_selected=1'b1;
 end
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
 wire [63:0] occupied=wait_valid|(holding?(64'd1<<selected[5:0]):64'b0);
 wire [255:0] eligible=pending&active&~busy&{4{~occupied}};
 always @*begin
  pick=(state==RUN&&eligible!=0)?{24'b0,m09_first_pixel(eligible)}:-1;
  tw=(w+15)>>4;x=(tid%tw)*16+init_pixel[3:0];y=(tid/tw)*16+init_pixel[7:4];
 end
 wire req_fire=holding&&req_ready;
 wire commit=bv&&blend_ready&&!bfinish;
 wire return_discard=rsp_valid&&rsp_ready&&matching&&(state==DRAIN||rsp_payload[217:210]!=0);




 always @(posedge clk)begin
  if(!rst_n)begin
   state<=IDLE;generation<=0;holding<=0;wait_valid<=0;busy<=0;active<=0;pending<=0;
   outstanding<=0;done<=0;failure<=0;have_gid<=0;fetching<=0;next_valid<=0;
   issued<=0;committed<=0;stall_busy<=0;stall_credit<=0;w<=1;h<=1;tid<=0;
  end else begin
   done<=0;
   if(start&&state==IDLE)begin
    ep<=epoch;loc<=local_id;taskid<=task_id;tid<=tile;w<=width;h<=height;bg<=background;total<=count;
    seq<=0;init_pixel<=0;state<=INIT;active<=0;visible<=0;busy<=0;wait_valid<=0;outstanding<=0;
    holding<=0;fetching<=0;have_gid<=0;failure<=0;next_valid<=0;
   end
   if(fetch_valid&&fetch_ready)begin fetching<=1;requested_seq<=seq;end
   if(gid_valid&&gid_ready)begin
    fetching<=0;
    if(state!=DRAIN)begin
     if(have_gid||pause)begin next_gid<=gid;next_color<=color;next_keep<=keep_mask;next_valid<=1;end
     else begin current_gid<=gid;current_color<=color;have_gid<=1;pending<=active&(SUBTILE_GATE!=0?expand_keep(keep_mask):{256{1'b1}});end
    end
   end
   if(req_fire)begin
    holding<=0;busy[selected]<=1;pending[selected]<=0;wait_valid[selected[5:0]]<=1;
    wait_meta[selected[5:0]]<={7'b0,1'b1,generation,current_color,current_gid,seq,selected};
    issued<=issued+1;
   end
   // Reserve bit121 for response-seen while its C/T result is in flight.
   // A duplicate result must never enter the arithmetic pipe a second time.
   if(valid_result&&rsp_ready&&!bypass_retire&&state!=DRAIN&&rsp_payload[217:210]==0)wait_meta[rp[5:0]][121]<=1;
   if(commit)begin
    if(!cancel&&failure==0&&state!=DRAIN)ct[bt]<=bc;
    busy[bt]<=0;wait_valid[bt[5:0]]<=0;
    if(bs)active[bt]<=0;
    if(be)failure<=3;
   end
   if(bypass_retire)begin busy[rp]<=0;wait_valid[rp[5:0]]<=0;end
   committed<=committed+(commit?32'd1:32'd0)+(bypass_retire?32'd1:32'd0);
   if(return_discard)begin busy[rp]<=0;wait_valid[rp[5:0]]<=0;end
   // A cancelled response and an older arithmetic commit may retire two
   // distinct wait slots on the same edge; account for both, not their OR.
   outstanding<=outstanding+(req_fire?7'd1:7'd0)-(commit?7'd1:7'd0)-(return_discard?7'd1:7'd0)-(bypass_retire?7'd1:7'd0);
   if(rsp_valid&&rsp_ready&&(!matching||rsp_payload[217:210]!=0))begin
    // Unknown old-generation responses are consumed, but never modify state.
    if(rsp_payload[31:0]==ep&&rsp_payload[63:32]==loc&&rsp_payload[95:64]==taskid&&rsp_payload[191:176]==generation)failure<=!matching?2:rsp_payload[217:210];
   end
   case(state)
    INIT:begin
     ct[init_pixel]<={1'b0,8'h7f,{(12){1'b0}},96'b0};
     active[init_pixel]<=x<w&&y<h&&tile_selected;visible[init_pixel]<=x<w&&y<h&&tile_selected;
     init_pixel<=init_pixel+1;
     if(init_pixel==255)state<=RUN;
    end
    RUN:begin
     if(!have_gid&&next_valid&&!pause)begin current_gid<=next_gid;current_color<=next_color;next_valid<=0;have_gid<=1;pending<=active&(SUBTILE_GATE!=0?expand_keep(next_keep):{256{1'b1}});end
     if(have_gid)begin
      if((pending&active)==0&&!holding)begin have_gid<=0;seq<=seq+1;end
      else if((!holding||req_ready)&&pick>=0&&(outstanding<63||commit))begin
       holding<=1;selected<=pick;
       request<={32'b0,generation,current_gid,seq,8'b0,pick[7:0],tid,taskid,loc,ep};
      end else if(!holding&&pick<0)stall_busy<=stall_busy+1;
      else if(outstanding==64)stall_credit<=stall_credit+1;
     end
     if(!have_gid&&!fetching&&!holding&&seq==total&&outstanding==0)begin state<=FINISH_WAIT;end
     if(active==0&&!holding)begin have_gid<=0;next_valid<=0;seq<=total;end
    end
    FINISH_WAIT:if(finish_grant)begin final_pixel<=0;state<=FINISH;end
    FINISH:begin
     if(!visible[final_pixel]||accepted)begin
      if(visible[final_pixel])busy[final_pixel]<=1;
      if(final_pixel==255)state<=COMPLETE;else final_pixel<=final_pixel+1;
     end
     if(bv&&pixel_ready)busy[bt]<=0;
    end
    COMPLETE:begin
     // Last finish input may still be in the fifteen-stage arithmetic pipe.
     if(bv&&pixel_ready)busy[bt]<=0;
     if(busy==0)begin done<=1;state<=IDLE;generation<=generation+1;end
    end
    DRAIN:begin
     have_gid<=0;next_valid<=0;
     if(!req_ready)holding<=0;
     if(outstanding==0&&!holding&&!fetching&&bempty)begin state<=IDLE;done<=1;generation<=generation+1;end
    end
   endcase
   if(cancel||failure!=0)begin if(state!=IDLE&&state!=DRAIN)state<=DRAIN;end
  end
 end
endmodule

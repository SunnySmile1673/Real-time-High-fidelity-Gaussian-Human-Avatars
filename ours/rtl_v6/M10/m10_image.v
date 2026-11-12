// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_image(
 input wire clk,rst_n,clear,
 input wire cfg_valid,output wire cfg_ready,input wire[511:0]cfg_payload,
 input wire[7:0]pixel_valid,output wire[7:0]pixel_ready,input wire[1607:0]pixel_payload,
 input wire bg_valid,output wire bg_ready,input wire[255:0]bg_payload,
 output reg request_valid,input wire request_ready,output reg[255:0]request_payload,
 output reg[511:0]line_data,output reg[63:0]line_keep,
 input wire response_valid,output wire response_ready,input wire[231:0]response_payload,
 output wire event_valid,input wire event_ready,output wire[231:0]event_payload,
 output reg done_valid,input wire done_ready,output reg[231:0]done_payload,
 output reg fault_valid,input wire fault_ready,output reg[231:0]fault_payload,
 input wire cancel_valid,input wire[95:0]cancel_tag,output reg cancel_busy,
 input wire retire_valid,input wire[95:0]retire_tag,
 output reg[31:0]protocol_errors,input wire cfg_authorized
);
 // DC-compatible known-one test; preserve the original X/Z rejection.
 function dc_bit_is_one;
 input value;
 begin
  case(value)
   1'b1: dc_bit_is_one=1'b1;
   default: dc_bit_is_one=1'b0;
  endcase
 end
 endfunction

 reg[3:0]fv,failed,reported;reg[95:0]ftag[0:3];reg[63:0]base[0:3];
 reg[15:0]width[0:3],height[0:3],tiles_x[0:3];reg[31:0]total[0:3],confirmed[0:3],pending[0:3];reg[47:0]background[0:3];
 // 4 * 16384 tile completion bits; only one allocation consults this RAM.
 reg[7:0]tv;reg[1:0]tf[0:7];reg[13:0]tid[0:7];
 reg[255:0]received[0:7],written[0:7],expected[0:7];
 // Eight banks allow eight pixels of one cache line per clock. A conflict
 // waits, forces the older line out, and retries without losing a pixel.
 reg[2:0]bs[0:7];reg[95:0]btag[0:7];reg[1:0]bf[0:7];reg[63:0]ba[0:7];
 reg[511:0]bd[0:7];reg[7:0]bm[0:7],age[0:7],bstatus[0:7];
 reg[2:0]btile[0:63];reg[7:0]bpos[0:63];reg[31:0]transaction;reg[2:0]reserved;
 reg init_active,init_complete;reg[6:0]init_word;reg[1:0]init_slot;reg[511:0]init_record;
 reg[7:0]force_line;reg arb_bg;
 integer i,j,k,f,slot,free_t,allocate_lane,ack_bank,ack_start,ack_count,ack_end,li,lj;
 integer delta[0:3];reg[3:0]candidate[0:7];reg[255:0]recv_next[0:7];reg[7:0]mask_next[0:7];reg[511:0]data_next[0:7];
 reg[2:0]tile_next[0:63];reg[7:0]pos_next[0:63];
 wire[7:0]qv,qr,ov;reg[7:0]ordy;wire[1607:0]qp;wire[1663:0]ot;
 wire[255:0]rows;wire[127:0]cols;wire[39:0]ql;wire[7:0]divider_ready;
 reg[15:0]lane_width[0:7];reg[6:0]lane_identity[0:7];
 reg[200:0]cp[0:7];reg[31:0]cr[0:7];reg[15:0]cc[0:7];reg[1:0]cf[0:7];reg[7:0]ce[0:7];reg[7:0]cv;
 reg[31:0]linear[0:7],tile_number[0:7];reg[7:0]tile_pixel[0:7];integer cache_bank[0:7],cache_pixel[0:7],tile_hit[0:7];
 reg[63:0]line_address[0:7];reg[7:0]accepted;
 wire bgqv,bgqr;wire[255:0]bgqp;wire[3:0]bgql;
 reg bg_active,bg_error;reg[1:0]bg_frame;reg[255:0]bgcmd;reg[31:0]bg_row,bg_col,bg_x,bg_y,bg_w,bg_h;reg[7:0]bg_sent;
 reg[7:0]bgmask;reg[31:0]bgindex[0:7];reg[31:0]bgrow[0:7],bgcol[0:7];
 wire bgdiv_valid,bgdiv_ready;wire[31:0]bgdiv_row;wire[15:0]bgdiv_col;wire[257:0]bgdiv_tag;
 reg bgdiv_started;
 wire outq_ready;reg outq_valid;reg[231:0]outq_payload;wire[3:0]outq_level;
 m10_fifo #(.W(232),.DEPTH(8)) acknowledgments(clk,rst_n,clear,outq_valid,outq_ready,outq_payload,event_valid,event_ready,event_payload,outq_level);
 m10_fifo #(.W(256),.DEPTH(8)) background_commands(clk,rst_n,clear,bg_valid,bg_ready,bg_payload,bgqv,bgqr,bgqp,bgql);
 assign bgqr=!bg_active&&!bgdiv_started;
 assign cfg_ready=init_complete&&(!fault_valid||fault_ready);
 assign response_ready=1'b1;
 function[15:0]clip;
 input[15:0]x;begin clip=x[15] ? 16'b0 : x>16'h3c00 ? 16'h3c00 : x;end
 endfunction
 function[231:0]event_for;
 input[95:0]tag;input[7:0]status;input[31:0]count;input[63:0]addr;
 begin event_for={addr,count,status,32'd13,tag};end endfunction
 genvar g;
 generate for(g=0;g<8;g=g+1)begin:lanes
 m10_fifo #(.W(201),.DEPTH(16)) input_pixels(clk,rst_n,clear,pixel_valid[g],pixel_ready[g],pixel_payload[g*201+:201],qv[g],qr[g],qp[g*201+:201],ql[g*5+:5]);
 assign qr[g]=divider_ready[g];
 m10_pixel_divider #(.TAG_W(208)) divide(clk,rst_n,clear,qv[g],divider_ready[g],qp[g*201+96+:32],lane_width[g],{lane_identity[g],qp[g*201+:201]},ov[g],ordy[g],rows[g*32+:32],cols[g*16+:16],ot[g*208+:208]);
 end endgenerate
 // Background is a rectangular Tile, never a contiguous memset across rows.
 // Only the input lanes use the pipelined divider. BG dimensions are decoded
 // once by a bounded 32-cycle restoring divider below.
 reg[31:0]bg_num,bg_quot;reg[16:0]bg_rem;reg[5:0]bg_step;reg[15:0]bg_den;
 always @*begin
 for(li=0;li<8;li=li+1)begin
 lane_width[li]=1;lane_identity[li]={5'd2,2'd0};
 for(lj=0;lj<4;lj=lj+1)if(fv[lj]&&qp[li*201+:96]==ftag[lj])begin lane_width[li]=width[lj];lane_identity[li]={5'b0,lj[1:0]};end
 end
 end
 // Only the selected allocation needs the completion lookup.
 // Acknowledgments can mark one tile per edge, including while another
 // frame's completion bank is being initialized.
 wire [1:0] probe_frame=allocate_lane>=0?cf[allocate_lane]:2'd0;
 wire [13:0] probe_tile=allocate_lane>=0?tile_number[allocate_lane][13:0]:14'd0;
 reg [15:0] probe_tag;
 reg probe_valid;
 wire tile_probe_hit=probe_valid&&probe_tag=={probe_frame,probe_tile};
 wire [511:0] completion_rows;
 wire tile_probe_done=completion_rows[probe_frame*128+probe_tile[6:0]];
 reg mark_done;
 reg [2:0] mark_tile;
 reg [255:0] marked_pixels;
 integer ap;
 always @*begin
  mark_done=0;mark_tile=0;marked_pixels=0;
  if(ack_bank>=0&&outq_valid&&outq_ready&&bstatus[ack_bank]==0)begin
   mark_tile=btile[ack_bank*8+ack_start];
   marked_pixels=written[mark_tile];
   for(ap=0;ap<8;ap=ap+1)
    if(ap>=ack_start&&ap<ack_start+ack_count)marked_pixels[bpos[ack_bank*8+ap]]=1;
   mark_done=marked_pixels==expected[mark_tile];
  end
 end
 wire mark_same_row=mark_done&&tf[mark_tile]==probe_frame&&tid[mark_tile][13:7]==probe_tile[13:7];
 wire init_same_row=init_active&&init_slot==probe_frame&&init_word==probe_tile[13:7];
 wire probe_read=rst_n&&!clear&&allocate_lane>=0&&!tile_probe_hit&&!mark_same_row&&!init_same_row;
 always @(posedge clk)begin
  if(!rst_n||clear)probe_valid<=0;
  else if(probe_read)begin probe_valid<=1;probe_tag<={probe_frame,probe_tile};end
  else if((mark_done&&probe_tag[15:7]=={tf[mark_tile],tid[mark_tile][13:7]})||
          (init_active&&probe_tag[15:7]=={init_slot,init_word}))probe_valid<=0;
 end
 genvar fb_index;
 generate for(fb_index=0;fb_index<4;fb_index=fb_index+1)begin:frame_completion
  wire clear_word=init_active&&init_slot==fb_index;
  wire mark_word=mark_done&&tf[mark_tile]==fb_index;
  wire [127:0] mark_bit=128'd1<<tid[mark_tile][6:0];
  skegs_sram_masked #(.WIDTH(128),.DEPTH(128),.AW(7),.PW(64),.PD(128),.PA(7)) tile_status(
   .clk(clk),.re(probe_read&&probe_frame==fb_index),.ra(probe_tile[13:7]),.q(completion_rows[fb_index*128+:128]),
   .we(rst_n&&!clear&&(clear_word||mark_word)),.wa(clear_word?init_word:tid[mark_tile][13:7]),
   .d(clear_word?128'd0:mark_bit),.wmask(clear_word?{128{1'b1}}:mark_bit));
 end endgenerate
 integer n,b,p,t,hit,newtile,row_limit,col_limit;integer cbank,cpixel,ctile;reg[200:0]px;reg[207:0]tagged_pixel;reg use_bg;reg[255:0]expected_new;reg[31:0]tn;
 always @*begin
 ordy=0;accepted=0;force_line=0;cv=0;allocate_lane=-1;free_t=-1;ack_bank=-1;ack_start=0;ack_count=0;ack_end=0;cbank=0;cpixel=0;ctile=0;
 for(i=0;i<8;i=i+1)begin
 if(!tv[i]&&free_t<0)free_t=i;
 candidate[i]=15;recv_next[i]=received[i];mask_next[i]=bm[i];data_next[i]=bd[i];
 for(j=0;j<8;j=j+1)begin tile_next[i*8+j]=btile[i*8+j];pos_next[i*8+j]=bpos[i*8+j];end
 end
 use_bg=bg_active&&bg_step==32&&(arb_bg||ov==0);
 for(i=0;i<8;i=i+1)begin
 cp[i]=ot[i*208+:201];cr[i]=rows[i*32+:32];cc[i]=cols[i*16+:16];cf[i]=ot[i*208+201+:2];ce[i]={3'b0,ot[i*208+203+:5]};
 if(use_bg)begin
 cp[i]=0;cp[i][95:0]=ftag[bg_frame];cp[i][175:128]=background[bg_frame];cf[i]=bg_frame;ce[i]=bg_error?8'd2:0;
 cr[i]=bg_y;cc[i]=bg_x+i;cp[i][127:96]=bg_y*width[bg_frame]+bg_x+i;
 cp[i][192]=(bg_y*width[bg_frame]+bg_x+i==total[bg_frame]-1);cv[i]=i<bg_w-bg_x+bg_col&&!bg_sent[i];
 end else cv[i]=ov[i];
 if(cv[i])begin
 if(!fv[cf[i]]||cp[i][95:0]!=ftag[cf[i]]||cr[i]>=height[cf[i]]||cc[i]>=width[cf[i]]||cp[i][127:96]>=total[cf[i]]||cp[i][192]!=(cp[i][127:96]==total[cf[i]]-1))ce[i]=2;
 if(cp[i][200:193]!=0)ce[i]=cp[i][200:193];
 if(failed[cf[i]]||(cancel_valid&&cp[i][95:0]==cancel_tag))ce[i]=6;
 end
 linear[i]=cp[i][127:96];line_address[i]=(base[cf[i]]+({32'b0,linear[i]}<<3))&64'hffffffffffffffc0;
 cache_bank[i]=linear[i][5:3];cache_pixel[i]=linear[i][2:0];
 tile_number[i]=(cr[i]>>4)*tiles_x[cf[i]]+(cc[i]>>4);tile_pixel[i]={cr[i][3:0],cc[i][3:0]};tile_hit[i]=-1;
 for(j=0;j<8;j=j+1)if(tv[j]&&tf[j]==cf[i]&&tid[j]==tile_number[i])tile_hit[i]=j;
 if(cv[i]&&ce[i]==0&&tile_hit[i]<0&&allocate_lane<0)allocate_lane=i;
 end
 // One newly opened Tile per clock; all already-open Tiles accept in parallel.
 for(i=0;i<8;i=i+1)if(cv[i])begin
 cbank=cache_bank[i];cpixel=cache_pixel[i];ctile=tile_hit[i];
 if(i==allocate_lane&&tile_probe_hit&&tile_probe_done)ce[i]=2;
 if(ce[i]==0&&ctile>=0&&recv_next[ctile][tile_pixel[i]])ce[i]=2;
 if(ce[i]!=0)begin
 if(!fault_valid&&outq_ready&&accepted==0)begin accepted[i]=1;end
 end else if(ctile>=0&&((bs[cbank]==0&&(mask_next[cbank]==0||(candidate[cbank]!=15&&cp[candidate[cbank]][95:0]==cp[i][95:0]&&line_address[candidate[cbank]]==line_address[i])))||(bs[cbank]==1&&btag[cbank]==cp[i][95:0]&&ba[cbank]==line_address[i])))begin
 if(!mask_next[cbank][cpixel])begin
 accepted[i]=1;candidate[cbank]=i;recv_next[ctile][tile_pixel[i]]=1;mask_next[cbank][cpixel]=1;data_next[cbank][cpixel*64+:64]=cp[i][191:128];tile_next[cbank*8+cpixel]=ctile;pos_next[cbank*8+cpixel]=tile_pixel[i];
 end
 end else if(ctile>=0&&bs[cbank]==1)force_line[cbank]=1;
 if(!use_bg)ordy[i]=accepted[i];
 end
 outq_valid=0;outq_payload=0;
 // Rejected pixels retain their original identity in the completion.
 for(i=7;i>=0;i=i-1)if(accepted[i]&&ce[i]!=0)begin outq_valid=1;outq_payload=event_for(cp[i][95:0],ce[i],1,base[cf[i]]+({32'b0,linear[i]}<<3));end
 if(!outq_valid)begin
 for(i=0;i<8;i=i+1)if(bs[i]==4&&bm[i]!=0&&ack_bank<0)ack_bank=i;
 if(ack_bank>=0)begin
 for(j=7;j>=0;j=j-1)if(bm[ack_bank][j])ack_start=j;
 ack_count=1;
 for(j=1;j<8;j=j+1)if(j+ack_start<8&&ack_count==j&&bm[ack_bank][j+ack_start]&&btile[ack_bank*8+j+ack_start]==btile[ack_bank*8+ack_start]&&bpos[ack_bank*8+j+ack_start]==bpos[ack_bank*8+ack_start]+j&&bpos[ack_bank*8+ack_start][7:4]==bpos[ack_bank*8+j+ack_start][7:4])ack_count=ack_count+1;
 outq_valid=1;outq_payload=event_for(btag[ack_bank],bstatus[ack_bank],ack_count,ba[ack_bank]+ack_start*8);
 end
 end
 cancel_busy=0;
 for(i=0;i<4;i=i+1)if(fv[i]&&ftag[i]==cancel_tag&&pending[i]!=0)cancel_busy=1;
 for(i=0;i<8;i=i+1)if(bs[i]!=0&&btag[i]==cancel_tag)cancel_busy=1;
 if((bg_active||bgdiv_started)&&bgcmd[95:0]==cancel_tag)cancel_busy=1;
 end
 integer x,y,chosen,ff;reg[31:0]qtmp;reg[16:0]rtmp;reg[7:0]nextmask;reg[255:0]nextwritten;
 always @(posedge clk)begin
 if(!rst_n||clear)begin
 fv<=0;failed<=0;reported<=0;tv<=0;init_active<=0;init_complete<=0;request_valid<=0;done_valid<=0;fault_valid<=0;
 bg_active<=0;bgdiv_started<=0;bg_step<=0;transaction<=1;protocol_errors<=0;arb_bg<=0;
 for(x=0;x<8;x=x+1)begin bs[x]<=0;bm[x]<=0;age[x]<=0;end
 for(x=0;x<4;x=x+1)begin pending[x]<=0;confirmed[x]<=0;end
 end else begin
 for(x=0;x<4;x=x+1)delta[x]=0;
 if(fault_valid&&fault_ready)fault_valid<=0;
 if(done_valid&&done_ready)done_valid<=0;
 if(cancel_valid)for(x=0;x<4;x=x+1)if(fv[x]&&ftag[x]==cancel_tag)failed[x]<=1;
 if(retire_valid)for(x=0;x<4;x=x+1)if(fv[x]&&ftag[x]==retire_tag)fv[x]<=0;
 if(!init_active&&!init_complete&&cfg_valid)begin
 ff=-1;
 for(x=0;x<4;x=x+1)if(fv[x]&&failed[x]&&pending[x]==0&&ftag[x][63:0]==cfg_payload[127:64]&&ftag[x][95:64]!=cfg_payload[159:128])ff=x;
 for(x=0;x<4;x=x+1)if(!fv[x]&&ff<0)ff=x;
 if(ff>=0)begin
 hit=0;for(y=0;y<8;y=y+1)if(bs[y]!=0&&bf[y]==ff)hit=1;
 if(hit)ff=-1;
 end
 if(ff>=0)begin init_active<=1;init_word<=0;init_slot<=ff;init_record<=cfg_payload;end
 end
 if(init_active)begin
 if(init_word==127)begin init_active<=0;init_complete<=1;end else init_word<=init_word+1'b1;
 end
 if(cfg_valid&&cfg_ready)begin
 init_complete<=0;ff=init_slot;
 hit=0;
 for(x=0;x<4;x=x+1)if(fv[x]&&x!=ff&&base[x]<init_record[255:192]+init_record[287:256]&&init_record[255:192]<base[x]+total[x]*8)hit=1;
 if(!dc_bit_is_one(cfg_authorized)||hit||init_record[197:192]!=0||init_record[335:320]==0||init_record[351:336]==0||((init_record[335:320]+15)>>4)*((init_record[351:336]+15)>>4)>16384||init_record[287:256]<init_record[335:320]*init_record[351:336]*8||init_record[366:362]==31||init_record[382:378]==31||init_record[398:394]==31)begin
 fault_valid<=1;fault_payload<=event_for(init_record[159:64],2,0,init_record[255:192]);
 end else begin
 fv[ff]<=1;failed[ff]<=0;reported[ff]<=0;ftag[ff]<=init_record[159:64];base[ff]<=init_record[255:192];width[ff]<=init_record[335:320];height[ff]<=init_record[351:336];
 tiles_x[ff]<=(init_record[335:320]+15)>>4;total[ff]<=init_record[335:320]*init_record[351:336];confirmed[ff]<=0;pending[ff]<=0;
 background[ff]<={clip(init_record[399:384]),clip(init_record[383:368]),clip(init_record[367:352])};
 for(x=0;x<8;x=x+1)if(tv[x]&&tf[x]==ff)tv[x]<=0;
 end
 end
 for(x=0;x<8;x=x+1)begin
 if(pixel_valid[x]&&pixel_ready[x])begin
 ff=-1;for(y=0;y<4;y=y+1)if(fv[y]&&pixel_payload[x*201+:96]==ftag[y])ff=y;
 if(ff>=0)delta[ff]=delta[ff]+1;
 end
 end
 // Allocate a Tile only after checking its completion bitmap.
 if(allocate_lane>=0&&free_t>=0&&ce[allocate_lane]==0&&tile_probe_hit)begin
 x=allocate_lane;ff=cf[x];tv[free_t]<=1;tf[free_t]<=ff;tid[free_t]<=tile_number[x];received[free_t]<=0;written[free_t]<=0;expected_new=0;
 for(y=0;y<256;y=y+1)if((cr[x]&32'hfffffff0)+(y>>4)<height[ff]&&(cc[x]&16'hfff0)+(y&15)<width[ff])expected_new[y]=1;
 expected[free_t]<=expected_new;
 end
 for(x=0;x<8;x=x+1)begin
 if(tv[x])received[x]<=recv_next[x];
 if(bs[x]==1)begin
 bm[x]<=mask_next[x];bd[x]<=data_next[x];
 if(age[x]!=255)age[x]<=age[x]+1'b1;
 end
 for(y=0;y<8;y=y+1)begin btile[x*8+y]<=tile_next[x*8+y];bpos[x*8+y]<=pos_next[x*8+y];end
 end
 for(x=0;x<8;x=x+1)if(accepted[x])begin
 ff=cf[x];
 if(!use_bg&&fv[ff]&&cp[x][95:0]==ftag[ff])delta[ff]=delta[ff]-1;
 if(ce[x]!=0)begin
 if(ce[x]!=6)begin
 fault_valid<=1;fault_payload<=event_for(cp[x][95:0],ce[x],0,base[ff]);
 if(fv[ff]&&cp[x][95:0]==ftag[ff])failed[ff]<=1;
 end
 end else begin
 b=cache_bank[x];
 if(bs[b]==0)begin bs[b]<=1;ba[b]<=line_address[x];btag[b]<=cp[x][95:0];bf[b]<=ff;age[b]<=0;bm[b]<=mask_next[b];bd[b]<=data_next[b];end
 end
 end
 // Background setup and restoring division of its byte offset by image W.
 if(bgqv&&bgqr)begin
 bgcmd<=bgqp;bgdiv_started<=1;bg_step<=0;bg_rem<=0;bg_quot<=0;bg_error<=0;ff=-1;
 for(x=0;x<4;x=x+1)if(fv[x]&&ftag[x]==bgqp[95:0])ff=x;
 if(ff<0)begin bg_error<=1;bg_frame<=0;bg_num<=0;bg_den<=1;end
 else begin bg_frame<=ff;bg_num<=(bgqp[215:152]-base[ff])>>3;bg_den<=width[ff];if(bgqp[135:128]!=2||bgqp[151:136]!=13||bgqp[154:152]!=0||bgqp[215:152]<base[ff])bg_error<=1;end
 end
 if(bgdiv_started&&bg_step<32)begin
 rtmp={bg_rem[15:0],bg_num[31]};qtmp={bg_quot[30:0],1'b0};
 if(rtmp>={1'b0,bg_den})begin rtmp=rtmp-bg_den;qtmp[0]=1;end
 bg_rem<=rtmp;bg_num<={bg_num[30:0],1'b0};bg_quot<=qtmp;bg_step<=bg_step+1'b1;
 if(bg_step==31)begin
 bgdiv_started<=0;bg_active<=1;bg_row<=qtmp;bg_col<=rtmp;bg_y<=qtmp;bg_x<=rtmp;bg_sent<=0;
 bg_w<=width[bg_frame]-rtmp>16?16:width[bg_frame]-rtmp;bg_h<=height[bg_frame]-qtmp>16?16:height[bg_frame]-qtmp;
 if(qtmp[3:0]!=0||rtmp[3:0]!=0||qtmp>=height[bg_frame]||rtmp>=width[bg_frame]||bgcmd[247:216]!=(width[bg_frame]-rtmp>16?16:width[bg_frame]-rtmp)*(height[bg_frame]-qtmp>16?16:height[bg_frame]-qtmp)*8)bg_error<=1;
 if(!fv[bg_frame])begin bg_w<=1;bg_h<=1;bg_row<=0;bg_col<=0;bg_y<=0;bg_x<=0;bg_error<=1;end
 end
 end
 if(use_bg)begin
 nextmask=bg_sent|accepted;
 if((nextmask|~((8'hff)>>(8-(bg_w-bg_x+bg_col>8?8:bg_w-bg_x+bg_col))))==8'hff)begin
 bg_sent<=0;
 if(bg_x-bg_col+8>=bg_w)begin bg_x<=bg_col;bg_y<=bg_y+1;if(bg_y-bg_row+1>=bg_h)bg_active<=0;end
 else bg_x<=bg_x+8;
 end else bg_sent<=nextmask;
 end
 if(accepted!=0)arb_bg<=!arb_bg;
 // A line becomes confirmed only on the real DMA completion.
 if(response_valid&&response_ready)begin
 hit=-1;for(x=0;x<8;x=x+1)if(bs[x]==3&&btag[x]==response_payload[95:0]&&ba[x]==response_payload[231:168])hit=x;
 if(hit<0)protocol_errors<=protocol_errors+1'b1;
 else begin bs[hit]<=4;bstatus[hit]<=response_payload[135:128];if(response_payload[135:128]!=0)begin failed[bf[hit]]<=1;if(response_payload[135:128]!=6&&!fault_valid)begin fault_valid<=1;fault_payload<=response_payload;end end end
 end
 if(outq_valid&&outq_ready&&ack_bank>=0)begin
 nextmask=bm[ack_bank];t=btile[ack_bank*8+ack_start];nextwritten=written[t];
 for(x=0;x<8;x=x+1)if(x>=ack_start&&x<ack_start+ack_count)begin nextmask[x]=0;if(bstatus[ack_bank]==0)nextwritten[bpos[ack_bank*8+x]]=1;end
 bm[ack_bank]<=nextmask;if(nextmask==0)bs[ack_bank]<=0;
 if(bstatus[ack_bank]==0)begin
 confirmed[bf[ack_bank]]<=confirmed[bf[ack_bank]]+ack_count;written[t]<=nextwritten;
 if(nextwritten==expected[t])tv[t]<=0;
 end
 end
 if(request_valid&&request_ready)begin request_valid<=0;bs[reserved]<=3;end
 if(!request_valid)begin
 chosen=-1;for(x=0;x<8;x=x+1)if(bs[x]==1&&(bm[x]==255||age[x]>=16||force_line[x]||failed[bf[x]])&&chosen<0)chosen=x;
 if(chosen>=0)begin
 if(failed[bf[chosen]]||(cancel_valid&&btag[chosen]==cancel_tag))begin bs[chosen]<=4;bstatus[chosen]<=6;end
 else begin
 request_valid<=1;reserved<=chosen;bs[chosen]<=2;request_payload<=0;
 request_payload[95:0]<=btag[chosen];request_payload[127:96]<=transaction;request_payload[135:128]<=1;request_payload[151:136]<=13;
 request_payload[215:152]<=ba[chosen];request_payload[247:216]<=64;line_data<=data_next[chosen];
 for(x=0;x<8;x=x+1)line_keep[x*8+:8]<={8{mask_next[chosen][x]}};
 transaction<=transaction+1'b1;
 end
 end
 end
 for(x=0;x<4;x=x+1)begin
 if(delta[x]!=0)pending[x]<=pending[x]+delta[x];
 if(fv[x]&&!failed[x]&&!reported[x]&&confirmed[x]==total[x]&&pending[x]==0&&!done_valid)begin done_valid<=1;done_payload<=event_for(ftag[x],0,total[x],base[x]);reported[x]<=1;end
 end
 end
 end
endmodule

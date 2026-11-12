// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_regions #(parameter REGIONS=128,READY_BANKS=32,BLOCKS=1250,PARTIALS=16,MAX_BLOCK=1536,KEY_READY_ENABLE=0,KEY_WORDS=240000,QUERY_SCAN_LANES=16)(
 input wire clk,rst_n,flush_valid,input wire[31:0]flush_epoch,input wire cancel_valid,input wire[95:0]cancel_tag,
 input wire cfg_valid,output wire cfg_ready,input wire[511:0]cfg_payload,
 output reg cfg_result_valid,input wire cfg_result_ready,output reg[231:0]cfg_result_payload,
 input wire query_valid,output wire query_ready,input wire[255:0]query_payload,input wire[7:0]query_client,
 output reg result_valid,input wire result_ready,output reg[7:0]result_status,
 output reg result_wait,output reg[6:0]result_region,output reg[31:0]result_nbits,
 input wire acquire_valid,input wire[6:0]acquire_region,
 input wire complete_valid,output wire complete_ready,input wire[6:0]complete_region,
 input wire[231:0]complete_payload,input wire complete_write,
 output reg completion_valid,input wire completion_ready,output reg[231:0]completion_payload,
 output reg model_sealed,output reg[31:0]model_id,
 input wire fence_valid,output wire fence_ready,input wire[95:0]fence_tag,input wire[1:0]fence_mode,
 output reg fence_result_valid,input wire fence_result_ready,output reg fence_drained,fence_visible,
 input wire[1:0]query_anchor_mask,input wire[31:0]anchor_local0,anchor_local1,
 input wire[1:0]complete_anchor_mask,
 input wire[5:0]pin_valid,input wire[575:0]pin_tags,input wire query_lease_conflict,
 input wire retire_valid,input wire[95:0]retire_tag,
 input wire[63:0]input_lookup_base,output reg input_lookup_valid,output reg[2:0]input_lookup_slot,
 input wire[95:0]image_lookup_tag,input wire[63:0]image_lookup_base,input wire[31:0]image_lookup_bytes,output reg image_lookup_valid,
 output wire cancel_recorded,output wire idle,output reg[31:0]protocol_errors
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

// Eight banks: A/B for four frames; one validity bit per complete64-bit key.
 // Updated only after successful DMA completion; allocated banks clear serially.
 reg[7:0]key_bank_used;
 reg[15:0]meta_bank_used;reg[REGIONS-1:0]meta_tracked;reg[3:0]meta_bank[0:REGIONS-1];reg[2:0]record_shift[0:REGIONS-1];integer meta_free,meta_alloc;
 reg[REGIONS-1:0]key_tracked;reg[2:0]key_bank[0:REGIONS-1];
 integer key_free,key_alloc,key_clear,key_clear_limit;reg[31:0]key_cursor,key_last;
 reg[127:0]canceled_valid;reg[95:0]canceled_tag[0:127];reg canceled_request,cancel_known;integer cancel_free;
 reg[6:0]cancel_history;
 reg[REGIONS-1:0]valid,poison;
 reg[63:0]base[0:REGIONS-1];reg[31:0]capacity[0:REGIONS-1],bits[0:REGIONS-1];
 reg[31:0]epoch[0:REGIONS-1],local_id[0:REGIONS-1],task_id[0:REGIONS-1];
 reg[31:0]asset_model[0:REGIONS-1];
 reg[15:0]object_id[0:REGIONS-1],grain[0:REGIONS-1],nblocks[0:REGIONS-1],refs[0:REGIONS-1];
 reg[7:0]flags[0:REGIONS-1],writer[0:REGIONS-1];reg[5:0]bank[0:REGIONS-1];
 reg[2:0]input_slot[0:REGIONS-1];reg[7:0]input_used;integer cfg_input_slot,free_input;
 // Small regions share disjoint 256-bit quarters of an existing bank.
 // Larger regions retain every BLOCKS bit and exclude all other owners.
 // Ownership is derived from live records, so simultaneous task releases
 // cannot lose an update when several regions share the same bank.
 reg[READY_BANKS-1:0]bank_used;reg[3:0]bank_quarters[0:READY_BANKS-1];
 reg[REGIONS-1:0]bank_packed;reg[1:0]bank_slot[0:REGIONS-1];
 localparam READY_STRIDE=(BLOCKS+31)/32, READY_WORDS=READY_BANKS*READY_STRIDE;
 reg [READY_WORDS-1:0] ready_word_valid;
 reg[PARTIALS-1:0]partial_valid;reg[6:0]partial_region[0:PARTIALS-1];
 reg[15:0]partial_block[0:PARTIALS-1];
 reg[95:0]fenced_tag;reg[1:0]fenced_mode,saved_anchor_mask;reg[31:0]saved_anchor0,saved_anchor1;reg[15:0]fence_block;reg[7:0]fence_scan;
 reg[4:0]state;reg[7:0]scan;reg[255:0]request;reg[7:0]client;
 reg saved_lease_conflict;reg fence_found;
 reg[6:0]hit;reg found,identity_seen;reg[31:0]offset,ending,first_block,last_block,checking;
 reg[31:0]checking_byte;reg covered_byte;
 reg[15:0]checking_within;reg div_start;reg[31:0]div_n;reg[15:0]div_d;wire div_busy,div_done;wire[31:0]div_q;wire[15:0]div_r;reg[1:0]div_purpose;
 m10_udiv32 block_divider(clk,rst_n,flush_valid,div_start,div_n,div_d,div_busy,div_done,div_q,div_r);
 reg[511:0]configuration;reg[7:0]cfg_scan;reg[7:0]cfg_error;integer cfg_slot,cfg_inputs;
 reg[1:0]commit_anchor_mask;reg[31:0]commit_anchor0,commit_anchor1;
 reg commit_is_write;reg[231:0]commit;reg[6:0]commit_region;reg[31:0]commit_offset,commit_remaining;
 // Admission permits dependency-authorized anchor reads across tasks.
 // Revalidate that same reader identity at completion, never grant writes.
 wire commit_anchor_read=!commit_is_write&&flags[commit_region][5]&&
  ((commit_anchor_mask[0]&&local_id[commit_region]==commit_anchor0)||(commit_anchor_mask[1]&&local_id[commit_region]==commit_anchor1));

 reg[15:0]commit_block,within_block;reg[MAX_BLOCK-1:0]new_coverage;
 integer i,j,p,free_partial,matching_partial,free_region,free_bank,free_bank_slot;
 reg[63:0]limit;reg[64:0]wide_end;reg[31:0]block_size,take_bytes;
 wire new_key_region=KEY_READY_ENABLE!=0&&configuration[175:160]==9&&configuration[287:256]>192&&configuration[182]&&!configuration[178]&&(configuration[191:184]==255||configuration[191:184]==8);
 wire new_meta_region=KEY_READY_ENABLE!=0&&(configuration[175:160]==15||configuration[175:160]==17)&&configuration[182]&&!configuration[178]&&configuration[191:184]==8;
 wire new_packed_region=BLOCKS>=1024&&configuration[351:336]!=0&&configuration[351:336]<=256;
 function integer ready_index;
 input integer region_number,block_number;
 begin ready_index=block_number+(bank_packed[region_number]?({bank_slot[region_number],8'b0}):0);end
 endfunction
 wire stop=flush_valid;
 assign cancel_recorded=cancel_known;
 assign idle=state==0&&!result_valid&&!cfg_result_valid&&!completion_valid&&!fence_result_valid;
 assign fence_ready=idle&&!cfg_valid&&!complete_valid&&!stop;
 assign cfg_ready=idle&&!stop;
 assign query_ready=idle&&!cfg_valid&&!complete_valid&&!fence_valid&&!stop;
 // The producer may queue completions; no visibility is published until this
 // state machine has merged every confirmed byte of the declared range.
 assign complete_ready=idle&&!cfg_valid&&!stop;
 integer lookup_partial;
 wire [MAX_BLOCK-1:0] coverage_q;
 always @*begin
 j=0;
 canceled_request=0;cancel_known=0;cancel_free=-1;
 input_lookup_valid=0;input_lookup_slot=0;free_input=-1;
 image_lookup_valid=0;
 for(i=0;i<8;i=i+1)if(!input_used[i]&&free_input<0)free_input=i;
 for(i=0;i<REGIONS;i=i+1)if(valid[i]&&flags[i][7]&&!flags[i][3]&&base[i]==input_lookup_base)begin input_lookup_valid=1;input_lookup_slot=input_slot[i];end
 for(i=0;i<REGIONS;i=i+1)if(valid[i]&&!poison[i]&&object_id[i]==13&&flags[i][1]&&!flags[i][2]&&!flags[i][4]&&(writer[i]==9||writer[i]==255)&&
 epoch[i]==image_lookup_tag[31:0]&&local_id[i]==image_lookup_tag[63:32]&&(task_id[i]==image_lookup_tag[95:64]||task_id[i]==32'hffffffff)&&
 image_lookup_base>=base[i]&&({1'b0,image_lookup_base}+image_lookup_bytes)<=({1'b0,base[i]}+capacity[i]))image_lookup_valid=1;
 for(i=0;i<128;i=i+1)begin
 if(!canceled_valid[i]&&cancel_free<0)cancel_free=i;
 if(canceled_valid[i]&&canceled_tag[i]==request[95:0])canceled_request=1;
 if(canceled_valid[i]&&canceled_tag[i]==cancel_tag)cancel_known=1;
 end
 meta_free=-1;for(i=0;i<16;i=i+1)if(!meta_bank_used[i]&&meta_free<0)meta_free=i;
 key_free=-1;for(i=0;i<8;i=i+1)if(!key_bank_used[i]&&key_free<0)key_free=i;
 free_region=-1;free_bank=-1;free_bank_slot=0;bank_used=0;
 for(i=0;i<REGIONS;i=i+1)if(!valid[i]&&free_region<0)free_region=i;
 for(i=0;i<READY_BANKS;i=i+1)bank_quarters[i]=0;
 for(i=0;i<REGIONS;i=i+1)if(valid[i]&&bank[i]<READY_BANKS&&
  !(state==2&&configuration[63:48]==1&&i==cfg_slot))begin
  if(bank_packed[i])bank_quarters[bank[i]][bank_slot[i]]=1'b1;
  else bank_quarters[bank[i]]=4'b1111;
 end
 for(i=0;i<READY_BANKS;i=i+1)bank_used[i]=|bank_quarters[i];
 // Prefer another quarter of an occupied small-region bank, preserving
 // completely empty banks for regions requiring all 1250 blocks.
 if(new_packed_region)for(i=0;i<READY_BANKS;i=i+1)
  if(bank_used[i]&&bank_quarters[i]!=4'b1111&&free_bank<0)
   for(j=0;j<4;j=j+1)if(!bank_quarters[i][j]&&free_bank<0)begin free_bank=i;free_bank_slot=j;end
 for(i=0;i<READY_BANKS;i=i+1)if(!bank_used[i]&&free_bank<0)begin free_bank=i;free_bank_slot=0;end
 free_partial=-1;matching_partial=-1;
 covered_byte=0;lookup_partial=-1;
 for(i=0;i<PARTIALS;i=i+1)begin
 if(!partial_valid[i]&&free_partial<0)free_partial=i;
 if(partial_valid[i]&&partial_region[i]==commit_region&&partial_block[i]==commit_block)matching_partial=i;
 if(state==12&&partial_valid[i]&&partial_region[i]==hit&&partial_block[i]==checking)lookup_partial=i;
 end
 if(lookup_partial>=0)covered_byte=coverage_q[checking_within];
 block_size=0;take_bytes=0;within_block=0;new_coverage=0;
 if(state==8)begin
 block_size=grain[commit_region];
 if((commit_block+1)*grain[commit_region]>capacity[commit_region])block_size=capacity[commit_region]-commit_block*grain[commit_region];
 within_block=commit_offset-commit_block*grain[commit_region];
 take_bytes=block_size-within_block;if(take_bytes>commit_remaining)take_bytes=commit_remaining;
 if(matching_partial>=0)new_coverage=coverage_q;
 for(j=0;j<MAX_BLOCK;j=j+1)if(j>=within_block&&j<within_block+take_bytes)new_coverage[j]=1'b1;
 end
 end
 // A cleared word is logically zero until its first full initialization.
 wire [7:0] ready_region=state==9?cfg_scan:state==11?fence_scan:hit;
 wire [31:0] ready_block=state==9||state==11?fence_block:checking;
 wire [31:0] ready_bit=ready_index(ready_region,ready_block);
 wire [15:0] ready_ra=bank[ready_region]*READY_STRIDE+(ready_bit>>5);
 wire [31:0] mark_index=ready_index(commit_region,commit_block);
 wire [15:0] ready_wa=bank[commit_region]*READY_STRIDE+(mark_index>>5);
 wire [31:0] ready_mark=32'd1<<mark_index[4:0];
 wire [31:0] ready_mask=ready_word_valid[ready_wa]?ready_mark:32'hffffffff;
 reg ready_cached;
 reg [15:0] ready_cached_addr;
 wire [31:0] ready_word_q;
 wire ready_initialized=ready_ra<READY_WORDS&&ready_word_valid[ready_ra];
 wire ready_probe=rst_n&&!flush_valid&&(state==6||state==9||state==11||state==13)&&ready_initialized&&
  (!ready_cached||ready_cached_addr!=ready_ra);
 wire ready_bit_q=ready_initialized&&ready_word_q[ready_bit[4:0]];
 wire [MAX_BLOCK-1:0] full_coverage={MAX_BLOCK{1'b1}}>>(MAX_BLOCK-block_size);
 wire complete_block=(within_block==0&&take_bytes==block_size)||
  ((new_coverage&full_coverage)==full_coverage);
 wire [7:0] coverage_slot=state==12?lookup_partial[7:0]:matching_partial[7:0];
 wire [7:0] coverage_wa=matching_partial>=0?matching_partial[7:0]:free_partial[7:0];
 reg coverage_cached;
 reg [7:0] coverage_cached_slot;
 wire coverage_probe=rst_n&&!flush_valid&&((state==12&&lookup_partial>=0)||
  (state==8&&commit_remaining!=0&&matching_partial>=0))&&
  (!coverage_cached||coverage_cached_slot!=coverage_slot);
 wire commit_coverage=rst_n&&!flush_valid&&state==8&&commit_remaining!=0&&!coverage_probe;
 wire ready_mark_we=commit_coverage&&complete_block&&
  ((within_block==0&&take_bytes==block_size)||matching_partial>=0||free_partial>=0);
 wire coverage_write=commit_coverage&&!complete_block&&(matching_partial>=0||free_partial>=0);
 skegs_sram_masked #(.WIDTH(32),.DEPTH(READY_WORDS),.AW(16)) region_ready(
  .clk(clk),.re(ready_probe),.ra(ready_ra),.q(ready_word_q),
  .we(ready_mark_we),.wa(ready_wa),.d(ready_mark),.wmask(ready_mask));
 skegs_sram #(.WIDTH(MAX_BLOCK),.DEPTH(PARTIALS),.AW(8),.PW(64),.PD(128),.PA(7)) fragments(
  .clk(clk),.re(coverage_probe),.ra(coverage_slot),.q(coverage_q),
  .we(coverage_write),.wa(coverage_wa),.d(new_coverage));
 always @(posedge clk)begin
  if(!rst_n||flush_valid)begin ready_cached<=0;coverage_cached<=0;end
  else begin
   if(ready_probe)begin ready_cached<=1;ready_cached_addr<=ready_ra;end
   else if(ready_mark_we&&ready_cached_addr==ready_wa)ready_cached<=0;
   if(coverage_probe)begin coverage_cached<=1;coverage_cached_slot<=coverage_slot;end
   else if(coverage_write&&coverage_cached_slot==coverage_wa)coverage_cached<=0;
  end
 end
 // Synchronous word-granular visibility: capacity and success-only
 // publication are unchanged. One controller owns read/modify/write.
 wire bitmap_commit=(state==17||state==20);
 wire bitmap_key=bitmap_commit?key_tracked[commit_region]:key_tracked[hit];
 wire [31:0] key_word,meta_word;
 wire [31:0] bitmap_word=bitmap_key?key_word:meta_word;
 wire [4:0] range_lo=key_cursor[4:0];
 wire [4:0] range_hi=(key_cursor>>5)==(key_last>>5)?key_last[4:0]:5'd31;
 wire [31:0] range_mask=(32'hffffffff<<range_lo)&(32'hffffffff>>(31-range_hi));
 wire range_last=(key_cursor>>5)==(key_last>>5);
 wire range_oob=bitmap_key?key_cursor>=KEY_WORDS:key_cursor>=16384;
 wire bitmap_read=(state==16||state==17)&&!range_oob;
 wire bitmap_update=state==20&&!poison[commit_region]&&!(cancel_valid&&commit[95:0]==cancel_tag);
 wire key_clear_word=state==18&&key_tracked[cfg_slot];
 wire meta_clear_word=state==18&&!key_tracked[cfg_slot];
 m10_visibility_words #(.BANKS(8),.WORDS((KEY_WORDS+31)/32)) key_visibility(
  .clk(clk),.read_enable(bitmap_read&&bitmap_key),
  .read_bank(bitmap_commit?{1'b0,key_bank[commit_region]}:{1'b0,key_bank[hit]}),
  .read_index(key_cursor>>5),.read_data(key_word),
  .write_enable(key_clear_word||(bitmap_update&&bitmap_key)),
  .write_bank(key_clear_word?{1'b0,key_bank[cfg_slot]}:{1'b0,key_bank[commit_region]}),
  .write_index(key_clear_word?key_clear>>5:key_cursor>>5),.write_data(key_clear_word?32'b0:(key_word|range_mask)));
 m10_visibility_words #(.BANKS(16),.WORDS(512)) meta_visibility(
  .clk(clk),.read_enable(bitmap_read&&!bitmap_key),
  .read_bank(bitmap_commit?meta_bank[commit_region]:meta_bank[hit]),
  .read_index(key_cursor>>5),.read_data(meta_word),
  .write_enable(meta_clear_word||(bitmap_update&&!bitmap_key)),
  .write_bank(meta_clear_word?meta_bank[cfg_slot]:meta_bank[commit_region]),
  .write_index(meta_clear_word?key_clear>>5:key_cursor>>5),.write_data(meta_clear_word?32'b0:(meta_word|range_mask)));
 // Eight cached stable region mappings. Configuration rejects overlap
 // between distinct bases and replaces equal bases in place. Therefore a
 // fully contained address range has at most one live matching region.
 // Dynamic permissions, poison, lease/pin rules and visibility are always
 // rechecked in states 4 onward; this cache only replaces the region scan.
 reg [7:0] mapping_valid;reg [2:0] mapping_next;
 reg [6:0] mapping_region[0:7];reg [63:0] mapping_base[0:7];
 reg [31:0] mapping_capacity[0:7];reg [95:0] mapping_identity[0:7];
 reg [15:0] mapping_object[0:7];reg [7:0] mapping_flags[0:7];
 reg mapping_hit;reg [6:0] mapping_result;integer mi,ms,mf;
 always @*begin
  mapping_hit=0;mapping_result=0;
  for(mi=0;mi<8;mi=mi+1)if(mapping_valid[mi]&&query_payload[247:216]!=0&&
   (mapping_object[mi]==query_payload[151:136]||(query_client==0&&query_payload[151:136]==63)||
    (mapping_flags[mi][7]&&(query_payload[151:136]==1||query_payload[151:136]==2)))&&
   (mapping_identity[mi][31:0]==query_payload[31:0]||mapping_flags[mi][2])&&
   (mapping_identity[mi][63:32]==query_payload[63:32]||mapping_identity[mi][63:32]==32'hffffffff||mapping_flags[mi][2]||
    (query_payload[135:128]==0&&mapping_flags[mi][5]&&((query_anchor_mask[0]&&mapping_identity[mi][63:32]==anchor_local0)||(query_anchor_mask[1]&&mapping_identity[mi][63:32]==anchor_local1))))&&
   (mapping_identity[mi][95:64]==query_payload[95:64]||mapping_identity[mi][95:64]==32'hffffffff||mapping_flags[mi][2]||
    (query_payload[135:128]==0&&mapping_flags[mi][5]&&((query_anchor_mask[0]&&mapping_identity[mi][63:32]==anchor_local0)||(query_anchor_mask[1]&&mapping_identity[mi][63:32]==anchor_local1))))&&
   query_payload[215:152]>=mapping_base[mi]&&
   ({1'b0,query_payload[215:152]}+query_payload[247:216])<=({1'b0,mapping_base[mi]}+mapping_capacity[mi]))begin
    mapping_hit=1;mapping_result=mapping_region[mi];
   end
 end
 always @(posedge clk)begin
  if(!rst_n||flush_valid||(cfg_valid&&cfg_ready)||cancel_valid||retire_valid||
   (state==7&&commit_is_write&&flags[commit_region][7]))begin mapping_valid<=0;mapping_next<=0;end
  else if(state==4&&found)begin
   ms=mapping_next;
   for(mf=0;mf<8;mf=mf+1)if(mapping_valid[mf]&&mapping_region[mf]==hit)ms=mf;
   mapping_valid[ms]<=1;mapping_region[ms]<=hit;mapping_base[ms]<=base[hit];mapping_capacity[ms]<=capacity[hit];
   mapping_identity[ms]<={task_id[hit],local_id[hit],epoch[hit]};mapping_object[ms]<=object_id[hit];mapping_flags[ms]<=flags[hit];
   mapping_next<=ms==7?0:ms+1;
  end
 end
 // Recheck the live record on every fast admission. In particular an
 // INPUT upload replaces its wildcard local owner when it is published.
 // Cached metadata is only a hint; it can never authorize a stale identity.
 wire live_region_match=valid[hit]&&
  (object_id[hit]==request[151:136]||(client==0&&request[151:136]==63)||
   (flags[hit][7]&&(request[151:136]==1||request[151:136]==2)))&&
  (epoch[hit]==request[31:0]||flags[hit][2])&&
  (local_id[hit]==request[63:32]||local_id[hit]==32'hffffffff||flags[hit][2]||
   (request[135:128]==0&&flags[hit][5]&&((saved_anchor_mask[0]&&local_id[hit]==saved_anchor0)||(saved_anchor_mask[1]&&local_id[hit]==saved_anchor1))))&&
  (task_id[hit]==request[95:64]||task_id[hit]==32'hffffffff||flags[hit][2]||
   (request[135:128]==0&&flags[hit][5]&&((saved_anchor_mask[0]&&local_id[hit]==saved_anchor0)||(saved_anchor_mask[1]&&local_id[hit]==saved_anchor1))))&&
  request[215:152]>=base[hit]&&({1'b0,request[215:152]}+request[247:216])<=({1'b0,base[hit]}+capacity[hit]);
 integer query_lane,query_index;
 integer k;reg[7:0]err;reg[31:0]nb;reg[63:0]addr;
 function pinned;
 input integer r;integer z;begin pinned=0;
 for(z=0;z<6;z=z+1)if((z<4||!flags[r][7])&&pin_valid[z]&&epoch[r]==pin_tags[z*96+:32]&&local_id[r]==pin_tags[z*96+32+:32]&&(task_id[r]==32'hffffffff||task_id[r]==pin_tags[z*96+64+:32]))pinned=1;
 end endfunction
 task query_error;
 input[7:0]code;
 begin result_status<=code;result_wait<=0;result_valid<=1;state<=0;end
 endtask
 task cfg_reply;
 input[7:0]code;
 begin cfg_result_valid<=1;cfg_result_payload<={configuration[255:192],32'd64,code,16'b0,configuration[175:160],configuration[159:64]};state<=0;end
 endtask
 always @(posedge clk)begin
 if(!rst_n)begin
 key_bank_used<=0;key_tracked<=0;meta_bank_used<=0;meta_tracked<=0;canceled_valid<=0;cancel_history<=0;input_used<=0;valid<=0;poison<=0;bank_packed<=0;partial_valid<=0;ready_word_valid<=0;state<=0;result_valid<=0;cfg_result_valid<=0;
 completion_valid<=0;fence_result_valid<=0;model_sealed<=0;model_id<=0;protocol_errors<=0;found<=0;scan<=0;div_start<=0;
 end else begin
 div_start<=0;
 if(result_valid&&result_ready)result_valid<=0;
 if(cfg_result_valid&&cfg_result_ready)cfg_result_valid<=0;
 if(completion_valid&&completion_ready)completion_valid<=0;
 if(fence_result_valid&&fence_result_ready)fence_result_valid<=0;
 if(flush_valid)begin
 key_bank_used<=0;key_tracked<=0;meta_bank_used<=0;meta_tracked<=0;
 // Caller supplies the DMA drain fence before asserting this local clear.
 for(k=0;k<REGIONS;k=k+1)begin valid[k]<=valid[k]&&flags[k][2];refs[k]<=0;end
 // Retained model records keep their bank/quarter mapping across a local
 // flush. Dropped dynamic records cease owning their quarters via valid.
 canceled_valid<=0;cancel_history<=0;input_used<=0;poison<=0;partial_valid<=0;state<=0;result_valid<=0;cfg_result_valid<=0;completion_valid<=0;fence_result_valid<=0;
 end else begin
 if(acquire_valid)begin
 if(valid[acquire_region]&&refs[acquire_region]!=16'hffff)refs[acquire_region]<=refs[acquire_region]+1'b1;
 else protocol_errors<=protocol_errors+1'b1;
 end
 case(state)
 0:begin
 if(cfg_valid&&cfg_ready)begin
 configuration<=cfg_payload;cfg_scan<=0;cfg_error<=0;cfg_slot<=free_region;cfg_inputs<=0;cfg_input_slot<=free_input;state<=1;
 end else if(complete_valid&&complete_ready)begin
 commit<=complete_payload;commit_region<=complete_region;commit_is_write<=complete_write;
 commit_anchor_mask<={dc_bit_is_one(complete_anchor_mask[1]),dc_bit_is_one(complete_anchor_mask[0])};
 commit_anchor0<=anchor_local0;commit_anchor1<=anchor_local1;state<=7;
 end else if(fence_valid&&fence_ready)begin
 fenced_tag<=fence_tag;fenced_mode<=fence_mode;fence_scan<=0;fence_block<=0;fence_drained<=1;fence_visible<=1;fence_found<=fence_mode==0;state<=10;
 end else if(query_valid&&query_ready)begin
 saved_anchor_mask<=query_anchor_mask;saved_anchor0<=anchor_local0;saved_anchor1<=anchor_local1;
 saved_lease_conflict<=query_lease_conflict;
 request<=query_payload;client<=query_client;scan<=0;found<=mapping_hit;identity_seen<=mapping_hit;
 if(mapping_hit)begin hit<=mapping_result;state<=4;end else state<=3;
 end
 end
 1:begin
 if(configuration[63:48]==1)begin
 if(valid[cfg_scan])begin
 if(flags[cfg_scan][7])cfg_inputs<=cfg_inputs+1;
 if(base[cfg_scan]==configuration[255:192])begin
 cfg_slot<=cfg_scan;
 if(flags[cfg_scan][7])cfg_input_slot<=input_slot[cfg_scan];
 if(refs[cfg_scan]!=0||pinned(cfg_scan)||(flags[cfg_scan][7]&&flags[cfg_scan][3])||(model_sealed&&flags[cfg_scan][4]))cfg_error<=2;
 end
 if(base[cfg_scan]<({32'b0,configuration[287:256]}+configuration[255:192])&&configuration[255:192]<base[cfg_scan]+capacity[cfg_scan]&&base[cfg_scan]!=configuration[255:192])cfg_error<=1;
 end
 if(cfg_scan==REGIONS-1)state<=2;else cfg_scan<=cfg_scan+1'b1;
 end else if(configuration[63:48]==2)begin
 if(valid[cfg_scan]&&flags[cfg_scan][2])begin
 if(asset_model[cfg_scan]!=configuration[383:352])cfg_error<=2;
 if(!flags[cfg_scan][3])begin
 if(bank[cfg_scan]==63||nblocks[cfg_scan]==0)begin cfg_error<=2;if(cfg_scan==REGIONS-1)state<=2;else cfg_scan<=cfg_scan+1'b1;end
 else begin fence_block<=0;state<=9;end
 end else if(cfg_scan==REGIONS-1)state<=2;else cfg_scan<=cfg_scan+1'b1;
 end else if(cfg_scan==REGIONS-1)state<=2;else cfg_scan<=cfg_scan+1'b1;
 end else state<=2;
 end
 2:begin
 err=cfg_error;
 if(configuration[31:0]!=32'h31434d41||configuration[47:32]!=1)err=2;
 case(configuration[63:48])
 1:begin
 wide_end={1'b0,configuration[255:192]}+configuration[287:256];
 if(configuration[195:192]!=0||configuration[287:256]==0||wide_end[64])err=1;
 if(configuration[175:160]==0||configuration[175:160]==16)err=2;
 if((!new_meta_region&&configuration[351:336]>BLOCKS)||configuration[335:320]>MAX_BLOCK)err=4;
 if(!configuration[179]&&configuration[175:160]!=13&&
 (configuration[335:320]==0||configuration[351:336]==0||configuration[335:320]*configuration[351:336]<configuration[287:256]))err=1;
 if(cfg_slot<0||(!new_key_region&&!new_meta_region&&!configuration[179]&&configuration[175:160]!=13&&free_bank<0))err=4;
 if(model_sealed&&configuration[178])err=2;
 if(new_meta_region&&(!((configuration[175:160]==15&&(configuration[335:320]==2||configuration[335:320]==8))||(configuration[175:160]==17&&configuration[335:320]==32))||configuration[351:336]>16384||(meta_free<0&&!(cfg_slot>=0&&meta_tracked[cfg_slot]))))err=4;
 if(new_key_region&&(configuration[287:256]>KEY_WORDS*8||configuration[258:256]!=0||(key_free<0&&!(cfg_slot>=0&&key_tracked[cfg_slot]))))err=4;
 if(configuration[183]&&cfg_inputs>=8&&!(cfg_slot>=0&&valid[cfg_slot]&&flags[cfg_slot][7]))err=4;
 if(configuration[183]&&cfg_input_slot<0)err=4;
 if(configuration[183]&&(configuration[287:256]!=1024||configuration[335:320]!=1024||configuration[351:336]!=1))err=1;
 if(err==0)begin
 if(valid[cfg_slot]&&flags[cfg_slot][7]&&!configuration[183])input_used[input_slot[cfg_slot]]<=0;
 if(configuration[183])begin input_used[cfg_input_slot]<=1;input_slot[cfg_slot]<=cfg_input_slot;end
 valid[cfg_slot]<=1;poison[cfg_slot]<=0;
 if(key_tracked[cfg_slot]&&!new_key_region)key_bank_used[key_bank[cfg_slot]]<=0;
 key_tracked[cfg_slot]<=new_key_region;meta_tracked[cfg_slot]<=new_meta_region;
 record_shift[cfg_slot]<=new_key_region?3:(configuration[335:320]==2?1:configuration[335:320]==8?3:5);
 if(meta_tracked[cfg_slot]&&!new_meta_region)meta_bank_used[meta_bank[cfg_slot]]<=0;
 if(new_meta_region)begin meta_alloc=meta_tracked[cfg_slot]?meta_bank[cfg_slot]:meta_free;meta_bank[cfg_slot]<=meta_alloc;meta_bank_used[meta_alloc]<=1;key_clear<=0;key_clear_limit<=configuration[351:336];end
 if(new_key_region)begin key_alloc=key_tracked[cfg_slot]?key_bank[cfg_slot]:key_free;
 key_bank[cfg_slot]<=key_alloc;key_bank_used[key_alloc]<=1;key_clear<=0;key_clear_limit<=configuration[287:256]>>3;
 end
 epoch[cfg_slot]<=configuration[95:64];local_id[cfg_slot]<=configuration[127:96];task_id[cfg_slot]<=configuration[159:128];
 object_id[cfg_slot]<=configuration[175:160];flags[cfg_slot]<=configuration[183:176];writer[cfg_slot]<=configuration[191:184];
 asset_model[cfg_slot]<=configuration[383:352];
 base[cfg_slot]<=configuration[255:192];capacity[cfg_slot]<=configuration[287:256];bits[cfg_slot]<=configuration[319:288];
 grain[cfg_slot]<=configuration[335:320];nblocks[cfg_slot]<=configuration[351:336];refs[cfg_slot]<=0;
 if(new_key_region||new_meta_region||configuration[179]||configuration[175:160]==13)begin bank[cfg_slot]<=63;bank_packed[cfg_slot]<=0;bank_slot[cfg_slot]<=0;end
 else begin
  bank[cfg_slot]<=free_bank;bank_packed[cfg_slot]<=new_packed_region;bank_slot[cfg_slot]<=free_bank_slot;
  if(new_packed_region)ready_word_valid[free_bank*READY_STRIDE+free_bank_slot*8+:8]<=0;
  else ready_word_valid[free_bank*READY_STRIDE+:READY_STRIDE]<=0;
 end
 end
 if(err==0&&(new_key_region||new_meta_region))state<=18;else cfg_reply(err);
 end
 2:begin
 if(model_sealed||configuration[415:384]!=32'h0104060a||configuration[447:416]!=32'h4d350201||configuration[479:448]!=32'h00020001)err=2;
 if(err==0)begin
 model_sealed<=1;model_id<=configuration[383:352];
 for(k=0;k<REGIONS;k=k+1)if(valid[k]&&flags[k][2])begin
 flags[k][3]<=1;flags[k][4]<=1;
 bank[k]<=63;bank_packed[k]<=0;
 end
 end
 cfg_reply(err);
 end
 4,6:begin
 // Invalidate/release is accepted only after every admitted transaction has
 // completed. A failed generation can never regain visibility from late ACKs.
 for(k=0;k<REGIONS;k=k+1)if(valid[k]&&epoch[k]==configuration[95:64]&&local_id[k]==configuration[127:96]&&task_id[k]==configuration[159:128]&&(refs[k]!=0||pinned(k)))err=2;
 if(err==0)for(k=0;k<REGIONS;k=k+1)if(valid[k]&&epoch[k]==configuration[95:64]&&local_id[k]==configuration[127:96]&&task_id[k]==configuration[159:128])begin
 if(bank[k]!=63)begin
  if(bank_packed[k])ready_word_valid[bank[k]*READY_STRIDE+bank_slot[k]*8+:8]<=0;
  else ready_word_valid[bank[k]*READY_STRIDE+:READY_STRIDE]<=0;
 end
 flags[k][3]<=0;if(configuration[63:48]==6)valid[k]<=0;
 if(key_tracked[k]||meta_tracked[k])begin
 if(key_tracked[k])key_bank_used[key_bank[k]]<=0;
 if(meta_tracked[k])meta_bank_used[meta_bank[k]]<=0;
 key_tracked[k]<=0;meta_tracked[k]<=0;poison[k]<=1;
 end
 if(configuration[63:48]==6&&flags[k][7])input_used[input_slot[k]]<=0;
 end
 if(err==0)for(k=0;k<PARTIALS;k=k+1)if(partial_valid[k]&&epoch[partial_region[k]]==configuration[95:64]&&local_id[partial_region[k]]==configuration[127:96]&&task_id[partial_region[k]]==configuration[159:128])partial_valid[k]<=0;
 cfg_reply(err);
 end
 default:cfg_reply(2);
 endcase
 end
 3:begin
 // Scan a bounded group per clock, preserving the original ascending order
 // and highest-index match priority. Visibility/error checks remain separate.
 for(query_lane=0;query_lane<QUERY_SCAN_LANES;query_lane=query_lane+1)begin
 query_index=scan+query_lane;
 if(query_index<REGIONS)begin
 if(valid[query_index]&&(object_id[query_index]==request[151:136]||(client==0&&request[151:136]==63)||(flags[query_index][7]&&(request[151:136]==1||request[151:136]==2))))begin
 if(epoch[query_index]==request[31:0]||flags[query_index][2])begin
 identity_seen<=1;
 if((local_id[query_index]==request[63:32]||local_id[query_index]==32'hffffffff||flags[query_index][2]||(request[135:128]==0&&flags[query_index][5]&&((saved_anchor_mask[0]&&local_id[query_index]==saved_anchor0)||(saved_anchor_mask[1]&&local_id[query_index]==saved_anchor1))))&&
 (task_id[query_index]==request[95:64]||task_id[query_index]==32'hffffffff||flags[query_index][2]||(request[135:128]==0&&flags[query_index][5]&&((saved_anchor_mask[0]&&local_id[query_index]==saved_anchor0)||(saved_anchor_mask[1]&&local_id[query_index]==saved_anchor1))))&&
 request[215:152]>=base[query_index]&&({1'b0,request[215:152]}+request[247:216])<=({1'b0,base[query_index]}+capacity[query_index]))begin hit<=query_index[6:0];found<=1;end
 end
 end
 end
 end
 if(scan+QUERY_SCAN_LANES>=REGIONS)state<=4;else scan<=scan+QUERY_SCAN_LANES;
 end
 4:begin
 result_wait<=0;result_region<=hit;result_nbits<=0;
 if(canceled_request)query_error(6);
 else if(found&&(poison[hit]||(cancel_valid&&request[95:0]==cancel_tag)))query_error(6);
 else if(found&&!live_region_match)begin
  scan<=0;found<=0;identity_seen<=0;state<=3;
 end
 else if(!found)query_error(identity_seen?8'd1:8'd2);
 else if(!model_sealed&&!(client==0&&request[135:128]==1))query_error(2);
 else if(bits[hit]!=0&&request[247:216]!=0&&(request[215:152]-base[hit])*8>=bits[hit])query_error(1);
 else if(request[135:128]>1)query_error(2);
 else if(saved_lease_conflict)query_error(2);
 else if(request[135:128]==1&&(!flags[hit][1]||(flags[hit][4]&&model_sealed)||(writer[hit]!=255&&writer[hit]!=client)))query_error(2);
 else if(request[135:128]==1&&flags[hit][7]&&flags[hit][3])query_error(2);
 else if(request[135:128]==0&&!flags[hit][0])query_error(2);
 else if(flags[hit][7]&&request[135:128]==0&&
 ((request[151:136]==1&&(request[215:152]<base[hit]+64||request[215:152]+request[247:216]>base[hit]+418))||
 (request[151:136]==2&&(request[215:152]<base[hit]+418||request[215:152]+request[247:216]>base[hit]+478))))query_error(1);
 else begin
 offset<=request[215:152]-base[hit];ending<=request[215:152]-base[hit]+request[247:216];
 nb=request[247:216]<<3;
 if(bits[hit]!=0&&((request[215:152]-base[hit])*8+nb)>bits[hit])nb=bits[hit]-(request[215:152]-base[hit])*8;
 result_nbits<=nb;state<=5;
 end
 end
 5:begin
 result_status<=0;
 if(canceled_request||poison[hit]||(cancel_valid&&request[95:0]==cancel_tag))query_error(6);else begin
 if(request[247:216]==0)begin result_valid<=1;state<=0;end
 else if(request[135:128]==1)begin
 if(flags[hit][3]&&!flags[hit][6]&&!flags[hit][7])query_error(2);
 else if(!flags[hit][6]&&!flags[hit][7]&&bank[hit]!=63)begin div_start<=1;div_n<=offset;div_d<=grain[hit];div_purpose<=0;state<=15;end
 else begin result_valid<=1;state<=0;end
 end
 else if(key_tracked[hit]||meta_tracked[hit])begin
 if((offset&((1<<record_shift[hit])-1))!=0||(ending&((1<<record_shift[hit])-1))!=0)query_error(1);
 else begin key_cursor<=offset>>record_shift[hit];key_last<=(ending-1)>>record_shift[hit];state<=16;end
 end
 else if(flags[hit][3])begin result_valid<=1;state<=0;end
 else if(bank[hit]==63)begin result_wait<=1;result_valid<=1;state<=0;end
 else begin
 div_start<=1;div_n<=offset;div_d<=grain[hit];div_purpose<=0;state<=15;
 end
 end
 end
 6:if(!ready_probe)begin
 if(canceled_request||poison[hit]||(cancel_valid&&request[95:0]==cancel_tag))query_error(6);
 else if(checking>=nblocks[hit]||!ready_bit_q)begin
 if(flags[hit][6]&&checking<nblocks[hit])begin
 checking_byte<=offset>checking*grain[hit]?offset:checking*grain[hit];checking_within<=offset>checking*grain[hit]?offset-checking*grain[hit]:0;state<=12;end
 else begin result_wait<=1;result_status<=0;result_valid<=1;state<=0;end
 end
 else if(checking==last_block)begin result_status<=0;result_wait<=0;result_valid<=1;state<=0;end
 else checking<=checking+1'b1;
 end
 12:if(!coverage_probe)begin
 if(!covered_byte)begin result_wait<=1;result_status<=0;result_valid<=1;state<=0;end
 else if(checking_byte+1>=ending)begin result_wait<=0;result_status<=0;result_valid<=1;state<=0;end
 else if(checking_within+1>=grain[hit])begin checking<=checking+1'b1;state<=6;end
 else begin checking_byte<=checking_byte+1'b1;checking_within<=checking_within+1'b1;end
 end
 13:if(!ready_probe)begin
 if(canceled_request||poison[hit])query_error(6);
 else if(ready_bit_q)query_error(2);
 else if(checking==last_block)begin result_wait<=0;result_status<=0;result_valid<=1;state<=0;end
 else checking<=checking+1'b1;
 end
 9:if(!ready_probe)begin
 if(!ready_bit_q)cfg_error<=2;
 if(fence_block+1>=nblocks[cfg_scan])begin if(cfg_scan==REGIONS-1)state<=2;else begin cfg_scan<=cfg_scan+1'b1;state<=1;end end
 else fence_block<=fence_block+1'b1;
 end
 7:begin
 if(poison[commit_region]||(cancel_valid&&commit[95:0]==cancel_tag))begin
 if(refs[commit_region]!=0)refs[commit_region]<=refs[commit_region]-1'b1+(acquire_valid&&acquire_region==commit_region);completion_payload<=commit;completion_payload[135:128]<=6;completion_valid<=1;state<=0;
 end else if(!valid[commit_region]||refs[commit_region]==0||(!flags[commit_region][2]&&epoch[commit_region]!=commit[31:0])||
 (!flags[commit_region][2]&&task_id[commit_region]!=32'hffffffff&&task_id[commit_region]!=commit[95:64]&&!commit_anchor_read))begin
 protocol_errors<=protocol_errors+1'b1;completion_payload<=commit;completion_payload[135:128]<=6;completion_valid<=1;state<=0;
 end else begin
 if(acquire_valid&&acquire_region==commit_region)refs[commit_region]<=refs[commit_region];else refs[commit_region]<=refs[commit_region]-1'b1;
 if(commit[135:128]!=0)begin completion_payload<=commit;completion_valid<=1;state<=0;end
 else if(!commit_is_write||flags[commit_region][3]||object_id[commit_region]==13)begin completion_payload<=commit;completion_valid<=1;state<=0;end
 else if(key_tracked[commit_region]||meta_tracked[commit_region])begin
 if(commit[167:136]==0)begin completion_payload<=commit;completion_valid<=1;state<=0;end
 else if(((commit[231:168]-base[commit_region])&((1<<record_shift[commit_region])-1))!=0||(commit[167:136]&((1<<record_shift[commit_region])-1))!=0)begin completion_payload<=commit;completion_payload[135:128]<=2;completion_valid<=1;state<=0;end
 else begin key_cursor<=(commit[231:168]-base[commit_region])>>record_shift[commit_region];key_last<=((commit[231:168]-base[commit_region]+commit[167:136])-1)>>record_shift[commit_region];state<=17;end
 end
 else if(flags[commit_region][7])begin local_id[commit_region]<=commit[63:32];flags[commit_region][3]<=1;completion_payload<=commit;completion_valid<=1;state<=0;end
 else begin
 commit_offset<=commit[231:168]-base[commit_region];commit_remaining<=commit[167:136];
 div_start<=1;div_n<=commit[231:168]-base[commit_region];div_d<=grain[commit_region];div_purpose<=2;state<=15;
 end
 end
 end
 8:if(!coverage_probe)begin
 if(commit_remaining==0)begin completion_payload<=commit;completion_valid<=1;state<=0;end
 else if((within_block==0&&take_bytes==block_size)||matching_partial>=0||free_partial>=0)begin
 p=matching_partial>=0?matching_partial:free_partial;
 if((within_block==0&&take_bytes==block_size)||((new_coverage&({MAX_BLOCK{1'b1}}>>(MAX_BLOCK-block_size)))==({MAX_BLOCK{1'b1}}>>(MAX_BLOCK-block_size))))begin
 ready_word_valid[ready_wa]<=1;
 if(matching_partial>=0)partial_valid[matching_partial]<=0;
 end else begin
 partial_valid[p]<=1;partial_region[p]<=commit_region;partial_block[p]<=commit_block;
 end
 commit_offset<=commit_offset+take_bytes;commit_remaining<=commit_remaining-take_bytes;commit_block<=commit_block+1'b1;
 end else begin
 // Finite fragment bookkeeping must never block completions which could free
 // other entries. Fail this unpublished range explicitly instead of deadlock.
 completion_payload<=commit;completion_payload[135:128]<=4;completion_valid<=1;state<=0;
 end
 end
 10:begin
if(valid[fence_scan]&&epoch[fence_scan]==fenced_tag[31:0]&&local_id[fence_scan]==fenced_tag[63:32]&&(task_id[fence_scan]==fenced_tag[95:64]||task_id[fence_scan]==32'hffffffff))begin
if(refs[fence_scan]!=0)fence_drained<=0;
if((fenced_mode==1&&flags[fence_scan][5])||(fenced_mode==2&&object_id[fence_scan]==7))begin
fence_found<=1;
if(!flags[fence_scan][3])begin
if(bank[fence_scan]==63)fence_visible<=0;
else begin fence_block<=0;state<=11;end
end
end
end
if(!(valid[fence_scan]&&epoch[fence_scan]==fenced_tag[31:0]&&local_id[fence_scan]==fenced_tag[63:32]&&(task_id[fence_scan]==fenced_tag[95:64]||task_id[fence_scan]==32'hffffffff)&&
((fenced_mode==1&&flags[fence_scan][5])||(fenced_mode==2&&object_id[fence_scan]==7))&&!flags[fence_scan][3]&&bank[fence_scan]!=63))begin
if(fence_scan==REGIONS-1)state<=14;
else fence_scan<=fence_scan+1'b1;
end
end
11:if(!ready_probe)begin
if(!ready_bit_q)fence_visible<=0;
if(fence_block+1>=nblocks[fence_scan])begin
if(fence_scan==REGIONS-1)state<=14;
else begin fence_scan<=fence_scan+1'b1;state<=10;end
end else fence_block<=fence_block+1'b1;
end
14:begin if(!fence_found)fence_visible<=0;fence_result_valid<=1;state<=0;end
15:if(div_done)begin
 case(div_purpose)
 0:begin
  first_block<=div_q;checking<=div_q;
  // Exact single-block proof using the first divider remainder. No second
  // division is needed when the complete byte range fits in this block.
  if(({1'b0,ending}-{1'b0,offset})<=({17'b0,grain[hit]}-{17'b0,div_r}))begin
   last_block<=div_q;state<=request[135:128]==1?13:6;
  end else begin div_start<=1;div_n<=ending-1;div_purpose<=1;end
 end
 1:begin last_block<=div_q;state<=request[135:128]==1?13:6;end
 2:begin commit_block<=div_q;state<=8;end
 default:state<=0;
 endcase
end
 16:begin
 if(poison[hit]||canceled_request)query_error(6);
 else if(range_oob)begin result_wait<=1;result_valid<=1;state<=0;end
 else state<=19;
 end
 19:begin
 if(poison[hit]||canceled_request||(cancel_valid&&request[95:0]==cancel_tag))query_error(6);
 else if((bitmap_word&range_mask)!=range_mask)begin result_wait<=1;result_valid<=1;state<=0;end
 else if(range_last)begin result_valid<=1;state<=0;end
 else begin key_cursor<=(key_cursor|32'd31)+1'b1;state<=16;end
 end
 17:begin
 if(range_oob)begin completion_payload<=commit;completion_payload[135:128]<=4;completion_valid<=1;state<=0;end
 else state<=20;
 end
 20:begin
 if(poison[commit_region]||(cancel_valid&&commit[95:0]==cancel_tag))begin
  completion_payload<=commit;completion_payload[135:128]<=6;completion_valid<=1;state<=0;
 end else if(range_last)begin completion_payload<=commit;completion_valid<=1;state<=0;end
 else begin key_cursor<=(key_cursor|32'd31)+1'b1;state<=17;end
 end
 18:begin
 if(key_clear+32>=key_clear_limit)cfg_reply(0);else key_clear<=key_clear+32;
 end
default:state<=0;
endcase
 if(cancel_valid)begin
 if(!cancel_known&&cancel_free>=0)begin canceled_valid[cancel_free]<=1;canceled_tag[cancel_free]<=cancel_tag;end
 // Cancellation is serialized through a complete drain fence. Consequently
 // an evicted history entry has no live transport; poisoned regions and the
 // no-task-reuse contract continue to reject old generations.
 if(!cancel_known&&cancel_free<0)begin canceled_tag[cancel_history]<=cancel_tag;cancel_history<=cancel_history+1'b1;end
 for(k=0;k<REGIONS;k=k+1)if(valid[k]&&{task_id[k],local_id[k],epoch[k]}==cancel_tag)begin poison[k]<=1;flags[k][3]<=0;end
 end
 if(retire_valid)for(k=0;k<REGIONS;k=k+1)if(valid[k]&&flags[k][7]&&epoch[k]==retire_tag[31:0]&&local_id[k]==retire_tag[63:32]&&refs[k]==0)flags[k][3]<=0;
 end
 end
 end
endmodule

// Fixed V7 T3_Q500 production module; see external release documentation.
module m10_bindings #(parameter ENTRIES=64)(
 input wire clk,rst_n,clear,
 input wire cfg_valid,output wire cfg_ready,input wire[511:0]cfg_payload,
 output reg cfg_result_valid,input wire cfg_result_ready,output reg[231:0]cfg_result_payload,
 input wire query_valid,output wire query_ready,input wire[95:0]query_tag,input wire[15:0]query_selector,input wire[1:0]query_owner,
 output reg result_valid,input wire result_ready,output reg[7:0]result_status,output wire[511:0]result_payload,output reg[1:0]result_owner,
 input wire retire_valid,input wire[95:0]retire_tag
 ,input wire[5:0]pin_valid,input wire[575:0]pin_tags
);
 reg[ENTRIES-1:0]valid;reg[111:0]match_tag[0:ENTRIES-1];reg busy;
 reg[7:0]index;reg[95:0]tag;reg[15:0]selector;reg found;reg[2:0]best;
 integer i,free_slot,existing;reg[2:0]score;reg matches;reg[7:0]error;
 assign cfg_ready=!busy&&!cfg_result_valid&&!result_valid;
 assign query_ready=!busy&&!cfg_valid&&!cfg_result_valid&&!result_valid;
 always @*begin
 free_slot=-1;existing=-1;score=0;matches=0;
 for(i=0;i<ENTRIES;i=i+1)begin
 if(!valid[i]&&free_slot<0)free_slot=i;
 if(valid[i]&&match_tag[i][111:0]==cfg_payload[175:64])existing=i;
 end
 if(busy)begin
 matches=valid[index]&&match_tag[index][111:96]==selector&&
 (match_tag[index][31:0]==tag[31:0]||match_tag[index][31:0]==32'hffffffff)&&
 (match_tag[index][63:32]==tag[63:32]||match_tag[index][63:32]==32'hffffffff)&&
 (match_tag[index][95:64]==tag[95:64]||match_tag[index][95:64]==32'hffffffff);
 score={match_tag[index][95:64]==tag[95:64],match_tag[index][63:32]==tag[63:32],match_tag[index][31:0]==tag[31:0]};
 end
 end
 integer k,slot,z;
 always @*begin
 slot=existing>=0?existing:free_slot;error=0;
 if(cfg_payload[63:48]!=3||cfg_payload[31:0]!=32'h31434d41||cfg_payload[47:32]!=1||cfg_payload[195:192]!=0)error=2;
 if(!(cfg_payload[175:160]==2||cfg_payload[175:160]==4||cfg_payload[175:160]==5||cfg_payload[175:160]==6||cfg_payload[175:160]==7||cfg_payload[175:160]==9||cfg_payload[175:160]==13||cfg_payload[175:160]==16'h0104||cfg_payload[175:160]==16'h0109))error=2;
 if(slot<0)error=4;
 for(z=0;z<6;z=z+1)if(pin_valid[z]&&
 (cfg_payload[95:64]==32'hffffffff||cfg_payload[95:64]==pin_tags[z*96+:32])&&
 (cfg_payload[127:96]==32'hffffffff||cfg_payload[127:96]==pin_tags[z*96+32+:32])&&
 (cfg_payload[159:128]==32'hffffffff||cfg_payload[159:128]==pin_tags[z*96+64+:32]))error=2;
 end
 wire [399:0] payload_q;
 reg [111:0] result_tag;
 assign result_payload={payload_q[399:64],result_tag,payload_q[63:0]};
 skegs_sram #(.WIDTH(400),.DEPTH(ENTRIES),.AW(8),.PW(64),.PD(128),.PA(7)) binding_payload(
  .clk(clk),.re(rst_n&&!clear&&busy&&matches&&(!found||score>best)),.ra(index),.q(payload_q),
  .we(rst_n&&!clear&&cfg_valid&&cfg_ready&&error==0),.wa(slot[7:0]),.d({cfg_payload[511:176],cfg_payload[63:0]}));
 always @(posedge clk)begin
 if(!rst_n||clear)begin valid<=0;busy<=0;cfg_result_valid<=0;result_valid<=0;found<=0;best<=0;end
 else begin
 if(cfg_result_valid&&cfg_result_ready)cfg_result_valid<=0;
 if(result_valid&&result_ready)result_valid<=0;
 if(retire_valid)for(k=0;k<ENTRIES;k=k+1)if(valid[k]&&match_tag[k][95:0]==retire_tag)valid[k]<=0;
 if(cfg_valid&&cfg_ready)begin
 if(error==0)begin valid[slot]<=1;match_tag[slot]<=cfg_payload[175:64];end
 cfg_result_payload<={cfg_payload[255:192],32'd64,error,16'b0,cfg_payload[175:160],cfg_payload[159:64]};cfg_result_valid<=1;
 end
 if(query_valid&&query_ready)begin tag<=query_tag;selector<=query_selector;result_owner<=query_owner;index<=0;found<=0;best<=0;busy<=1;end
 if(busy)begin
 if(matches&&(!found||score>best))begin result_tag<=match_tag[index];best<=score;found<=1;end
 if(index==ENTRIES-1)begin result_status<=(found||matches)?0:2;result_valid<=1;busy<=0;end
 else index<=index+1'b1;
 end
 end
 end
endmodule

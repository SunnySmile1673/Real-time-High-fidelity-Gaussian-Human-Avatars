// Fixed V7 T3_Q500 production module; see external release documentation.
module m02_memory(input wire clk,rst_n,start,cancel,write,
 input wire [31:0] epoch,local_id,task_id,input wire [15:0] object_id,
 input wire [63:0] address,input wire [9:0] bits,input wire [511:0] data,
 output wire busy,output reg done,output reg [7:0] status,output reg [511:0] result,
 output wire i0210r_valid,input wire i0210r_ready,output wire [255:0] i0210r_payload,
 input wire i1002d_valid,output wire i1002d_ready,input wire [321:0] i1002d_payload,
 output wire i0210a_valid,input wire i0210a_ready,output wire [255:0] i0210a_payload,
 output wire i0210w_valid,input wire i0210w_ready,output wire [321:0] i0210w_payload,
 input wire i1002e_valid,output wire i1002e_ready,input wire [231:0] i1002e_payload,
 output reg [31:0] read_transactions,write_transactions,read_bytes,write_bytes);
 reg [2:0] state;reg [31:0] seq,tx;reg [255:0] req;
 reg [511:0] buffer;reg [9:0] total,offset;reg canceled;
 reg read_eop,read_event;
 wire dv,dr,ev,er;wire [321:0] dp;wire [231:0] ep;
 wire event_match=ep[95:0]==req[95:0]&&ep[127:96]=={16'b0,req[151:136]}&&ep[231:168]==req[215:152];
 wire [7:0] nb=(total-offset)>128?8'd128:(total-offset);
 wire last=(offset+nb==total);
 wire [127:0] mask=nb==128?{128{1'b1}}:((128'b1<<nb)-1'b1);
 wire [127:0] wd=(buffer>>offset)&mask;
 wire [7:0] rn=dp[183:176];
 wire [32:0] next_read_bytes={1'b0,read_bytes}+{1'b0,req[247:216]};
 wire [32:0] next_write_bytes={1'b0,write_bytes}+{1'b0,req[247:216]};
 wire tags_ok=dp[127:0]==req[127:0]&&dp[143:128]==req[151:136];
 wire [127:0] rmask=rn==128?{128{1'b1}}:((128'b1<<rn)-1'b1);
 assign busy=state!=0;
 assign i0210r_valid=state==1;assign i0210r_payload=req;
 assign i0210a_valid=state==3;assign i0210a_payload=req;
 assign i0210w_valid=state==4;
 assign i0210w_payload={wd,8'b0,last,(offset==0),nb,{22'b0,offset},req[151:136],tx,req[95:0]};
 // Separate finite FIFOs break all external ready loops. Reserved headroom=1.
 wire din_ready,ein_ready;wire [4:0] dlevel;wire [3:0] elevel;
 assign i1002d_ready=din_ready&&dlevel<15;
 assign i1002e_ready=ein_ready&&elevel<7;
 m02_fifo #(.W(322),.DEPTH(16)) dq(clk,rst_n,1'b0,i1002d_valid&&i1002d_ready,din_ready,i1002d_payload,dv,dr,dp,dlevel);
 m02_fifo #(.W(232),.DEPTH(8)) eq(clk,rst_n,1'b0,i1002e_valid&&i1002e_ready,ein_ready,i1002e_payload,ev,er,ep,elevel);
 // Always sink stale responses. A read owns both data and a terminal event;
 // serial issuance prevents ambiguity in the event's transaction-less tags.
 assign dr=1'b1;assign er=state==2||state==5||state==0||((state==3||state==4)&&ev&&event_match&&ep[135:128]!=0);
 always @(posedge clk)begin
  if(!rst_n)begin
   state<=0;seq<=0;done<=0;status<=0;read_transactions<=0;write_transactions<=0;read_bytes<=0;write_bytes<=0;
  end else begin
   done<=0;
   if(cancel&&busy)canceled<=1;
   case(state)
    0:if(start)begin
     status<=0;canceled<=cancel;total<=bits;offset<=0;buffer<=data;result<=0;read_eop<=0;read_event<=0;
     tx<=seq;req<={8'd2,((bits+32'd7)>>3),address,object_id,(write?8'd1:8'd0),seq,task_id,local_id,epoch};
     if(seq==32'hffffffff)begin status<=7;done<=1;end
     else begin seq<=seq+1'b1;state<=write?3:1;end
    end
    1:if(i0210r_ready)begin
     state<=2;read_transactions<=read_transactions+1'b1;
     read_bytes<=next_read_bytes[32]?32'hffffffff:next_read_bytes[31:0];
     if(next_read_bytes[32])status<=7;
    end
    2:begin
     if(ev&&event_match)begin
      read_event<=1;
      if(ep[135:128]!=0)begin status<=ep[135:128];read_eop<=1;end
      else if(ep[167:136]!=req[247:216])begin status<=2;read_eop<=1;end
     end
     if(dv&&tags_ok&&!read_eop)begin
     if(dp[193:186]!=0)status<=dp[193:186];
     else if(!tags_ok||dp[175:144]!=offset||rn!=nb||dp[184]!=(offset==0)||dp[185]!=last||((dp[321:194]&~rmask)!=0))status<=2;
     if(rn<=128 && offset+rn<=512)result<=result|({384'b0,dp[321:194]}<<offset);
     offset<=offset+rn;
     if(dp[185])read_eop<=1;
     end
     if(read_eop&&read_event)begin state<=0;done<=1;if(canceled||cancel)status<=6;end
    end
    3:if(i0210a_ready)begin
     state<=4;write_transactions<=write_transactions+1'b1;
     write_bytes<=next_write_bytes[32]?32'hffffffff:next_write_bytes[31:0];
     if(next_write_bytes[32])status<=7;
    end
    4:if(i0210w_ready)begin
     offset<=offset+nb;if(last)state<=5;
    end
    5:if(ev&&event_match)begin
     state<=0;done<=1;
     if(canceled||cancel)status<=6;
     else if(ep[95:0]!=req[95:0]||ep[127:96]!={16'b0,req[151:136]}||ep[231:168]!=req[215:152])status<=2;
     else if(ep[135:128]!=0)status<=ep[135:128];
     else if(ep[167:136]!=req[247:216])status<=2;
    end
    default:state<=0;
   endcase
   // Admission errors may terminate a write before any data beat is accepted.
   if((state==3||state==4)&&ev&&er&&event_match&&ep[135:128]!=0)begin
    state<=0;done<=1;status<=canceled||cancel?8'd6:ep[135:128];
   end
  end
 end
endmodule

`timescale 1ns/1ps
module tb_ct_run;
reg clk=0;always #5 clk=~clk;
reg rst_n=0,start=0,cancel=0,ready=0;wire idle,drained,done,finish_req;wire[7:0]failure;
wire pv;wire[7:0]pi;wire[63:0]pd;integer cycle=0,n=0,phase=1;reg[255:0]seen=0;reg[71:0]held;reg stalled=0;
wire fv,fr,gr,qv,qr,sr;wire[31:0]fi;wire[223:0]qp;
reg gv=0,sv=0;reg[15:0]gid=0;reg[217:0]sp=0;
assign fr=!gv;assign qr=(!sv||sr)&&(cycle%5!=0);
always @(posedge clk)begin
 if(!rst_n)begin gv<=0;sv<=0;end
 else begin
  if(gv&&gr)gv<=0;
  if(fv&&fr)begin gv<=1;gid<=fi;end
  if(sv&&sr)sv<=0;
  if(qv&&qr)begin sv<=1;sp<={8'd0,1'b0,1'b0,16'hffc0,qp[191:0]};end
 end
end
m09_lane dut(.clk(clk),.rst_n(rst_n),.start(start),.epoch(32'd7),.local_id(32'd1),.task_id(32'd2),
 .tile(16'd0),.width(16'd16),.height(16'd16),.count(32'd2),.background(48'h3a0038003400),
 .pause(1'b0),.cancel(cancel),.idle(idle),.drained(drained),.done(done),.failure(failure),
 .finish_request(finish_req),.finish_grant(finish_req),.fetch_valid(fv),.fetch_ready(fr),.fetch_index(fi),.gid_valid(gv),.gid_ready(gr),.gid(gid),.color(48'b0),.keep_mask(4'hf),
 .req_valid(qv),.req_ready(qr),.req_payload(qp),.rsp_valid(sv),.rsp_ready(sr),.rsp_payload(sp),.pixel_valid(pv),.pixel_ready(ready),.pixel_index(pi),.pixel_data(pd),
 .blend_ready_external(1'b0),.blend_result_valid(1'b0),.blend_result(193'b0),.blend_empty(1'b1));
always @(negedge clk)begin cycle=cycle+1;ready=(cycle%7)>=3;if(cycle>30000)begin $display("FAIL timeout");$finish;end end
always @(posedge clk)if(rst_n)begin
 if(failure!=0)begin $display("FAIL lane failure %d",failure);$finish;end
 if(stalled&&!cancel&&phase==1&&(!pv||{pi,pd}!==held))begin $display("FAIL backpressure hold");$finish;end
 stalled=pv&&!ready;held={pi,pd};
 if(pv&&ready&&phase==1)begin
  if(seen[pi]||pd!==64'h3a00320030002c00)begin $display("FAIL CT finish p=%d data=%h",pi,pd);$finish;end
  seen[pi]=1;n=n+1;
 end
end
initial begin
 repeat(2)@(negedge clk);rst_n=1;start=1;@(negedge clk);start=0;
 wait(done);@(negedge clk);
 if(dut.issued!=512||dut.committed!=512)begin $display("FAIL request count %d commit %d",dut.issued,dut.committed);$finish;end
 if(n!=256||seen!=={256{1'b1}})begin $display("FAIL missing pixels %d",n);$finish;end
 $display("PASS CT RUN two alpha contributions, 512 commits, all pixels, request/response/output backpressure");$finish;
end
endmodule

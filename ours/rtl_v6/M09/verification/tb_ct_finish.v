`timescale 1ns/1ps
module tb_ct_finish;
reg clk=0;always #5 clk=~clk;
reg rst_n=0,start=0,cancel=0,ready=0;wire idle,drained,done,finish_req;wire[7:0]failure;
wire pv;wire[7:0]pi;wire[63:0]pd;integer cycle=0,n=0,phase=0;reg[255:0]seen=0;reg[71:0]held;reg stalled=0;
m09_lane dut(.clk(clk),.rst_n(rst_n),.start(start),.epoch(32'd7),.local_id(32'd1),.task_id(32'd2),
 .tile(16'd0),.width(16'd16),.height(16'd16),.count(32'd0),.background(48'h3a0038003400),
 .pause(1'b0),.cancel(cancel),.idle(idle),.drained(drained),.done(done),.failure(failure),
 .finish_request(finish_req),.finish_grant(finish_req),.fetch_ready(1'b1),.gid_valid(1'b0),.gid(16'b0),.color(48'b0),.keep_mask(4'hf),
 .req_ready(1'b1),.rsp_valid(1'b0),.rsp_payload(218'b0),.pixel_valid(pv),.pixel_ready(ready),.pixel_index(pi),.pixel_data(pd),
 .blend_ready_external(1'b0),.blend_result_valid(1'b0),.blend_result(193'b0),.blend_empty(1'b1));
always @(negedge clk)begin cycle=cycle+1;ready=(cycle%7)>=3;if(cycle>30000)begin $display("FAIL timeout");$finish;end end
always @(posedge clk)if(rst_n)begin
 if(failure!=0)begin $display("FAIL lane failure %d",failure);$finish;end
 if(stalled&&!cancel&&phase==1&&(!pv||{pi,pd}!==held))begin $display("FAIL backpressure hold");$finish;end
 stalled=pv&&!ready;held={pi,pd};
 if(pv&&ready&&phase==1)begin
  if(seen[pi]||pd!==64'h00003a0038003400)begin $display("FAIL CT finish p=%d data=%h",pi,pd);$finish;end
  seen[pi]=1;n=n+1;
 end
end
initial begin
 repeat(2)@(negedge clk);rst_n=1;start=1;@(negedge clk);start=0;
 wait(pv);repeat(11)@(negedge clk);cancel=1;@(negedge clk);cancel=0;
 wait(idle);@(negedge clk);phase=1;stalled=0;start=1;@(negedge clk);start=0;
 wait(done);@(negedge clk);
 if(n!=256||seen!=={256{1'b1}})begin $display("FAIL missing pixels %d",n);$finish;end
 $display("PASS CT FINISH 256 pixels, both banks, backpressure, cancel and restart");$finish;
end
endmodule

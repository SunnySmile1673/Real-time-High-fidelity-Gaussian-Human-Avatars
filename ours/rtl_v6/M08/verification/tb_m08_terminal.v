`timescale 1ns/1ps
module tb_m08_terminal;
 reg clk=0;always #1 clk=~clk;reg rst_n=0,stop=0,pending=0;
 reg [16:0]cv=0,cw=0;wire[16:0]cr,rv,wr,done;reg[1087:0]addr=0;reg[543:0]bytes=0;reg[271:0]obj=0;
 wire[127:0]data;wire[7:0]status;wire idle;wire r,a,w,dr,er;reg rr=1,ar=1,ww=1,d=0,e=0;
 wire[255:0]rp,ap;wire[321:0]wp;reg[321:0]dp=0;reg[231:0]ep=0;wire[63:0]rb,wb;wire[31:0]tx;
 wire[2175:0]wd=0;
 m08_memory dut(.clk(clk),.rst_n(rst_n),.stop(stop),.read_pending(pending),.epoch(32'd11),.local_id(32'd1),.task_id(32'd5),
 .c_valid(cv),.c_ready(cr),.c_write(cw),.c_addr(addr),.c_bytes(bytes),.c_object(obj),.c_rvalid(rv),.c_rready(17'h1ffff),.c_rdata(data),
 .c_wvalid(17'h1ffff),.c_wready(wr),.c_wdata(wd),.c_done(done),.c_status(status),.idle(idle),
 .i0810r_valid(r),.i0810r_ready(rr),.i0810r_payload(rp),.i0810a_valid(a),.i0810a_ready(ar),.i0810a_payload(ap),
 .i0810w_valid(w),.i0810w_ready(ww),.i0810w_payload(wp),.i1008d_valid(d),.i1008d_ready(dr),.i1008d_payload(dp),
 .i1008e_valid(e),.i1008e_ready(er),.i1008e_payload(ep),.read_bytes(rb),.write_bytes(wb),.transactions(tx));

 integer cycles=0,completed=0,received=0;reg[7:0]expected=0;reg[255:0]saved;
 always @(posedge clk)if(rst_n)begin
  cycles=cycles+1;if(cycles>2000)fail("watchdog");
  if(|rv)received=received+1;
  if(|done)begin
   if(status!==expected)fail("wrong terminal status");
   completed=completed+1;$display("TERMINAL %0d status=%0d cycle=%0d",completed,status,cycles);
  end
 end
 task fail;input[1023:0]why;begin $display("FAIL %0s",why);$finish;end endtask
 task request_read;
 begin
  @(negedge clk);addr[63:0]=64'h1000;bytes[31:0]=32;obj[15:0]=9;cv[0]=1;
  @(posedge clk);while(!cr[0])@(posedge clk);@(negedge clk);cv[0]=0;
  wait(r);saved=rp;@(posedge clk);@(negedge clk);
 end endtask
 task event_send;input[7:0]code;input[31:0]length;
 begin
  @(negedge clk);ep={saved[215:152],length,code,16'd0,saved[151:136],saved[95:0]};e=1;
  @(posedge clk);while(!er)@(posedge clk);@(negedge clk);e=0;
 end endtask
 task beat;input[31:0]offset;input last;
 begin
  @(negedge clk);dp={128'd1,8'd0,last,(offset==0),8'd128,offset,saved[151:136],saved[127:0]};d=1;
  @(posedge clk);while(!dr)@(posedge clk);@(negedge clk);d=0;
 end endtask
 initial begin
  repeat(3)@(negedge clk);rst_n=1;
  // Completion can reach the event channel before data buffered at boundary.
  request_read;event_send(0,32);repeat(4)@(negedge clk);
  if(completed!=0||idle)fail("success before data EOP");
  beat(0,0);beat(128,1);wait(completed==1);
  request_read;beat(0,0);beat(128,1);repeat(4)@(negedge clk);
  if(completed!=1||idle)fail("success before terminal event");
  event_send(0,32);wait(completed==2);
  // Error without EOP still waits for already buffered stale beats to drain.
  request_read;expected=1;pending=1;event_send(1,32);repeat(3)@(negedge clk);
  if(completed!=2)fail("error released before FIFO drain");
  beat(0,0);if(received!=4)fail("stale error beat reached client");
  pending=0;wait(completed==3);repeat(3)@(negedge clk);
  // ACK/event byte count is checked; no conversion to element count.
  expected=2;request_read;event_send(0,1);wait(completed==4);
  // Flush drains an already issued read through both terminal channels.
  expected=0;request_read;stop=1;beat(0,0);beat(128,1);event_send(0,32);wait(completed==5);
  repeat(3)@(negedge clk);stop=0;if(!idle)fail("flush credit leak");
  $display("PASS terminal order, error-no-EOP FIFO drain, byte count, admitted cancel drain");$finish;
 end
endmodule

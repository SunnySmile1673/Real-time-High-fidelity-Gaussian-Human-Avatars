`timescale 1ns/1ps
module tb_m08_cancel_io;
reg clk=0;always #1 clk=~clk;
reg rst_n=0,stop=0,pending=0;
reg[16:0]cv=0,cw=0,client_read_ready=0,client_write_valid=0;
wire[16:0]cr,rv,wr,done;reg[1087:0]addr=0;reg[543:0]bytes=0;reg[271:0]obj=0;
wire[127:0]data;wire[7:0]status;wire idle,r,a,w,dr,er;
reg rr=0,ar=0,ww=0,d=0,e=0;wire[255:0]rp,ap;wire[321:0]wp;
reg[321:0]dp=0;reg[231:0]ep=0;wire[63:0]rb,wb;wire[31:0]tx;
wire[2175:0]wd={17{128'h0123456789abcdef0011223344556677}};
m08_memory dut(.clk(clk),.rst_n(rst_n),.stop(stop),.read_pending(pending),.epoch(32'd11),.local_id(32'd1),.task_id(32'd5),
 .c_valid(cv),.c_ready(cr),.c_write(cw),.c_addr(addr),.c_bytes(bytes),.c_object(obj),
 .c_rvalid(rv),.c_rready(client_read_ready),.c_rdata(data),.c_wvalid(client_write_valid),.c_wready(wr),.c_wdata(wd),
 .c_done(done),.c_status(status),.idle(idle),.i0810r_valid(r),.i0810r_ready(rr),.i0810r_payload(rp),
 .i0810a_valid(a),.i0810a_ready(ar),.i0810a_payload(ap),.i0810w_valid(w),.i0810w_ready(ww),.i0810w_payload(wp),
 .i1008d_valid(d),.i1008d_ready(dr),.i1008d_payload(dp),.i1008e_valid(e),.i1008e_ready(er),.i1008e_payload(ep),
 .read_bytes(rb),.write_bytes(wb),.transactions(tx));
integer cycles=0,completed=0;reg[7:0]expected=0;reg[255:0]saved;reg[321:0]held;
task fail;input[1023:0]why;begin $display("FAIL M08_CANCEL_IO %0s state0=%d state1=%d",why,dut.state[0],dut.state[1]);$finish;end endtask
always @(posedge clk)if(rst_n)begin
 cycles=cycles+1;if(cycles>5000)fail("watchdog");
 if(|done)begin if(status!==expected)fail("terminal status");completed=completed+1;end
 if(stop&&|rv)fail("cancelled read delivered to stopped client");
end
task issue;input integer client;input write_op;
begin
 @(negedge clk);addr[client*64+:64]=64'h1000+client*256;bytes[client*32+:32]=32;obj[client*16+:16]=9;
 cw[client]=write_op;cv[client]=1;@(posedge clk);while(!cr[client])@(posedge clk);@(negedge clk);cv[client]=0;
 if(write_op)begin wait(a);saved=ap;end else begin wait(r);saved=rp;end
 @(negedge clk);
end
endtask
task address_take;input write_op;
begin if(write_op)ar=1;else rr=1;@(negedge clk);ar=0;rr=0;end
endtask
task event_send;input[7:0]code;input[31:0]length;
begin
 @(negedge clk);ep={saved[215:152],length,code,16'd0,saved[151:136],saved[95:0]};e=1;
 @(posedge clk);while(!er)@(posedge clk);@(negedge clk);e=0;
end
endtask
task accept_abort;input[31:0]offset;
begin
 wait(w);@(negedge clk);
 if(wp[193:186]!=6||!wp[185]||wp[184]!=(offset==0)||wp[183:176]!=0||wp[175:144]!=offset||wp[321:194]!=0||wp[127:0]!=saved[127:0])fail("bad terminal abort");
 ww=1;@(negedge clk);ww=0;
end
endtask
task beat;input[31:0]offset;input last;
begin
 @(negedge clk);dp={128'd1,8'd0,last,(offset==0),8'd128,offset,saved[151:136],saved[127:0]};d=1;
 @(posedge clk);while(!dr)@(posedge clk);@(negedge clk);d=0;
end
endtask
initial begin
 repeat(3)@(negedge clk);rst_n=1;
 // No compute write data after stop: still emit a real terminal abort.
 expected=6;issue(0,1);address_take(1);stop=1;accept_abort(0);event_send(6,0);wait(completed==1);
 repeat(3)@(negedge clk);if(!idle)fail("cancel write credit leak");stop=0;
 // Early error on the write address handshake, with producer absent.
 expected=5;issue(1,1);held={66'd0,ap};stop=1;
 repeat(3)begin @(negedge clk);if(!a||ap!==held[255:0])fail("held address changed");end
 ep={saved[215:152],32'd0,8'd5,16'd0,saved[151:136],saved[95:0]};e=1;ar=1;
 @(negedge clk);e=0;ar=0;stop=0;accept_abort(0);wait(completed==2);
 repeat(3)@(negedge clk);if(!idle)fail("early write error leak");
 // A held normal data beat survives backpressure; abort follows it.
 expected=6;issue(0,1);address_take(1);client_write_valid[0]=1;
 @(posedge clk);while(!wr[0])@(posedge clk);@(negedge clk);client_write_valid[0]=0;
 wait(w);held=wp;stop=1;
 repeat(3)begin @(negedge clk);if(!w||wp!==held)fail("held data changed");end
 ww=1;@(negedge clk);ww=0;accept_abort(128);event_send(6,0);wait(completed==3);
 repeat(3)@(negedge clk);stop=0;if(!idle)fail("partial abort leak");
 // Cancelled reader's stopped client cannot block the admitted stream.
 expected=0;issue(0,0);address_take(0);stop=1;beat(0,0);beat(128,1);event_send(0,32);wait(completed==4);
 repeat(3)@(negedge clk);stop=0;if(!idle)fail("cancel read credit leak");
 // Error completion may precede already-buffered data. Drain before reuse.
 expected=6;issue(0,0);address_take(0);stop=1;pending=1;event_send(6,0);
 repeat(3)@(negedge clk);if(completed!=4)fail("read error before buffer drain");
 beat(0,0);pending=0;wait(completed==5);repeat(3)@(negedge clk);stop=0;
 if(!idle)fail("read error leak");
 $display("PASS M08_CANCEL_IO stopped producers, early ACK, stable held words, cancelled read and boundary drain");$finish;
end
endmodule

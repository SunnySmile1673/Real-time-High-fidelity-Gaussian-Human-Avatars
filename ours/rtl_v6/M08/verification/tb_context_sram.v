`timescale 1ns/1ps
module context_case #(parameter ID=0)(output reg finished);
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0,clear=0,stop=0,start=0,release_ctx=0;
 wire idle,done;wire [7:0] error;wire [63:0] final_base;
 wire req_valid,req_write;reg req_ready=0;
 wire [63:0] req_addr;wire [31:0] req_bytes;wire [15:0] req_object;
 reg rd_valid=0;wire rd_ready;reg [127:0] rd_data=0;
 wire wr_valid;reg wr_ready=0;wire [127:0] wr_data;
 reg io_done=0;wire cmp_valid;reg cmp_ready=1,cmp_result=0,cmp_left=0;
 wire [63:0] cmp_a,cmp_b;wire [31:0] cmp_seq;reg [31:0] result_seq=0;
 localparam N=513;
 m08_context #(.ID(ID)) dut(.clk(clk),.rst_n(rst_n),.clear(clear),.stop(stop),.start(start),.release_ctx(release_ctx),.pair_only(1'b0),
 .source_base(64'h1000),.dest_base(64'h10000),.item_count(N),.run_width(32'd1),.tile(16'd0),.n_gaussian(N),.descriptor_base(64'h20000),.tile_offset(32'd0),.epoch(32'd1),.local_id(ID),.task_id(32'd1),
 .idle(idle),.done(done),.error(error),.final_base(final_base),.req_valid(req_valid),.req_ready(req_ready),.req_write(req_write),.req_addr(req_addr),.req_bytes(req_bytes),.req_object(req_object),
 .rd_valid(rd_valid),.rd_ready(rd_ready),.rd_data(rd_data),.wr_valid(wr_valid),.wr_ready(wr_ready),.wr_data(wr_data),.io_done(io_done),.io_status(8'd0),.cmp_valid(cmp_valid),.cmp_ready(cmp_ready),.cmp_a(cmp_a),.cmp_b(cmp_b),.cmp_seq(cmp_seq),.cmp_result(cmp_result),.cmp_left(cmp_left),.result_seq(result_seq));
 reg [63:0] memory[0:2047];reg busy=0,writing=0,descriptor=0,ack=0;
 integer base=0,pos=0,words=0,i,cycles=0,checks=0,seed;
 function integer index;input [63:0] addr;begin index=addr>=64'h10000 ? 1024+(addr-64'h10000)/8 : (addr-64'h1000)/8;end endfunction
 // All stimulus changes on falling edges. The memory model is external DMA,
 // not a backdoor into DUT SRAM.
 always @(negedge clk)begin
  req_ready=!busy&&!ack;wr_ready=busy&&writing&&(($random(seed)&3)!=0);
  rd_valid=busy&&!writing;
  if(rd_valid)rd_data={pos+1<words?memory[base+pos+1]:64'b0,memory[base+pos]};
  io_done=ack;ack=0;
 end
 always @(posedge clk)begin
  cmp_result<=cmp_valid&&cmp_ready;
  if(cmp_valid&&cmp_ready)begin cmp_left<=cmp_a<=cmp_b;result_seq<=cmp_seq;end
  if(rst_n)begin
   cycles=cycles+1;if(cycles>200000)begin $display("FAIL context timeout ID=%0d",ID);$finish;end
   if(req_valid&&req_ready)begin busy=1;writing=req_write;descriptor=req_addr>=64'h20000;base=index(req_addr);pos=0;words=req_bytes/8;end
   else if(busy)begin
    if((writing&&wr_valid&&wr_ready)||(!writing&&rd_valid&&rd_ready))begin
     if(writing&&!descriptor)begin memory[base+pos]=wr_data[63:0];if(pos+1<words)memory[base+pos+1]=wr_data[127:64];end
     pos=pos+2;if(pos>=words)begin busy=0;ack=1;end
    end
   end
  end
 end
 initial begin
  finished=0;seed=29+ID;
  for(i=0;i<N;i=i+1)memory[i]=((N-1-i)<<18)|(N-1-i);
  repeat(3)@(negedge clk);rst_n=1;start=1;@(negedge clk);start=0;
  wait(done);@(negedge clk);
  if(error!=0)begin $display("FAIL context error ID=%0d error=%0d",ID,error);$finish;end
  base=index(final_base);
  for(i=0;i<N;i=i+1)begin
   checks=checks+1;if(memory[base+i]!==((i<<18)|i))begin $display("FAIL context sort ID=%0d index=%0d value=%h",ID,i,memory[base+i]);$finish;end
  end
  clear=1;@(negedge clk);clear=0;if(!idle)begin $display("FAIL context clear");$finish;end
  $display("PASS CONTEXT ID=%0d checks=%0d seed=%0d cycles=%0d",ID,checks,29+ID,cycles);finished=1;
 end
endmodule
module tb_context_sram;
 wire [15:0] done;
 genvar i;generate for(i=0;i<16;i=i+1)begin:contexts context_case #(.ID(i)) c(done[i]);end endgenerate
 initial begin wait(&done);$display("PASS CONTEXT ALL16");$finish;end
endmodule

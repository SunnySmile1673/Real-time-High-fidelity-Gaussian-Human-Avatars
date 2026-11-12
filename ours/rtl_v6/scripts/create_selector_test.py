from pathlib import Path
r=Path(__file__).resolve().parents[1];d=r/'M04/verification';d.mkdir(exist_ok=True)
(d/'tb_geometry_select.v').write_text('''`timescale 1ns/1ps
module tb_geometry_select;
reg clk=0; always #5 clk=~clk;
reg rst_n=0,cancel=0;reg [31:0] offset=0;
wire [127:0] result;
m04_geometry dut(.clk(clk),.rst_n(rst_n),.cancel(cancel),.start(1'b0),.write_offset(offset),.write_data(result));
integer i,j,k,phase,bc,base,errors=0,checks=0;
reg [127:0] expected;reg [31:0] rel;
task check;
begin
 #1; rel=offset-dut.first*(phase?128:384);expected=0;
 if(phase)begin if(rel<bc*128)expected=dut.kernel_saved[rel/128];end
 else if(rel<bc*384)expected=dut.saved[rel/384][(rel%384)+:128];
 checks=checks+1;
 if(result!==expected)begin errors=errors+1;if(errors<5)$display("FAIL offset=%h rel=%h actual=%h expected=%h",offset,rel,result,expected);end
end endtask
initial begin
 #11;rst_n=1;
 for(i=0;i<8;i=i+1)begin
  for(j=0;j<12;j=j+1)dut.saved[i][j*32+:32]=$random;
  for(j=0;j<4;j=j+1)dut.kernel_saved[i][j*32+:32]=$random;
 end
 for(phase=0;phase<2;phase=phase+1)begin
 dut.kernel_phase=phase;
 for(bc=0;bc<=8;bc=bc+1)begin dut.batch_count=bc;
 for(base=0;base<3;base=base+1)begin
 dut.first=(base==0?0:base==1?8:19992);
 for(k=0;k<3200;k=k+1)begin offset=dut.first*(phase?128:384)+k;check;end
 offset=32'hffffffff;check;offset=dut.first*(phase?128:384)-1;check;
 end end end
 // Reset and cancel abort states, independent of the combinational selector.
 cancel=1;#11;if(dut.busy!==0||dut.write_valid!==0||dut.req_valid!==0)errors=errors+1;
 cancel=0;rst_n=0;#11;if(dut.busy!==0)errors=errors+1;
 if(errors==0)$display("PASS GEOMETRY SELECT checks=%0d",checks);else $display("FAIL errors=%0d",errors);
 $finish;
end
endmodule
''')

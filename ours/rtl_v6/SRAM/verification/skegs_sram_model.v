`timescale 1ns/1ps
// Project model, NOT a vendor model. Never initialize unprogrammed memory.
module skegs_sram_model #(parameter W=32,D=512,A=9)(
 input clk,re,input [A-1:0] ra,output reg [W-1:0] q,
 input we,input [A-1:0] wa,input [W-1:0] d);
 reg [W-1:0] mem[0:D-1];
 integer reads=0,writes=0,collisions=0;
 always @(posedge clk)begin
  if(re)begin
   reads=reads+1;
   if(we&&ra==wa)begin
    collisions=collisions+1;q<={W{1'bx}};
    $display("SRAM_COLLISION %m address=%0d time=%0t",ra,$time);
   end else q<=mem[ra];
  end
  if(we)begin writes=writes+1;mem[wa]<=d;end
 end
endmodule

module skegs_sram_masked_model #(parameter W=32,D=512,A=9)(
 input clk,re,input [A-1:0] ra,output reg [W-1:0] q,
 input we,input [A-1:0] wa,input [W-1:0] d,wmask);
 reg [W-1:0] mem[0:D-1];
 integer reads=0,writes=0,collisions=0;
 integer bit_index;
 always @(posedge clk)begin
  if(re)begin
   reads=reads+1;
   if(we&&ra==wa)begin
    collisions=collisions+1;q<={W{1'bx}};
    $display("SRAM_COLLISION %m address=%0d time=%0t",ra,$time);
   end else q<=mem[ra];
  end
  if(we)begin writes=writes+1;for(bit_index=0;bit_index<W;bit_index=bit_index+1)if(wmask[bit_index])mem[wa][bit_index]<=d[bit_index];end
 end
endmodule

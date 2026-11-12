// Passive counters only; this file is never part of any DC RTL file list.
// Reduce passive valid-bit buses instead of updating hundreds of identical
// per-lane counters. This changes the observer only, never DUT timing/inputs.
genvar v7_g;
wire[63:0]v7_net_valid,v7_geo_valid,v7_add0,v7_add1,v7_add2;
wire[23:0]v7_blend_ce,v7_rgb_valid,v7_T_valid,v7_stop_valid;
generate for(v7_g=0;v7_g<64;v7_g=v7_g+1)begin:v7_observe_m04
 assign v7_net_valid[v7_g]=dut.u04.arithmetic[v7_g].mul.v1;
 assign v7_geo_valid[v7_g]=dut.u04.arithmetic[v7_g].mul.phase>=1&&dut.u04.arithmetic[v7_g].mul.phase<=4;
 assign v7_add0[v7_g]=dut.u04.arithmetic[v7_g].add.valid;
 assign v7_add1[v7_g]=dut.u04.arithmetic[v7_g].add.v1;
 assign v7_add2[v7_g]=dut.u04.arithmetic[v7_g].add.v2;
end endgenerate
generate for(v7_g=0;v7_g<24;v7_g=v7_g+1)begin:v7_observe_blend
 assign v7_blend_ce[v7_g]=dut.u09.pool.physical[v7_g].blend.ce;
 assign v7_rgb_valid[v7_g]=dut.u09.pool.physical[v7_g].blend.ce&&dut.u09.pool.physical[v7_g].blend.v[8];
 assign v7_T_valid[v7_g]=dut.u09.pool.physical[v7_g].blend.ce&&dut.u09.pool.physical[v7_g].blend.v[4];
 assign v7_stop_valid[v7_g]=dut.u09.pool.physical[v7_g].blend.out_valid&&dut.u09.pool.physical[v7_g].blend.out_ready&&dut.u09.pool.physical[v7_g].blend.out_stop;
end endgenerate
function integer v7_pop64;
 input[63:0]value;reg[63:0]x;begin
 x=value;x=x-((x>>1)&64'h5555555555555555);
 x=(x&64'h3333333333333333)+((x>>2)&64'h3333333333333333);
 x=(x+(x>>4))&64'h0f0f0f0f0f0f0f0f;
 x=x+(x>>8);x=x+(x>>16);x=x+(x>>32);v7_pop64=x[6:0];
 end
endfunction
reg[63:0]v7_no=0,v7_nn=0,v7_ge=0,v7_ao=0,v7_an=0;
reg[63:0]v7_ro=0,v7_rn=0,v7_to=0,v7_tn=0,v7_st=0;
always @(posedge clk)if(rst_n&&!(&sample_seen))begin
 if(!dut.u04.geometry)begin v7_no<=v7_no+64;v7_nn<=v7_nn+v7_pop64(v7_net_valid);end
 else v7_ge<=v7_ge+v7_pop64(v7_geo_valid);
 v7_ao<=v7_ao+192;v7_an<=v7_an+v7_pop64(v7_add0)+v7_pop64(v7_add1)+v7_pop64(v7_add2);
 v7_ro<=v7_ro+3*v7_pop64({40'b0,v7_blend_ce});v7_rn<=v7_rn+3*v7_pop64({40'b0,v7_rgb_valid});
 v7_to<=v7_to+2*v7_pop64({40'b0,v7_blend_ce});v7_tn<=v7_tn+2*v7_pop64({40'b0,v7_T_valid});
 v7_st<=v7_st+v7_pop64({40'b0,v7_stop_valid});
end
reg[63:0]v7_gate_compute=0,v7_wait_terminal=0,v7_wait_publish=0,v7_hit=0,v7_miss=0,v7_overlap=0;
always @(posedge clk)if(rst_n&&!(&sample_seen))begin
 if(dut.u09.gate_busy)v7_gate_compute<=v7_gate_compute+1;
 if(dut.u09.gate_owner_valid&&!dut.u09.gate_color_valid)v7_wait_terminal<=v7_wait_terminal+1;
 if(dut.u09.gate_output_valid&&dut.u09.gate_color_valid&&!dut.u09.gate_take)v7_wait_publish<=v7_wait_publish+1;
 if(dut.u09.gate_start&&dut.u09.gate_input_ready)begin
  if(dut.u09.state==5)v7_hit<=v7_hit+1;else v7_miss<=v7_miss+1;
  if(dut.u09.gate_take)v7_overlap<=v7_overlap+1;
 end
end


// Actual register bit transitions in fixed sentinels, not a watt model.
function integer v7_pop48;
 input[47:0]value;reg[63:0]x;begin
 x={16'b0,value};x=x-((x>>1)&64'h5555555555555555);
 x=(x&64'h3333333333333333)+((x>>2)&64'h3333333333333333);
 x=(x+(x>>4))&64'h0f0f0f0f0f0f0f0f;
 x=x+(x>>8);x=x+(x>>16);x=x+(x>>32);v7_pop48=x[6:0];
 end
endfunction
wire[255:0]v7_m04_flips,v7_rgb_flips,v7_m04_unknown,v7_rgb_unknown;
generate for(v7_g=0;v7_g<4;v7_g=v7_g+1)begin:v7_flip_sentinels
 localparam A=(v7_g==0?0:v7_g==1?7:v7_g==2?31:63);
 localparam B=(v7_g==0?0:v7_g==1?7:v7_g==2?15:23);
 wire[47:0]mp=dut.u04.arithmetic[A].mul.product;
 wire[143:0]bp;
 `ifdef V7_RAW_PARENT_REFERENCE
 assign bp={dut.u09.pool.physical[B].blend.red.product,dut.u09.pool.physical[B].blend.green.product,dut.u09.pool.physical[B].blend.blue.product};
 `else
 if(`V7_RGB_SPECIAL)begin
 assign bp={dut.u09.pool.physical[B].blend.exact_rgb.red.product,24'b0,dut.u09.pool.physical[B].blend.exact_rgb.green.product,24'b0,dut.u09.pool.physical[B].blend.exact_rgb.blue.product,24'b0};
 end else begin
 assign bp={dut.u09.pool.physical[B].blend.original_rgb.red.product,dut.u09.pool.physical[B].blend.original_rgb.green.product,dut.u09.pool.physical[B].blend.original_rgb.blue.product};
 end
 `endif
 reg[47:0]last_m;reg[143:0]last_b;reg[63:0]mf=0,bf=0,mu=0,bu=0;
 always @(posedge clk)if(rst_n&&!(&sample_seen))begin
  if((^mp)!==1'bx&&(^last_m)!==1'bx)mf<=mf+v7_pop48(mp^last_m);else mu<=mu+1;
  if((^bp)!==1'bx&&(^last_b)!==1'bx)bf<=bf+v7_pop48(bp[47:0]^last_b[47:0])+v7_pop48(bp[95:48]^last_b[95:48])+v7_pop48(bp[143:96]^last_b[143:96]);else bu<=bu+1;
  last_m<=mp;last_b<=bp;
 end
 assign v7_m04_flips[v7_g*64+:64]=mf;assign v7_rgb_flips[v7_g*64+:64]=bf;
 assign v7_m04_unknown[v7_g*64+:64]=mu;assign v7_rgb_unknown[v7_g*64+:64]=bu;
end endgenerate
wire[9:0]v7_cache_read_index;
`ifdef V7_RAW_PARENT_REFERENCE
assign v7_cache_read_index=dut.u09.buffer[9:0];
`else
assign v7_cache_read_index=dut.u09.color_store.ri;
`endif
reg[9:0]v7_last_cache_index;reg[63:0]v7_cache_address_bit_flips=0,v7_cache_address_unknown=0;
always @(posedge clk)if(rst_n&&!(&sample_seen))begin
 if((^v7_cache_read_index)!==1'bx&&(^v7_last_cache_index)!==1'bx)v7_cache_address_bit_flips<=v7_cache_address_bit_flips+v7_pop48({38'b0,v7_cache_read_index^v7_last_cache_index});
 else v7_cache_address_unknown<=v7_cache_address_unknown+1;
 v7_last_cache_index<=v7_cache_read_index;
end
task v7_power_dump;
integer f,j;reg[63:0]no,nn,ge,ao,an,ro,rn,to,tn,st,mf,bf,mu,bu;
begin
 no=v7_no;nn=v7_nn;ge=v7_ge;ao=v7_ao;an=v7_an;
 ro=v7_ro;rn=v7_rn;to=v7_to;tn=v7_tn;st=v7_st;mf=0;bf=0;mu=0;bu=0;
 for(j=0;j<4;j=j+1)begin mf=mf+v7_m04_flips[j*64+:64];bf=bf+v7_rgb_flips[j*64+:64];mu=mu+v7_m04_unknown[j*64+:64];bu=bu+v7_rgb_unknown[j*64+:64];end
 f=$fopen("v7_activity.txt","w");
 $fdisplay(f,"m04_NET_ungated_updates=%0d m04_NET_valid_updates=%0d m04_GEO_partial_updates=%0d m04_add_ungated_stage_updates=%0d m04_add_valid_stage_updates=%0d rgb_ungated_updates=%0d rgb_valid_updates=%0d T_ungated_updates=%0d T_valid_updates=%0d stop_pixels=%0d gate_compute=%0d wait_COLOR_terminal=%0d wait_publish=%0d cache_hit_jobs=%0d cache_miss_jobs=%0d owner_same_edge_transfer=%0d",no,nn,ge,ao,an,ro,rn,to,tn,st,v7_gate_compute,v7_wait_terminal,v7_wait_publish,v7_hit,v7_miss,v7_overlap);
 $fdisplay(f,"sample4_M04_product_bit_flips=%0d sample4x3_RGB_product_bit_flips=%0d sample4_M04_unknown_omitted=%0d sample4x3_RGB_unknown_omitted=%0d",mf,bf,mu,bu);
 $fdisplay(f,"cache_address_bit_flips=%0d cache_address_unknown_omitted=%0d",v7_cache_address_bit_flips,v7_cache_address_unknown);
 $fclose(f);
end endtask

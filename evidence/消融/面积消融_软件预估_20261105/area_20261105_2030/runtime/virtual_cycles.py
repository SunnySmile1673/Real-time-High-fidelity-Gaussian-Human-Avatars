"""Trace-driven *virtual* serial dataflow model. Never production RTL timing."""
import math,collections
import torch
from torch.utils._pytree import tree_flatten
VIEW={'detach','view','_unsafe_view','reshape','as_strided','permute','transpose','t','unsqueeze','squeeze','expand','select','slice','unbind','split','diagonal','alias','lift_fresh','resolve_conj','resolve_neg'}
ALLOC={'empty','empty_like','empty_strided','new_empty'}
SPECIAL={'exp','expm1','log','log1p','tanh','sigmoid','sqrt','rsqrt','reciprocal','div','pow','linalg_vector_norm','linalg_inv_ex','_linalg_inv_ex'}
MODEL=dict(model_id='serial-virtual-FP32-64lane-v1',f_clk_hz=500000000,bitwidth=32,mul_lanes=64,add_lanes=64,scalar_lanes=64,memory_bytes_per_cycle=16,buffer_bytes=8192,dot_outputs_per_tile=8,dot_inner_per_group=8,dot_tail_cycles=27,scalar_pipeline_cycles=3,special_pipeline_cycles=16,request_setup_cycles=2,frontend_schedule='unfused ATen operators serialized; input transfer then compute then output transfer; logical operands streamed, views free; no overlap',raster_schedule='8x8 pixel groups; all lanes execute common candidate steps; per-group maximum candidate count models divergence; tile candidate parameters loaded once per intersection',memory_scope='virtual operand stream, NOT measured DRAM or SRAM traffic',area_neutral='unverified',provenance_class='projected',boundary='pose-to-RGB modeled stages excluding sort/prefix/list-construction control; not full-pipeline FPS',rtl_validation='cycle-approximate analytic model; not validated against RTL cycle-by-cycle',assumptions='clock is target only; buffer and special latency are explicit virtual assumptions, not PDK results; no physical area/energy calibration; no claim of achieved ASIC frequency',warmup=20)
class TraceCounterMixin:
    def __init__(self):super().__init__();self.hist=collections.Counter()
    def __torch_dispatch__(self,func,types,args=(),kwargs=None):
        before=(self.total,self.mac,self.read_bytes,self.write_bytes)
        out=super().__torch_dispatch__(func,types,args,kwargs)
        op=func._schema.name.split('::')[-1]
        if op in VIEW or op in ALLOC:return out
        ys,_=tree_flatten(out);xs,_=tree_flatten((args,kwargs or {}));ys=[x for x in ys if isinstance(x,torch.Tensor)];xs=[x for x in xs if isinstance(x,torch.Tensor)]
        n=sum(x.numel() for x in ys);max_input=max([x.numel() for x in xs]+[0])
        cost=self.total-before[0];mac=self.mac-before[1];read=self.read_bytes-before[2];write=self.write_bytes-before[3]
        inner=int(args[1].shape[-1] if op=='addmm' else xs[0].shape[-1]) if mac and xs and xs[0].ndim else 0
        units=max(n,max_input) if not cost else cost
        self.hist[(op,cost,mac,read,write,n,inner,units)]+=1
        return out
    def events(self):return [list(k)+[v] for k,v in sorted(self.hist.items())]
def ceildiv(a,b):return (int(a)+b-1)//b
def event_cycles(events,model=MODEL):
    compute=memory=setup=0
    for op,ops,mac,rd,wr,n,k,units,reps in events:
        if mac:
            outputs=mac//k
            c=ceildiv(outputs,model['dot_outputs_per_tile'])*(ceildiv(k,model['dot_inner_per_group'])+model['dot_tail_cycles'])
        else:
            # Reduction arithmetic is retained; non-arithmetic indexing/copy/compare
            # gets an explicit virtual vector pass instead of disappearing.
            c=ceildiv(units,model['scalar_lanes'])+(model['special_pipeline_cycles'] if op in SPECIAL else model['scalar_pipeline_cycles'])
        compute+=reps*c
        memory+=reps*(ceildiv(rd,model['memory_bytes_per_cycle'])+ceildiv(wr,model['memory_bytes_per_cycle']))
        setup+=reps*model['request_setup_cycles']*((rd>0)+(wr>0))
    return dict(compute=compute,memory=memory,setup=setup,total=compute+memory+setup)
def frame_cycles(row,variant,model=MODEL):
    f=event_cycles(row['cycle_events'],model)
    fk=ceildiv(row['analytic_ops'],model['scalar_lanes'])
    projection=ceildiv(4500026,model['scalar_lanes'])
    color=ceildiv(5709600,model['scalar_lanes'])
    r=row['render']['variants'][variant]
    raster=24*r['vector_test_rounds']+9*ceildiv(r['pixels'],64)
    gate=ceildiv(r['gate_integer_mul'],64)
    # All variants use the same tile-stream protocol. Candidate filtering saves
    # kernel issue; it does not receive unmeasured DRAM-cache savings.
    raster_bytes=40*r['tile_intersections']+3*r['pixels']
    raster_memory=ceildiv(raster_bytes,model['memory_bytes_per_cycle'])
    stages=dict(frontend=f['compute'],FK_SO3_analytic=fk,projection_analytic=projection,color_RGB8_analytic=color,raster=raster,subtile_gate_budget=gate)
    stalls=dict(frontend_operand_stream=f['memory'],frontend_request_setup=f['setup'],raster_tile_stream=raster_memory)
    total=sum(stages.values())+sum(stalls.values())
    return dict(cycles=total,stages=stages,stalls=stalls,throughput_modeled_stages_fps=model['f_clk_hz']/total,excluded_stages=['sort','prefix_scan','intersection_list_creation','unmodeled inter-module control'])

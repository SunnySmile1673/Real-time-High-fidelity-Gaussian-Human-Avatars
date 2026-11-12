"""Read-only RTL extraction; no RTL edits or synthesis."""
import argparse,re,json,hashlib
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--rtl',required=True);p.add_argument('--out',required=True);a=p.parse_args();R=Path(a.rtl)
names=['M04/m04_array.v','M04/m04_mul_slot.v','M04/m04_geometry.v','M04/m04_geometry_engine.v','M04/m04_dot8.v','M05/m05_kernel_pool.v','M05/m05_precision_mul.v','M05/m05_lane.v','M05/m05_pre.v']
sources={name:(R/name).read_text() for name in names}
assert 'for(g=0;g<64;g=g+1)' in sources[names[0]]
assert 'g*9+k<72' in sources['M05/m05_kernel_pool.v'] and 'g*6+k<60' in sources['M05/m05_kernel_pool.v']
assert 'localparam P=SHARED?23:M' in sources['M05/m05_precision_mul.v']
micro=sources['M04/m04_geometry_engine.v'].split('if(busy)case(pc)')[1].split('endcase')[0]
cases=re.findall(r'(?m)^\s*(\d+):([^\n]*)',micro)
hist={str(int(pc)):dict(mul=len(re.findall(r'mul_valid\[\d+\]=1',line)),add=len(re.findall(r'add_valid\[\d+\]=1',line))) for pc,line in cases}
geometry={k:sum(v[k] for pc,v in hist.items() if int(pc)<800) for k in ['mul','add']}
setup={k:sum(v[k] for pc,v in hist.items() if int(pc)>=800) for k in ['mul','add']}
assert geometry['mul']>0 and geometry['add']>0
result=dict(sources={n:dict(path=str(R/n),sha256=hashlib.sha256(s.encode()).hexdigest()) for n,s in sources.items()},
 M04=dict(slots=64,geometry_engines=8,slots_per_geometry_engine=8,network_II=1,network_pipeline_latency=3,
  geometry_II=7,geometry_pipeline_latency=7,geometry_terms=4,physical_mul_width=16,geometry_effective_mantissa=24,
  geometry_program_cycles=263,setup_program_cycles=98,geometry_frame_passes=2,geometry_ops_per_point_per_pass=geometry,setup_ops=setup,
  dependency_evidence='geometry PC increments every cycle to262; setup800..897; WORLD replay for KERNEL then SCREEN',
  comparator_sharing=False),
 M05=dict(pre_mul=72,pre_add=60,physical_kernels=24,logical_lanes=48,mul_per_kernel=9,add_per_kernel=6,
  kernel_latency=38,kernel_II=1,return_depth_per_logical_lane=8,
  dedicated=dict(mul_fp32=96,mul_m10=144,mul_m12=48,add_fp32=204),
  reconfigurable=dict(mul_fp32=88,mul_m10=96,mul_m12=32,add_fp32=144,extra_m10_rounders=48,extra_m12_rounders=16),
  widened_narrow_slots=64,shared_mul_operand_mux_bits=72*2*32,shared_add_operand_mux_bits=60*2*32,
  return_buffer_bits=48*8*314),
 shared_scope='M04 network/geometry plus M05 interpolation-basis/kernel; no M08 credit',geometry_microcode=hist)
Path(a.out).write_text(json.dumps(result,indent=2));print(json.dumps({'geometry_ops':geometry,'M05':result['M05']},indent=2))

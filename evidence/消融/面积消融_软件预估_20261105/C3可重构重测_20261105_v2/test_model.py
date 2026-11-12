import json
from pathlib import Path
from reconfig_area import schedule,bom,primitive_costs,area
def task(res,tag,cost,deps):return dict(resource=res,tag=tag,cost=cost,deps=deps,release=0,frame=0)
shared=[task('M04','N',10,[]),task('M04','G',10,[]),task('OUT','O',0,[0,1])]
dedicated=[task('NET','N',10,[]),task('GEO','G',10,[]),task('OUT','O',0,[0,1])]
assert schedule(shared,True)['elapsed_cycles']==31
assert schedule(dedicated,False)['elapsed_cycles']==10
assert schedule(shared,True,10)['elapsed_cycles']==130
assert schedule([task('OUT','O',0,[])],False)['elapsed_cycles']==0
b=bom('dedicated',1,1,1,1);r=bom('reconfigurable',1,1,1,1)
assert b['M04_NETWORK_MUL']+b['M04_GEO_SERIAL_MUL']==128 and r['M04_SHARED_MUL']==64
assert b['FP32_MUL']==96 and r['FP32_MUL']==88
assert b['M10_MUL']==144 and r['M10_MUL']==96
assert b['FP32_ADD']==332 and r['FP32_ADD']==208
assert b['FIFO_REGISTER_BIT']==r['FIFO_REGISTER_BIT']
assert r['MUX_BIT']>0 and r['M10_EXTRA_ROUNDER']>0
assert area(r,primitive_costs())<area(b,primitive_costs())
print(json.dumps(dict(resource_conflicts_retained=True,separate_engines_parallel=True,switch_penalty_retained=True,zero_work=True,
  identical_buffers=True,narrow_slot_widening_counted=True,nominal_dedicated_GE=area(b,primitive_costs()),nominal_shared_GE=area(r,primitive_costs())),indent=2))

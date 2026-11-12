from pathlib import Path
import json,gzip,math,hashlib,shutil,collections,itertools
ROOT=Path(__file__).resolve().parents[2]
OUT=Path(__file__).resolve().parent
AREA=ROOT/'消融/面积消融_软件预估_20261105/五组统一面积估算_20261105/formal/summary.json'
TRACE=ROOT/'消融/面积消融_软件预估_20261105/area_20261105_2030/formal/C1+C2_r1_events.jsonl.gz'
CFG=ROOT/'消融/面积消融_软件预估_20261105/area_20261105_2030/formal/本次生效配置.json'
a=json.loads(AREA.read_text(encoding='utf-8'))
o=a['cases']['C1+C2+C3']; bits=o['bom']['SRAM_BIT']; logic_ge=o['area_GE']-bits*a['coefficients']['SRAM_BIT']
agg=collections.Counter(); n=0
special={'exp','sqrt','rsqrt','div','pow','sigmoid','linalg_vector_norm','linalg_inv_ex'}
opcounts=collections.Counter()
for line in gzip.open(TRACE,'rt',encoding='utf-8'):
 d=json.loads(line); n+=1; row=collections.Counter()
 for e in d['events']:
  if e['view']: continue
  row['frontend_ops']+=e['arithmetic']; row['logical_bytes']+=e['read_bytes']+e['write_bytes']
  row['compare_convert']+=e['compare_elements']+e['convert_elements']
  if e['op'] in special: row['special_ops']+=e['arithmetic']
  opcounts[e['op']]+=e['arithmetic']
 r=d['render']['variants']['base']; refs=r['tile_intersections']
 row['analytic_ops']+=d['analytic_ops']; row['raster_ops']+=r['raster_scalar_ops']
 # Extra services in the area-sizing architecture. Intentionally do not credit C3 pruning.
 row['extra_geometry_color_ops']+=4500026+5709600
 row['sort_integer_ops']+=12*refs+3601
 row['logical_bytes']+=20000*116+60+128*refs+40*refs+3*1280*720
 row['tile_refs']+=refs; agg.update(row)
assert n==1001
avg={k:v/n for k,v in agg.items()}
# 24-op/candidate raster budget is a scalar model, not a physical operation histogram.
# Charge ordinary operations at FP32 multiply reference; specials at 16 such equivalents.
avg['energy_equivalent_ops']=avg['frontend_ops']+avg['analytic_ops']+avg['raster_ops']+avg['extra_geometry_color_ops']+15*avg['special_ops']
inputs={
 'frequency_MHz':500,'fps':60,'voltage_V':.9,'process_nm':28,
 'logic_GE':logic_ge,'SRAM_bits':bits,'SRAM_KiB':bits/8192,
 'nand2_um2':.486,'logic_utilization':.65,'physical_logic_overhead':.10,
 'SRAM_bit_um2':.12,'SRAM_macro_overhead':1.5,
 'ordinary_pJ':3.7,'integer_pJ':.1,'SRAM_pJ_per_64bit':20,
 'clock_interconnect_dynamic_overhead':.20,'SRAM_leak_W_per_MiB':.1,
 'logic_leak_W_per_mm2':.02,
 **avg}
def evaluate(v):
 logic=v['logic_GE']*v['nand2_um2']/1e6*(1+v['physical_logic_overhead'])/v['logic_utilization']
 sram=v['SRAM_bits']*v['SRAM_bit_um2']/1e6*v['SRAM_macro_overhead']
 arith=(v['energy_equivalent_ops']*v['ordinary_pJ']+(v['sort_integer_ops']+v['compare_convert'])*v['integer_pJ'])*1e-9
 mem=v['logical_bytes']/8*v['SRAM_pJ_per_64bit']*1e-9
 dynamic=(arith+mem)*(1+v['clock_interconnect_dynamic_overhead'])
 leak=v['SRAM_KiB']/1024*v['SRAM_leak_W_per_MiB']+logic*v['logic_leak_W_per_mm2']
 p=dynamic/1000*v['fps']+leak
 e=p/v['fps']*1000
 return dict(logic_mm2=logic,SRAM_macro_mm2=sram,core_area_mm2=logic+sram,arithmetic_mJ=arith,SRAM_mJ=mem,dynamic_mJ=dynamic,leak_W=leak,power_W=p,energy_mJ_per_frame=e,efficiency_frames_per_J=v['fps']/p,area_eff_fps_per_mm2=v['fps']/(logic+sram))
result=evaluate(inputs)
variants=[]
for energy_factor,mem_pj,ctrl,leak_factor in itertools.product([.7,1,1.5],[10,20,100],[.1,.2,.4],[.5,1,2]):
 v=dict(inputs);v.update(ordinary_pJ=3.7*energy_factor,SRAM_pJ_per_64bit=mem_pj,clock_interconnect_dynamic_overhead=ctrl,SRAM_leak_W_per_MiB=.1*leak_factor,logic_leak_W_per_mm2=.02*leak_factor)
 variants.append(evaluate(v))
areas=[]
for gate,util,cell,macro in itertools.product([.486,.648],[.55,.65,.75],[.12,.16],[1.3,1.5,2]):
 v=dict(inputs);v.update(nand2_um2=gate,logic_utilization=util,SRAM_bit_um2=cell,SRAM_macro_overhead=macro);areas.append(evaluate(v)['core_area_mm2'])
payload={'inputs':inputs,'results':result,'energy_sensitivity_ranges':{k:[min(r[k] for r in variants),max(r[k] for r in variants)] for k in ['power_W','energy_mJ_per_frame','efficiency_frames_per_J']},'area_sensitivity_range_mm2':[min(areas),max(areas)],'existing_capacity_fps_min':min(c['capacity_fps'] for c in o['checks']),'existing_playout_offset_ms':o['required_playout_offset_ms'],'frames':n,'operation_histogram_total':dict(opcounts),'classification':'Conditional architecture budget. Not calibrated ASIC prediction. No GPU time/power used. External DRAM, PHY, host and pad ring excluded.'}
(OUT/'计算输入与结果.json').write_text(json.dumps(payload,ensure_ascii=False,indent=2),encoding='utf-8')
sources=[]; snapshot=OUT/'证据快照';snapshot.mkdir(exist_ok=True)
for name,p in [('area_summary.json',AREA),('workload_events.jsonl.gz',TRACE),('workpoint.json',CFG),('area_model.py',AREA.parents[1]/'estimate_five.py')]:
 dest=snapshot/name
 if not dest.exists():shutil.copy2(p,dest)
 assert p.read_bytes()==dest.read_bytes()
 sources.append({'source':str(p),'snapshot':str(dest),'sha256':hashlib.sha256(dest.read_bytes()).hexdigest()})
(OUT/'来源哈希.json').write_text(json.dumps(sources,ensure_ascii=False,indent=2),encoding='utf-8')
assert math.isclose(result['power_W']/inputs['fps']*1000,result['energy_mJ_per_frame'])
assert math.isclose(result['efficiency_frames_per_J']*result['energy_mJ_per_frame'],1000)
print(json.dumps({k:v for k,v in payload.items() if k not in ['operation_histogram_total']},ensure_ascii=True,indent=2))

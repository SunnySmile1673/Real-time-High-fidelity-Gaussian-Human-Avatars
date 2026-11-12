"""One consistent, deliberately approximate accelerator-area scenario for five cases."""
from pathlib import Path
import argparse,sys,json,gzip,math,itertools,collections,random,hashlib
p=argparse.ArgumentParser();p.add_argument('--previous',required=True);p.add_argument('--c3',required=True);p.add_argument('--out',required=True);a=p.parse_args()
P=Path(a.previous);C3=Path(a.c3);O=Path(a.out);O.mkdir(parents=True,exist_ok=True)
sys.path.insert(0,str(C3));import reconfig_area as m
CASES=['Baseline','C1','C2','C1+C2','C1+C2+C3'];SEEDS=[1,17,257];BW=256
FIELDS=['mul','add','other','bytes','ops','mm']
def classify(e):
 mac=e['mac'];cost=e['arithmetic'];op=e['op']
 return dict(mul=mac if mac else cost if op=='mul' else 0,
  add=max(0,cost-mac) if mac else cost if op in ['add','add_','sub','sum','mean'] else 0,
  other=0 if mac or op in ['mul','add','add_','sub','sum','mean'] else cost,
  bytes=e['read_bytes']+e['write_bytes'],ops=1,mm=int(mac>0))
reference=json.loads(next(gzip.open(C3/'trace/workload_v2_r1.jsonl.gz','rt')))
assert reference['row']['full_calls']==1
pre=collections.Counter()
for e in reference['events']:
 if not e['view'] and e['stage']=='M05_PRE' and (e['mac'] or e['op'] in ['mul','add','add_','sub','sum','mean']):pre.update(classify(e))
def load(case):
 meta=json.loads((P/'formal'/(case+'_r1.json')).read_text());rows=meta['counts'];frames=[]
 assert rows==json.loads((P/'formal'/(case+'_r2.json')).read_text())['counts']
 with gzip.open(P/'formal'/(case+'_r1_events.jsonl.gz'),'rt') as f:
  for row,line in zip(rows,f):
   d=json.loads(line);n=collections.Counter();c=collections.Counter()
   for e in d['events']:
    if e['view']:continue
    (n if e['stage']=='network' else c).update(classify(e))
   pp={k:pre[k]*row['full_calls'] for k in FIELDS}
   cc={k:c[k]-pp[k] for k in FIELDS};assert all(v>=0 for v in cc.values()),(case,row['frame'],cc)
   cc['other']+=d['analytic_ops']
   groups=[dict(mode=tag,**{k:w.get(k,0) for k in FIELDS}) for tag,w in [('N',n),('P',pp),('C',cc)]]
   reconstructed=sum(w['mul']+w['add']+w['other'] for w in groups)
   assert reconstructed==row['frontend_arithmetic_ops'],(case,row['frame'],reconstructed)
   r=d['render']['variants']['base']
   frames.append(dict(groups=groups,lookahead=row['lookahead_frames'],candidates=r['candidate_tests'],references=r['tile_intersections'],contributions=r['contributions'],frame=row['frame']))
 assert len(frames)==1001
 return frames
def bom(case,cfg,storage_kib=512):
 n,g,p,k,v=cfg;mode='reconfigurable' if case=='C1+C2+C3' else 'dedicated'
 b=collections.Counter(m.bom(mode,n,g,p,k))
 # Commands and coefficient cache remain full-sized even when the tile width shrinks.
 context_bits=410*8+322*16*2+232*8*2+640*2+410*2
 b['FIFO_REGISTER_BIT']+=context_bits*(math.ceil(max(n,g))-max(n,g))
 b['SRAM_BIT']+=300*330*(math.ceil(p)-p)
 b['FF_BIT']+=300*(math.ceil(p)-p)
 if mode=='reconfigurable':b['FF_BIT']+=256*(math.ceil(n)-n)+512*(math.ceil(k)-k)
 # Same SRAM capacity rule and common fixed engines for ALL cases.
 b['SRAM_BIT']+=storage_kib*1024*8
 b['FP32_MUL']+=8+math.ceil(v/2) # skeleton plus configurable M06 math pool
 b['FP32_ADD']+=8+math.ceil(v/2)
 b['M12_MUL']+=16*4;b['FP32_ADD']+=16*3 # 16-lane RGB composite
 b['FA']+=2*64+4*32 # integer compare/prefix/list service
 b['FF_BIT']+=2048+16*128 # fixed controller and composite tags/context
 if 'C1' in case:b['FF_BIT']+=300*10 # active-ID/mask; full weights still kept externally
 if 'C2' in case:b['FF_BIT']+=1024 # K4 window/anchor/bank control, not a percentage overhead
 return {key:float(value) for key,value in b.items() if value}
def prepare(frames):
 # Fix perturbations once so every resource candidate sees identical disturbances.
 samples={}
 for seed in SEEDS:
  rng=random.Random(seed);samples[seed]=[(tuple((1+rng.uniform(0,.25),rng.randrange(8)) for _ in f['groups']),1+rng.uniform(0,.25)) for f in frames]
 return samples
def jobs(frames,cfg,seed,samples,shared=False,online=False):
 n,g,p,k,v=cfg;out=[];previous_front=None
 def add(res,tag,cost,deps,release,fi):
  idx=len(out);out.append(dict(resource=res,tag=tag,cost=math.ceil(cost),deps=[x for x in deps if x is not None],release=release,frame=fi));return idx
 for fi,f in enumerate(frames):
  release=(fi+f['lookahead'])*m.T if online else 0;last=previous_front;noise,knoise=samples[seed][fi]
  for w,(back,delay) in zip(f['groups'],noise):
   tag=w['mode'];memory=w['bytes']/BW*back
   if tag=='N':comp=max(w['mul']/(64*n),w['add']/(64*n))+w['other']/(64*n)+26*w['mm'];res='M04' if shared else 'NET'
   elif tag=='P':comp=max(w['mul']/(72*p),w['add']/(60*p))+w['other']/32;res='M05' if shared else 'PRE'
   else:comp=(w['mul']+w['add']+w['other'])/v;res='COMMON'
   if comp or memory:last=add(res,tag,comp+memory+4*w['ops']+delay,[last],release,fi)
  previous_front=last
  batches=math.ceil(20000/(8*g));geo=2*batches*(263+8)+98+(20000*116+60)/BW
  if shared:geo+=min(2*batches,2*sum(w['mm'] for w in f['groups']))*11
  last=add('M04' if shared else 'GEO','G',geo,[last],release,fi)
  refs=f['references'];last=add('SORT','S',(4*refs+3601)/2+8*refs/2+refs*128/BW,[last],release,fi)
  last=add('M05' if shared else 'KERNEL','K',f['candidates']/(24*k*16/38)*knoise+38+40*refs/BW,[last],release,fi)
  add('COMPOSITE','O',f['contributions']/16+921600*9/128,[last],release,fi)
 return out
def search(case,frames):
 shared=case==CASES[-1];samples=prepare(frames);co=m.primitive_costs()
 if shared:configs=[(s,s,k,k,v) for s,k,v in itertools.product([.25,.5,1,2],[.5,1,2],[16,32,64,128])]
 else:configs=list(itertools.product([.125,.25,.5,1,2],[.25,.5,1],[.25,.5,1],[.5,1,2],[16,32,64,128]))
 ordered=sorted(((m.area(bom(case,c),co),c) for c in configs),key=lambda x:(x[0],x[1]));records=[]
 for ai,(ar,cfg) in enumerate(ordered):
  # Necessary bottleneck bound is cheap; execute full DAG only near the frontier.
  js=jobs(frames,cfg,17,samples,shared);loads=collections.Counter()
  for j in js:loads[j['resource']]+=j['cost']
  lower=max(loads.values())/(len(frames)*m.T)
  if lower>1:
   records.append(dict(config=cfg,area_GE=ar,feasible=False,reason='resource load exceeds 60fps budget',bound_utilization=lower));continue
  checks=[]
  for seed in SEEDS:
   result=m.schedule(js if seed==17 else jobs(frames,cfg,seed,samples,shared),shared)
   checks.append(dict(seed=seed,capacity_fps=result['capacity_fps']))
   if result['capacity_fps']<60:break
  ok=len(checks)==3 and all(x['capacity_fps']>=60 for x in checks)
  record=dict(config=cfg,area_GE=ar,feasible=ok,reason='' if ok else 'queue replay below60fps',checks=checks)
  records.append(record)
  if ok:
   replay=m.schedule(jobs(frames,cfg,17,samples,shared,True),shared)
   record['required_playout_offset_ms']=replay['required_playout_offset_ms'];record['bom']=bom(case,cfg)
   m.csvout(O/(case+'_逐帧调度.csv'),[dict(frame=900+fi,completion_cycles=t,offset_ms=(t-fi*m.T)/m.CLK*1000) for fi,t in replay['outputs']])
   print('SELECT',case,cfg,ar,min(x['capacity_fps'] for x in checks),flush=True)
   return record,records
 raise RuntimeError('Search range exhausted: '+case)
data={c:load(c) for c in CASES[:-1]};data[CASES[-1]]=data['C1+C2'];selected={};candidates={}
for c in CASES:selected[c],candidates[c]=search(c,data[c])
central=m.primitive_costs();den=selected['Baseline']['area_GE'];table=[]
for c in CASES:
 r=selected[c];rel=100*r['area_GE']/den
 table.append(dict(configuration=c,relative_area_pct=rel,area_reduction_vs_Baseline_pct=100-rel,area_proxy_GE=r['area_GE'],
  network_mul_slots=64*r['config'][0],geometry_mul_slots=64*r['config'][1],pre_mul_slots=72*r['config'][2],physical_kernels=24*r['config'][3],M06_scalar_lanes=r['config'][4],
  capacity_fps_min=min(x['capacity_fps'] for x in r['checks']),common_SRAM_KiB=512,scope='accelerator logic plus modeled onchip memories; uncalibrated software estimate'))
sens=[]
for fa,ff,mux,sram,kib in itertools.product([9,12.5,15],[4,6,8],[2,3,4],[1.5,2,3],[256,512,1024]):
 coeff=m.primitive_costs(fa,ff,mux,sram);absolute={c:m.area(bom(c,selected[c]['config'],kib),coeff) for c in CASES};base=absolute['Baseline']
 sens.append(dict(FA_GE=fa,FF_GE=ff,MUX_GE=mux,SRAM_bit_GE=sram,common_SRAM_KiB=kib,**{c:100*absolute[c]/base for c in CASES}))
for row in table:
 row['sensitivity_relative_area_min_pct']=min(x[row['configuration']] for x in sens)
 row['sensitivity_relative_area_max_pct']=max(x[row['configuration']] for x in sens)
m.csvout(O/'五组面积百分比.csv',table);m.csvout(O/'假设敏感性.csv',sens)
(O/'summary.json').write_text(json.dumps(dict(cases=selected,normalization='Baseline=100% for whole modeled accelerator area',common_logical_B_per_cycle=BW,
  pre_profile_per_full_update=dict(pre),source_trace_class='prior measured1001-frame traces; repeated counts already verified; macro stages regrouped for rough area sizing',
  assumptions=dict(granularity='M04 network8 slots, geometry8 slots/engine; PRE18mul+15add tiles; kernel6-engine tiles; all cases use same choices',
   network_format='same16-bit multiplier service hypothesis for teacher/student; original FP32 traces provide work counts, not quality validation of quantized deployment',
   memory='common512KiB banked scratch SRAM including64KiB weight tile,128-Gaussian temporal working windows and shared384 metadata; full models/bank/large caches external',
   bandwidth='256 logical B/cycle uniformly; not measured DRAM bandwidth',
   common_blocks='explicit M06 variable math pool,8-pair skeleton engine,16-lane composite,integer compare/prefix/list logic,control bits; all costs explicit not fixed area fraction',
   capacity='three seeds1/17/257; order all candidates by central proxy, reject bottleneck bound then run1001-frame dependency queues until first feasible',
   sensitivity='fixed central sized resources; FA/FF/MUX/SRAM and common scratch capacity varied in243 scenes; not confidence intervals',
   macro_order='network then interpolation/Basis then remaining frontend; current full/predicted frame anchor peak preserved via full_calls and lookahead, fine operator interleaving approximated'),
  coefficients=central,table=table),indent=2));(O/'搜索过程.json').write_text(json.dumps(candidates,indent=2))
print(json.dumps(table,ensure_ascii=False,indent=2),flush=True)

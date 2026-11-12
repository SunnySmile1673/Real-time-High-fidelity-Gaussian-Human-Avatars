"""Trace-driven two-pool reconfigurable architecture area proxy. No PDK claims."""
from pathlib import Path
import argparse,json,gzip,math,csv,collections,heapq,itertools,random,hashlib
CLK=500_000_000;T=CLK/60
def csvout(path,rows):
 with path.open('w',encoding='utf-8-sig',newline='') as f:
  w=csv.DictWriter(f,list(rows[0]));w.writeheader();w.writerows(rows)
def primitive_costs(fa=12.5,dff=6,mux=3,sram=2):
 # NAND2 equivalents: array multiplier partial products and full-adder network;
 # explicit normalizers, exponent/round adders and pipeline registers.
 def core(w):return 1.5*w*w+fa*w*(w-1)
 def fp(w):
  ff=4*w+24+(w+8)+6
  return core(w)+2*w*math.ceil(math.log2(w))*mux+fa*(w+12)+ff*dff
 add=(27+8+24)*fa+2*27*5*mux+168*dff
 network=core(16)+2*24*5*mux+(24+12)*fa+129*dff
 serial=core(16)+2*24*5*mux+(24+12+48)*fa+194*dff
 shared=serial+18*dff+32*mux
 return dict(M04_NETWORK_MUL=network,M04_GEO_SERIAL_MUL=serial,M04_SHARED_MUL=shared,
  FP32_MUL=fp(24),M10_MUL=fp(11),M12_MUL=fp(13),FP32_ADD=add,
  M10_EXTRA_ROUNDER=11*fa+24*mux,M12_EXTRA_ROUNDER=13*fa+24*mux,
  MUX_BIT=mux,FF_BIT=dff,FIFO_REGISTER_BIT=dff+mux,SRAM_BIT=sram,
  FA=fa,AND=1.5)
def bom(mode,n,g,p,k):
 b=collections.Counter()
 if mode=='dedicated':
  b.update(M04_NETWORK_MUL=64*n,M04_GEO_SERIAL_MUL=64*g,FP32_ADD=64*(n+g))
  b.update(FP32_MUL=72*p+24*k,M10_MUL=144*k,M12_MUL=48*k,FP32_ADD=60*p+144*k)
 else:
  assert n==g and p==k
  b.update(M04_SHARED_MUL=64*n,FP32_ADD=64*n)
  b.update(FP32_MUL=88*k,M10_MUL=96*k,M12_MUL=32*k,FP32_ADD=144*k,
    M10_EXTRA_ROUNDER=48*k,M12_EXTRA_ROUNDER=16*k)
  b['MUX_BIT']+=(64*2*2*32)*n+(72*2*32+60*2*32)*k
  # Owner/mode/epoch/credit state; explicit upper budget, not a fixed area fraction.
  b['FF_BIT']+=256*n+512*k
 # Same logical queues/context requirements on both sides; no free buffering credit.
 b['FIFO_REGISTER_BIT']+=(410*8+322*16*2+232*8*2+640*2+410*2)*max(n,g)
 b['FIFO_REGISTER_BIT']+=48*8*314*k
 b['SRAM_BIT']+=300*330*p # existing PRE coefficient-record cache
 b['FF_BIT']+=300*p
 return dict(b)
def area(b,c):return sum(v*c[key] for key,v in b.items())
def workload(path,arch):
 frames=[];ops=collections.Counter()
 with gzip.open(path,'rt') as f:
  for line in f:
   d=json.loads(line);groups=[]
   for e in d['events']:
    if e['view']:continue
    label='N' if e['stage']=='network' else 'P' if e['stage']=='M05_PRE' and (e['mac'] or e['op'] in ['mul','add','add_','sub','sum','mean']) else 'C'
    if not groups or groups[-1]['mode']!=label:groups.append(dict(mode=label,mul=0,add=0,other=0,bytes=0,ops=0,mm=0))
    w=groups[-1];mac=e['mac'];cost=e['arithmetic'];w['ops']+=1;w['mm']+=int(mac>0)
    w['mul']+=mac if mac else cost if e['op']=='mul' else 0
    w['add']+=max(0,cost-mac) if mac else cost if e['op'] in ['add','add_','sub','sum','mean'] else 0
    w['other']+=max(0,cost-(2*mac if mac else cost if e['op'] in ['mul','add','add_','sub','sum','mean'] else 0))
    w['bytes']+=e['read_bytes']+e['write_bytes'];ops[e['stage']]+=cost
   groups.append(dict(mode='C',mul=0,add=0,other=d['analytic_ops'],bytes=0,ops=1,mm=0))
   r=d['render']['variants']['base'];row=d['row']
   frames.append(dict(groups=groups,lookahead=row['lookahead_frames'],candidates=r['candidate_tests'],
    references=r['tile_intersections'],contributions=r['contributions'],frame=d['frame'],output_sha256=row['output_sha256']))
 return frames,dict(ops)
def make_jobs(frames,config,bw,seed,online=True,switch_scale=1):
 mode,n,g,p,k=config;rng=random.Random(seed);jobs=[];lastfront=None
 def append(resource,tag,duration,deps,release,frame):
  i=len(jobs);jobs.append(dict(resource=resource,tag=tag,cost=int(math.ceil(duration)),deps=[x for x in deps if x is not None],release=release,frame=frame));return i
 for fi,f in enumerate(frames):
  release=(fi+f['lookahead'])*T if online else 0;previous=lastfront
  for w in f['groups']:
   tag=w['mode'];mem=w['bytes']/bw*(1+rng.uniform(0,.25))
   if tag=='N':compute=max(w['mul']/(64*n),w['add']/(64*n))+w['other']/(64*n)+26*w['mm'];res='M04' if mode=='reconfigurable' else 'NET'
   elif tag=='P':compute=max(w['mul']/(72*p),w['add']/(60*p))+w['other']/32;res='M05' if mode=='reconfigurable' else 'PRE'
   else:compute=(w['mul']+w['add']+w['other'])/128;res='COMMON'
   previous=append(res,tag,compute+mem+4*w['ops']+rng.randrange(8),[previous],release,fi)
  lastfront=previous
  # Actual RTL replays all 20k points for KERNEL and SCREEN; keep 7-cycle
  # serial geometry schedule on BOTH sides, avoiding free FP32 throughput.
  batches=math.ceil(20_000/(8*g));geo=2*batches*(263+8)+98+(20_000*(2*26+16+48)+60)/bw
  if mode=='reconfigurable':geo+=min(2*batches,2*sum(w['mm'] for w in f['groups']))*11*switch_scale
  previous=append('M04' if mode=='reconfigurable' else 'GEO','G',geo,[previous],release,fi)
  # Same explicit radix/list service model on both sides, excluded from C3 area gain.
  refs=f['references'];sort_cycles=(4*refs+3601)/2+8*refs/2+refs*16*8/bw
  previous=append('SORT','S',sort_cycles,[previous],release,fi)
  # Finite return credits: 2 logical lanes x8 credits per physical kernel,
  # latency38. This is stricter than assuming24 requests/cycle unconditionally.
  rate=24*k*min(1,16/38)
  kernel=f['candidates']/rate*(1+rng.uniform(0,.25))+38+(40*refs)/bw
  previous=append('M05' if mode=='reconfigurable' else 'KERNEL','K',kernel,[previous],release,fi)
  append('COMPOSITE','O',(f['contributions']*7+921600*9)/128,[previous],release,fi)
 return jobs
def schedule(jobs,sharing,scale=1):
 successors=[[] for _ in jobs];pending=[len(x['deps']) for x in jobs];ready=collections.defaultdict(list)
 events=[];free={j['resource']:True for j in jobs};lastmode={};done=[0.0]*len(jobs);outputs=[];switches=0;busy=collections.Counter()
 for i,j in enumerate(jobs):
  for pred in j['deps']:successors[pred].append(i)
  if not pending[i]:heapq.heappush(events,(j['release'],0,i))
 while events:
  now=events[0][0]
  while events and events[0][0]<=now+1e-6:
   _,kind,i=heapq.heappop(events);j=jobs[i]
   if kind==0:heapq.heappush(ready[j['resource']],(j['frame'],i))
   else:
    free[j['resource']]=True;done[i]=now
    if j['tag']=='O':outputs.append((j['frame'],now))
    for nxt in successors[i]:
     pending[nxt]-=1
     if not pending[nxt]:heapq.heappush(events,(max(now,jobs[nxt]['release']),0,nxt))
  for res,q in ready.items():
   if not free[res] or not q:continue
   _,i=heapq.heappop(q);j=jobs[i];overhead=0
   if sharing and res in ['M04','M05'] and res in lastmode and lastmode[res]!=j['tag']:
    overhead=(11 if res=='M04' else 42)*scale;switches+=1
   lastmode[res]=j['tag'];cost=j['cost']+overhead;free[res]=False;busy[res]+=cost
   heapq.heappush(events,(now+cost,1,i))
 assert len(outputs)==sum(j['tag']=='O' for j in jobs)
 outputs=sorted(outputs);span=max(t for _,t in outputs)
 required_offset=max(t-fi*T for fi,t in outputs)/CLK*1000
 return dict(outputs=outputs,elapsed_cycles=span,capacity_fps=len(outputs)*CLK/span if span else None,
  required_playout_offset_ms=required_offset,first_output_ms=outputs[0][1]/CLK*1000,
  switches=switches,busy_cycles=dict(busy),max_completion_gap_ms=max([b[1]-a[1] for a,b in zip(outputs,outputs[1:])]+[0])/CLK*1000)
def search(frames,coeff,seeds,bws):
 result=[];choices=[1,2,4]
 for mode in ['dedicated','reconfigurable']:
  configs=[(mode,*x) for x in itertools.product(choices,repeat=4)] if mode=='dedicated' else [(mode,n,n,k,k) for n,k in itertools.product(choices,repeat=2)]
  for bw in bws:
   for ci,config in enumerate(configs):
    checks=[]
    for seed in seeds:
     offline=schedule(make_jobs(frames,config,bw,seed,False),mode=='reconfigurable')
     # Reject insufficient capacity before the real-time queue replay.
     online=schedule(make_jobs(frames,config,bw,seed,True),mode=='reconfigurable') if offline['capacity_fps']>=60 else None
     checks.append(dict(seed=seed,capacity_fps=offline['capacity_fps'],offset_ms=online['required_playout_offset_ms'] if online else None,switches=online['switches'] if online else None))
    feasible=min(x['capacity_fps'] for x in checks)>=60
    b=bom(*config)
    result.append(dict(mode=mode,net_replicas=config[1],geometry_replicas=config[2],pre_replicas=config[3],kernel_replicas=config[4],
     logical_B_per_cycle=bw,area_proxy_GE=area(b,coeff),capacity_fps_min=min(x['capacity_fps'] for x in checks),capacity_60=feasible,
     required_playout_offset_ms=max(x['offset_ms'] or 0 for x in checks),checks=checks,bom=b))
   print('SEARCH',mode,bw,len(configs),flush=True)
 return result
def main():
 p=argparse.ArgumentParser();p.add_argument('--trace',required=True);p.add_argument('--architecture',required=True);p.add_argument('--out',required=True);p.add_argument('--frames',type=int,default=1001);a=p.parse_args()
 O=Path(a.out);O.mkdir(parents=True,exist_ok=True);A=json.loads(Path(a.architecture).read_text());frames,ops=workload(Path(a.trace),A);frames=frames[:a.frames]
 c=primitive_costs();seeds=[1,17,257];bws=[64,128,256]
 results=search(frames,c,seeds,bws)
 feasible={mode:[x for x in results if x['mode']==mode and x['capacity_60']] for mode in ['dedicated','reconfigurable']}
 assert all(feasible.values()),'no feasible candidate in range'
 # Same bandwidth selected for fair pair. Minimize proxy within that common budget.
 pairs=[]
 for bw in bws:
  selected=[]
  for mode in ['dedicated','reconfigurable']:
   v=[x for x in feasible[mode] if x['logical_B_per_cycle']==bw]
   if not v:break
   selected.append(min(v,key=lambda x:x['area_proxy_GE']))
  if len(selected)==2:pairs.append((bw,selected))
 assert pairs
 bw,pair=min(pairs,key=lambda x:(max(y['area_proxy_GE'] for y in x[1]),x[0]));base,shared=pair
 relative=100*shared['area_proxy_GE']/base['area_proxy_GE'];sens=[]
 for fa,dff,mux,sram in itertools.product([9,12.5,15],[4,6,8],[2,3,4],[1.5,2,3]):
  cost=primitive_costs(fa,dff,mux,sram)
  # Re-select independently for every coefficient scenario; fixed common bandwidth.
  b=min([x for x in feasible['dedicated'] if x['logical_B_per_cycle']==bw],key=lambda x:area(x['bom'],cost))
  r=min([x for x in feasible['reconfigurable'] if x['logical_B_per_cycle']==bw],key=lambda x:area(x['bom'],cost))
  aa,bb=area(b['bom'],cost),area(r['bom'],cost)
  sens.append(dict(FA_GE=fa,FF_GE=dff,MUX_GE=mux,SRAM_bit_GE=sram,dedicated_GE=aa,reconfigurable_GE=bb,relative_pct=100*bb/aa,saving_pct=100*(aa-bb)/aa))
 scope=[]
 for kib in [0,128,512,1024,2048]:
  for perbit in [1.5,2,3,9]:
   common=kib*1024*8*perbit;aa=base['area_proxy_GE']+common;bb=shared['area_proxy_GE']+common
   scope.append(dict(additional_common_storage_KiB=kib,area_proxy_GE_per_bit=perbit,relative_pct=100*bb/aa,saving_pct=100*(aa-bb)/aa,scope='C3 subsystem plus stated extra common memory; excludes other accelerator logic'))
 summary=dict(run='C3-reconfigurable-area-v2',frames=len(frames),clock_assumed_hz=CLK,target_fps=60,
  area_scope='M04/M05 C3 compute subsystem including listed context queues, return FIFOs and coefficient cache; excludes other accelerator logic',
  area_type='analytic NAND2-equivalent proxy; not PDK area or DC measurement',relative_area_pct=relative,area_saving_pct=100-relative,
  sensitivity_saving_pct=[min(x['saving_pct'] for x in sens),max(x['saving_pct'] for x in sens)],
  common_logical_B_per_cycle=bw,dedicated=base,reconfigurable=shared,measured_stage_ops=ops,coefficient_definition=c,
  trace_sha256=hashlib.sha256(Path(a.trace).read_bytes()).hexdigest(),assumptions=dict(resource_candidates='replicate frozen64-slot M04 block and24-physical-kernel M05 pool; replicas1/2/4',
  arithmetic='same frozen mathematical workload; network service mapped to resized a128 descriptors, formats not re-evaluated',geometry='two full passes through263-cycle point microprogram; serial16x16 multiplication retained on both sides',
  memory='64/128/256 logical bytes/cycle; serialized within tasks; not measured external DRAM bandwidth',return_credit='16 credits per physical kernel,38-cycle pipeline',
  jitter='seeds1/17/257; memory delay0..25%; operation block delay0..7 cycles',switching='M04 11 cycles, M05 42 cycles; geometry additionally reserves a conservative block-switch budget',
  buffers='same finite per-kernel return buffers and command queues; large weights/anchors/bank remain external, not charged as onchip capacity',
  unchanged_work='projection/list/radix/composite service approximations identical on both sides; no clipping or early-stop change',
  cost_basis='FA=2XOR+2AND+OR=12.5 NAND2 equivalents in central algebraic scenario; FF6, mux3; no process calibration',
  throughput='capacity replay with all inputs available, then input-paced replay; required output playout offset reported; no user latency limit imposed'))
 (O/'summary.json').write_text(json.dumps(summary,indent=2));(O/'all_candidates.json').write_text(json.dumps(results,indent=2))
 csvout(O/'候选资源与面积代理.csv',[{k:v for k,v in x.items() if k not in ['checks','bom']} for x in results])
 csvout(O/'面积系数敏感性.csv',sens);csvout(O/'共同存储敏感性.csv',scope)
 csvout(O/'C3面积收益.csv',[dict(configuration='C1+C2 独立资源',area_proxy_GE=base['area_proxy_GE'],relative_area_pct=100,area_saving_pct=0),dict(configuration='C1+C2+C3 可重构资源',area_proxy_GE=shared['area_proxy_GE'],relative_area_pct=relative,area_saving_pct=100-relative)])
 csvout(O/'资源清单.csv',[dict(resource=key,dedicated=base['bom'].get(key,0),reconfigurable=shared['bom'].get(key,0),coefficient_GE=c[key],saving_GE=(base['bom'].get(key,0)-shared['bom'].get(key,0))*c[key]) for key in sorted(set(base['bom'])|set(shared['bom']))])
 for record in pair:
  cfg=(record['mode'],record['net_replicas'],record['geometry_replicas'],record['pre_replicas'],record['kernel_replicas'])
  s=schedule(make_jobs(frames,cfg,bw,17,True),record['mode']=='reconfigurable')
  csvout(O/(record['mode']+'_逐帧调度.csv'),[dict(frame=frames[fi]['frame'],completion_cycles=ct,completion_ms=ct/CLK*1000,input_time_ms=fi*1000/60,playout_offset_ms=(ct-fi*T)/CLK*1000) for fi,ct in s['outputs']])
 print('AREA_RESULT',json.dumps({k:summary[k] for k in ['relative_area_pct','area_saving_pct','sensitivity_saving_pct']},ensure_ascii=False),flush=True)
if __name__=='__main__':main()

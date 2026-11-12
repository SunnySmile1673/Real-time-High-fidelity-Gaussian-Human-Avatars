"""Conservative serialized-operator queue model, covered stages only; no PDK area."""
import argparse,json,gzip,math,random,csv,collections
from pathlib import Path
BUDGET=500000000/60
LANES=[16,32,64,128,256,512,1024]
BWS=[16,64,256]
SEEDS=[1,17,257]
def duration(ev,lanes,bw,rng=None):
 if ev.get('view'):return 0
 # Separate II=1 vector issue, assumed pipeline latency, and serialized reduction tail.
 op=ev['op'];work=max(ev['arithmetic'],ev['compare_elements'],ev['convert_elements'],sum(x[1] for x in ev['outputs']))
 latency=16 if op in ['exp','sqrt','rsqrt','div','pow','sigmoid','linalg_vector_norm','linalg_inv_ex'] else 4
 reduction=math.ceil(math.log2(max(1,max([x[1] for x in ev['inputs']]+[1])))) if op in ['mm','bmm','mv','sum','mean','topk'] else 0
 backpressure=(1+rng.uniform(0,.25)) if rng else 1
 return math.ceil(work/lanes)+latency+reduction+math.ceil((ev['read_bytes']+ev['write_bytes'])*backpressure/bw)+4+(rng.randrange(8) if rng else 0)
def queue(durations,rows):
 end=0;first=None;worstlag=0;maxqueue=0;completions=[]
 for i,(cost,row) in enumerate(zip(durations,rows)):
  release=(i+row['lookahead_frames'])*BUDGET
  start=max(end,release);maxqueue=max(maxqueue,math.ceil(max(0,start-release-1e-3)/BUDGET));end=start+cost
  if first is None:first=end
  completions.append(end);worstlag=max(worstlag,end-i*BUDGET)
 # A fixed output playout offset is required; this is NOT a user latency limit.
 elapsed=completions[-1]-completions[min(20,len(rows)-1)]
 fps=(len(rows)-1-min(20,len(rows)-1))*500000000/elapsed if elapsed else None
 avg=math.fsum(durations)/len(durations)
 return dict(covered_60fps_capacity=avg<=BUDGET+1e-3,mean_service_cycles=avg,first_output_ms=first/500000,
  required_playout_offset_ms=worstlag/500000,queue_peak_frames=maxqueue,steady_completion_fps=fps,
  max_input_wait_ms=max(x['lookahead_frames'] for x in rows)*1000/60,
  max_completion_gap_ms=max([b-a for a,b in zip(completions,completions[1:])]+[0])/500000,
  tail_completion_ms=completions[-1]/500000,deadline_status='no user latency/deadline supplied; fixed playout offset reported, not passed')
def main():
 p=argparse.ArgumentParser();p.add_argument('--out',required=True);a=p.parse_args();O=Path(a.out)
 report={};candidates=[]
 for case in ['Baseline','C1','C2','C1+C2']:
  print('MODEL_START',case,flush=True)
  meta=json.loads((O/(case+'_r1.json')).read_text());rows=meta['counts'];acc={}
  for l in LANES:
   for bw in BWS:
    for seed in SEEDS:acc[l,bw,seed]=[]
  stage_ops=collections.Counter();optypes=collections.Counter()
  with gzip.open(O/(case+'_r1_events.jsonl.gz'),'rt') as f:
   for frame_i,line in enumerate(f):
    if frame_i%250==0:print('MODEL_FRAME',case,frame_i,flush=True)
    frame=json.loads(line)
    for ev in frame['events']:stage_ops[ev['stage']]+=ev['arithmetic'];optypes[ev['op']]+=ev['arithmetic']
    for l in LANES:
     for bw in BWS:
      for seed in SEEDS:
       rng=random.Random(seed*100000+frame_i)
       cycles=sum(duration(ev,l,bw,rng) for ev in frame['events'])
       # Raster work is measured; explicit scalar-equivalent service assumption.
       r=frame['render']['variants']['base']
       cycles+=math.ceil(frame['analytic_ops']/l)+math.ceil(r['raster_scalar_ops']/l)+math.ceil((40*r['tile_intersections']+3*1280*720)/bw)
       acc[l,bw,seed].append(cycles)
  case_candidates=[]
  for l in LANES:
   for bw in BWS:
    checks=[queue(acc[l,bw,s],rows) for s in SEEDS]
    feasible=all(x['covered_60fps_capacity'] for x in checks)
    item=dict(case=case,lanes_per_stage=l,logical_bytes_per_cycle=bw,seeds=SEEDS,
      covered_capacity_feasible=feasible,failure_reason='' if feasible else 'covered mean service exceeds 8,333,333.33 cycles/frame',
      worst_required_playout_ms=max(x['required_playout_offset_ms'] for x in checks),worst_queue_peak=max(x['queue_peak_frames'] for x in checks),
      nominal_capacity_fps=500000000/max(x['mean_service_cycles'] for x in checks),checks=checks)
    candidates.append(item);case_candidates.append(item)
  # Pareto frontier in (lanes, bandwidth), never sum unlike resources as area.
  feasible=[x for x in case_candidates if x['covered_capacity_feasible']]
  frontier=[x for x in feasible if not any(y['lanes_per_stage']<=x['lanes_per_stage'] and y['logical_bytes_per_cycle']<=x['logical_bytes_per_cycle'] and (y['lanes_per_stage'],y['logical_bytes_per_cycle'])!=(x['lanes_per_stage'],x['logical_bytes_per_cycle']) for y in feasible)]
  report[case]=dict(frontier=frontier,stage_arithmetic=dict(stage_ops),by_op_arithmetic=dict(optypes),
   full_pipeline_60fps='UNVERIFIED: projection, sort, prefix/list control excluded',relative_area=None)
 report['C1+C2+C3']=dict(report['C1+C2'],trace_source='C1+C2; bit-identical algorithm',
  sharing_credit='N/A: present frontend trace does not yet partition exact M04/M05 compatible operations or mixed precision; no unsupported generic FP32 sharing credit')
 payload=dict(model='serialized ordered operators; explicit reduction/pipeline/memory costs; partial pipeline',
  frequency_assumed_hz=500000000,target_fps=60,lanes=LANES,bytes_per_cycle=BWS,seeds=SEEDS,
  assumptions={'II':1,'ordinary_latency_cycles':4,'special_latency_cycles':16,'memory_request_cycles':4,'operator_random_delay_cycles':[0,7],'memory_backpressure_fraction':[0,.25],
   'ports':'one abstract read/write stream; bytes/cycle is combined logical bandwidth','buffer':'streamed operands; no proof of banked SRAM residency or exact port mapping',
   'schedule':'all operators serialized respecting recorded order and dependencies; no inter-frame overlap',
   'render':'24 equivalents/candidate + 9/pixel per existing counter, not format-specific RTL slots'},
  area_coefficients=[],excluded=['projection arithmetic','sort/prefix/list construction exact workload','finite bank/port assignment','RTL format mapping','C3 selectors/control area','PDK/SRAM area','500 MHz timing closure'],cases=report)
 (O/'resource_model.json').write_text(json.dumps(payload,indent=2));(O/'resource_candidates.json').write_text(json.dumps(candidates,indent=2))
 cols=['case','lanes_per_stage','logical_bytes_per_cycle','covered_capacity_feasible','failure_reason','worst_required_playout_ms','worst_queue_peak','nominal_capacity_fps']
 with (O/'resource_candidates.csv').open('w',newline='') as f:
  w=csv.DictWriter(f,cols);w.writeheader();w.writerows({k:x[k] for k in cols} for x in candidates)
 # Small model checks with independent expected queue behavior.
 assert duration({'view':True},16,16)==0
 test=[{'lookahead_frames':0}]*100
 assert queue([BUDGET/2]*100,test)['covered_60fps_capacity']
 assert not queue([BUDGET*2]*100,test)['covered_60fps_capacity']
 assert queue([BUDGET]*100,test)['queue_peak_frames']==0
 look=[{'lookahead_frames':3}]*100
 assert abs(queue([BUDGET/2]*100,look)['max_input_wait_ms']-50)<1e-9
 burst=queue([4*BUDGET,0,0,0]*25,test)
 assert burst['covered_60fps_capacity'] and burst['queue_peak_frames']>=3
 (O/'model_selfcheck.json').write_text(json.dumps({'views_free':True,'half_budget_pass':True,'double_budget_fail':True,'unit_budget_no_queue':True,'three_frame_wait_50ms':True,'burst_backlog_retained':True}))
 print('RESOURCE_MODEL_COMPLETE',flush=True)
if __name__=='__main__':main()

"""Canonical V11 production timing: remove saturation readbacks only, prove bit equality."""
from pathlib import Path
import sys,json,time,hashlib,datetime,subprocess,collections,gc,shutil
import numpy as np,torch
ROOT=Path('/tmp/v2_eval_20261101');sys.path.insert(0,str(ROOT))
import v2_runner_final as e
from packed_components import install_packed_components
from recenter_assets import apply as recenter

def signature(state):
 h=hashlib.sha256()
 for key in sorted(state):
  value=state[key]
  if isinstance(value,torch.Tensor):h.update(key.encode());h.update(value.cpu().numpy().tobytes())
 return h.hexdigest()
def quantize_no_diagnostic(x,bits,scale,offset=0,signed=True):
 lo,hi=(-(1<<(bits-1)),(1<<(bits-1))-1) if signed else (0,(1<<bits)-1)
 return torch.round((x-offset)/scale).clamp(lo,hi).to(torch.int32),0

checks=json.loads((ROOT/'production_parity.json').read_text()) if (ROOT/'production_parity.json').exists() else []
original_coeff=e.core.original_coeff
def no_teacher_fallback(*args,**kwargs):raise AssertionError('Original teacher MLP fallback is forbidden for compact deployment')
for subject in ['white_jacket','black_skirt','white_jacket_a40']:
 model='white_jacket_man_20k' if subject.startswith('white') else 'avrex_lbn1_full'
 a=e.core.RealAssetProvider(ROOT).load(e.D/'models'/model/'chkpnt120000.pth','cuda');a.pop('optimizer_states',None);a.pop('scheduler_states',None)
 poses=json.loads((e.D/'models'/model/'poses.json').read_text());allseq={key:torch.tensor(np.asarray([r[key] for r in poses]),device='cuda',dtype=torch.float32) for key in ['pose','Rh','Th']}
 saved=torch.load(ROOT/(subject+'_student.pt'),map_location='cuda',weights_only=True);profile=saved['profile'];e.network.PROFILES[profile]=([63,192,128],saved['state']['w1'].shape[1])
 for name in ['Full_K4','Full_K2','Full_K8','Temporal_only']:
  path=ROOT/subject/(name+'.json');data=json.loads(path.read_text())
  if data.get('production_saturation_readbacks_removed'):print('SKIP_PRODUCTION_COMPLETE',subject,name,flush=True);continue
  if data['network']=='original':e.core.original_coeff=original_coeff;front=e.Front(a)
  else:
   e.core.original_coeff=no_teacher_fallback
   net=e.network.Student(300,profile,30,saved['state']['part_ids']).cuda();net.load_state_dict(saved['state']);net.threshold=data['threshold']
   asset=dict(a)
   if 'offline_recenter_coeff' in saved:recenter(asset,saved['offline_recenter_coeff'],net)
   install_packed_components(net);identity=net.identity();net.identity=lambda:identity;front=e.Front(asset,net)
  k=data['K'];e.install(e.temporal,fit_k=k,ridge=.0005);e.packed_temporal.install(e.temporal)
  bank=torch.load(ROOT/subject/(name+'_bank8.pt'),map_location='cuda',weights_only=True);e.packed_temporal.prepare(front,bank)
  def engine(seq):return e.temporal.Temporal(front,seq,bank,k,lookahead=3 if k==4 else 2 if k==2 else 5)
  original_quantize=e.temporal.quantize;references={}
  for split,start,length in [('validation',1400,37),('test',1800,101)]:
   seq={key:value[start:start+length] for key,value in allseq.items()};eng=engine(seq)
   references[split]=[signature(eng.step(i)) for i in range(length)]
  e.temporal.quantize=quantize_no_diagnostic
  operators=collections.Counter();count=0
  for split,start,length in [('validation',1400,37),('test',1800,101)]:
   seq={key:value[start:start+length] for key,value in allseq.items()};eng=engine(seq)
   target=[r for r in data['quality'] if r['split']==split]
   for i in range(length):
    before=front.inner.counts['bone_solve'];meter=e.Counter()
    with meter:state=eng.step(i)
    assert not meter.unknown,dict(meter.unknown)
    assert signature(state)==references[split][i],(subject,name,split,i,'numeric change')
    total=meter.total+60*len(a['joint_parents'])*(front.inner.counts['bone_solve']-before)
    if i%k:total+=120*21*(2 if len(eng.trace[-1]['temporal_anchor_frames'])==2 else 1)
    assert total==target[i]['flop_equivalents'],(total,target[i]['flop_equivalents'])
    target[i]['logical_operator_read_bytes_production']=meter.read_bytes;target[i]['logical_operator_write_bytes_production']=meter.write_bytes
    operators.update(meter.by_op);count+=1
  # TensorDispatch exposes the decomposed arithmetic graph under no_grad.
  # Independently verify the actual inference-mode production outputs too.
  with torch.inference_mode():
   for split,start,length in [('validation',1400,37),('test',1800,101)]:
    seq={key:value[start:start+length] for key,value in allseq.items()};eng=engine(seq)
    for i in range(length):assert signature(eng.step(i))==references[split][i],(subject,name,split,i,'inference-mode numeric change')
  check=dict(subject=subject,configuration=name,frames=count,all_output_tensors_bit_identical=True,arithmetic_counts_identical=True,inference_mode_bit_identical=True,counter_execution_mode='no_grad decomposed arithmetic/operand-volume trace, separate from inference-mode timing',change='Remove saturation-count GPU-to-CPU readback only; retain clamp/round and all algorithm equations')
  check['teacher_fallback_forbidden']=data['network']!='original'
  checks=[r for r in checks if (r['subject'],r['configuration'])!=(subject,name)]+[check]
  seq={key:value[900:1901] for key,value in allseq.items()};times=[];power=None;handle=None;csvpath=ROOT/subject/(name+'_production_power.csv')
  for rep in range(7):
   eng=engine(seq)
   if rep==2:
    handle=csvpath.open('w');power=subprocess.Popen(['nvidia-smi','--query-gpu=timestamp,power.draw,utilization.gpu','--format=csv,noheader,nounits','-lms','100'],stdout=handle,stderr=subprocess.DEVNULL)
   before=front.inner.counts['full_frontend'];torch.cuda.synchronize();start_unix=time.time();start=time.perf_counter()
   with torch.inference_mode():
    for i in range(1001):state=eng.step(i)
   torch.cuda.synchronize();seconds=time.perf_counter()-start;end_unix=time.time()
   if rep>=2:times.append(dict(round=rep-2,seconds=seconds,frames=1001,start_unix=start_unix,end_unix=end_unix,fps=1001/seconds,full_frontend_calls=front.inner.counts['full_frontend']-before))
   del eng
  power.terminate();power.wait();handle.close();samples=[]
  for line in csvpath.read_text().splitlines():
   ts,w,util=[x.strip() for x in line.split(',')];stamp=datetime.datetime.strptime(ts,'%Y/%m/%d %H:%M:%S.%f').timestamp()
   if any(t['start_unix']<=stamp<=t['end_unix'] for t in times):samples.append(dict(timestamp=ts,watts=float(w),gpu_utilization=float(util)))
  assert samples
  standard_csv=ROOT/subject/(name+'_power.csv');backup_csv=ROOT/subject/(name+'_with_saturation_diagnostics_power.csv')
  if not backup_csv.exists():shutil.copy2(standard_csv,backup_csv)
  shutil.copy2(csvpath,standard_csv)
  data['timings_with_saturation_diagnostics']=data['timings'];data['power_samples_with_saturation_diagnostics']=data['power_samples'];data['mean_gpu_board_watts_with_saturation_diagnostics']=data['mean_gpu_board_watts']
  data['timings']=times;data['fps_median']=1001/float(np.median([t['seconds'] for t in times]));data['power_samples']=samples;data['mean_gpu_board_watts']=float(np.mean([s['watts'] for s in samples]));data['production_saturation_readbacks_removed']=True;data['production_parity']=check;data['operators_production']=dict(operators);data['timing_source_sha256']=e.core.file_hash(Path(__file__))
  data['production_implementation']='Canonical V11 quantize_no_diagnostic: saturation-count CPU readback excluded, clamp/round and Temporal/InputGate scheduling unchanged; 138-frame bit equality proved'
  e.dump(path,data);e.dump(ROOT/'production_parity.json',checks);print('PRODUCTION_COMPLETE',subject,name,data['fps_median'],flush=True)
  e.temporal.quantize=original_quantize;del bank,front;gc.collect();torch.cuda.empty_cache()
print('ALL_PRODUCTION_TIMING_COMPLETE',flush=True)

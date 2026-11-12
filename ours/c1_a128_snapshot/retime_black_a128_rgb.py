"""Align batch RGB conversion to the formal r4 entry: one clamp, same RGB8."""
from pathlib import Path
import argparse,datetime,hashlib,json,subprocess,sys,time
p=argparse.ArgumentParser();p.add_argument('--case',required=True);opt=p.parse_args();root=Path(__file__).resolve().parent
source=(root/'evaluate_black_a128.py').read_text();prefix=source.split('# First pass counts a common')[0]
prefix=prefix.replace("if dest.exists():print('SKIP_COMPLETE',name);sys.exit(0)",'').replace('.clamp(0,1)','')
native=source[source.index('native=None'):source.index('lpips=LearnedPerceptualImagePatchSimilarity')].replace('.clamp(0,1)','')
sys.argv=[str(root/'evaluate_black_a128.py'),'--case',opt.case]
ns={'__file__':str(root/'evaluate_black_a128.py'),'__name__':'r4_rgb_setup'};exec(compile(prefix,'r4_rgb_setup','exec'),ns);exec(compile(native,'r4_native_setup','exec'),ns)
torch,np=ns['torch'],ns['np'];front=ns['front'];path=root/'results'/(opt.case+'.json');data=json.loads(path.read_text())
if data.get('rgb_conversion')=='single clamp, shared r4 RGB8':print('SKIP_RGB_R4',opt.case);sys.exit(0)
if ns['net'] is not None:
 def forbidden(*a,**kw):raise AssertionError('Teacher fallback forbidden')
 ns['core'].original_coeff=forbidden
rows=[];csv=root/'results'/(opt.case+'_rgb_power_r4.csv');handle=None;power=None;checked=0
with torch.inference_mode():
 for rep in range(7):
  if rep==2:
   handle=csv.open('w');power=subprocess.Popen(['nvidia-smi','--query-gpu=timestamp,power.draw,utilization.gpu','--format=csv,noheader,nounits','-lms','100'],stdout=handle,stderr=subprocess.DEVNULL)
  torch.cuda.synchronize();before=front.inner.counts.copy();start=time.time();tick=time.perf_counter();eng=ns['engine'](900,1001)
  for i in range(1001):
   image=ns['native_step'](900+i,True) if ns['native'] is not None else ns['render'](eng.step(i))
   frame=(image.clamp(0,1)*255).byte().contiguous()
   if rep==0 and i<32:
    reference=(image.clamp(0,1).clamp(0,1)*255).byte().contiguous();assert torch.equal(reference,frame);checked+=1
  torch.cuda.synchronize();seconds=time.perf_counter()-tick
  if rep>=2:rows.append(dict(round=rep-2,frames=1001,seconds=seconds,fps=1001/seconds,start_unix=start,end_unix=time.time(),full_frontend_calls=1001 if ns['native'] is not None else front.inner.counts['full_frontend']-before['full_frontend'],bone_calls=1001 if ns['native'] is not None else front.inner.counts['bone_solve']-before['bone_solve']))
  print('RGB_R4',opt.case,rep,seconds,flush=True)
power.terminate();power.wait();handle.close();samples=[]
for line in csv.read_text().splitlines():
 ts,w,u=[v.strip() for v in line.split(',')];stamp=datetime.datetime.strptime(ts,'%Y/%m/%d %H:%M:%S.%f').timestamp()
 if any(t['start_unix']<=stamp<=t['end_unix'] for t in rows):samples.append(dict(timestamp=ts,watts=float(w),gpu_utilization=float(u)))
assert samples and checked==32
data['timing_rgb_before_common_clamp_removal']=data['timing']['rgb'];data['power_rgb_before_common_clamp_removal']=data['power']['rgb']
data['timing']['rgb']=dict(rounds=rows,fps_median=1001/float(np.median([r['seconds'] for r in rows])),warmups=2,frames=1001)
data['power']['rgb']=dict(samples=samples,mean_watts=float(np.mean([s['watts'] for s in samples])))
data['rgb_conversion']='single clamp, shared r4 RGB8';data['redundant_clamp_removal_rgb8_bit_identical_frames']=checked
data['rgb_timing_source_sha256']=hashlib.sha256(Path(__file__).read_bytes()).hexdigest();data['rgb_retimed_utc']=datetime.datetime.now(datetime.timezone.utc).isoformat()
ns['e'].dump(path,data);print('RGB_R4_COMPLETE',opt.case,data['timing']['rgb']['fps_median'],flush=True)

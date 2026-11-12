from pathlib import Path
import os,subprocess,sys,time,json,concurrent.futures
R=Path(__file__).resolve().parent
os.environ['PATH']='/root/miniconda3/envs/mmlphuman/bin:/usr/local/cuda/bin:'+os.environ.get('PATH','')
os.environ['TORCH_CUDA_ARCH_LIST']='8.9'
def run_subject(subject):
    if subject=='zzr':
        asset=R.parent/'zzr_training/wide128_fullrange/final_student.pt'
        while not asset.exists():
            if not subprocess.run(['pgrep','-f','python -u train_zzr_fixed.py'],stdout=subprocess.DEVNULL).returncode==0:
                raise RuntimeError('Training stopped without final student')
            time.sleep(20)
    for case,skinning in [('Original','auto'),('Compact_Gate','auto'),('Temporal_only','auto'),('Full_K4','auto'),('Compact_Gate','shared'),('Full_K4','dense')]:
        for rep in [1,2]:
            tag=case+('' if skinning=='auto' else '_'+skinning)
            dst=R.parent/'results'/subject/f'{tag}_r{rep}.json'
            if dst.exists():
                d=json.loads(dst.read_text())
                if d['frames']==1001 and 'cycle_events' in d['counts'][0] and 'network_weight_bytes' in d['counts'][0]:continue
                dst.rename(dst.with_name(dst.stem+'_superseded.json'))
            log=R.parent/f'{subject}_{tag}_r{rep}.log'
            cmd=[sys.executable,'-u',str(R/'measure_three.py'),'--subject',subject,'--case',case,'--repeat',str(rep),'--skinning',skinning]
            print('START',cmd,flush=True)
            with log.open('w') as h:r=subprocess.run(cmd,stdout=h,stderr=subprocess.STDOUT,env=os.environ)
            if r.returncode:raise RuntimeError(f'Failed {log}: '+log.read_text()[-2500:])
            print('DONE',subject,case,rep,flush=True)
with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
    futures=[pool.submit(run_subject,s) for s in ['black','white','zzr']]
    for f in concurrent.futures.as_completed(futures):f.result()
print('ALL_COMPLETE',flush=True)

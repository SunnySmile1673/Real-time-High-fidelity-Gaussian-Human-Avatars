"""Run in a new server directory; never invokes historical run_all.py."""
from pathlib import Path
import os,sys,shutil,subprocess,json,datetime,hashlib
R=Path(__file__).resolve().parent;runtime=R/'runtime';old=Path('/tmp/avat3r_three_20261105')
if not runtime.exists():shutil.copytree(old/'runtime',runtime,ignore=shutil.ignore_patterns('__pycache__','results'))
os.environ['PATH']='/root/miniconda3/envs/mmlphuman/bin:/usr/local/cuda/bin:'+os.environ['PATH']
os.environ['TORCH_CUDA_ARCH_LIST']='8.9'
def prepare(out):
 out.mkdir(exist_ok=True)
 for name in ['shared384.pt','Temporal_only_shared384_bank8.pt.gz','Full_K4_shared384_bank8.pt.gz']:
  shutil.copy2(old/'results/black'/name,out/name)
def run(case,n,rep,out,quality=False):
 cmd=[sys.executable,'-u',str(R/'measure_area.py'),'--runtime',str(runtime),'--out',str(out),'--case',case,'--frames',str(n),'--repeat',str(rep)]+(['--quality'] if quality else [])
 with (out/(case+f'_r{rep}.log')).open('w') as f:
  print('START',cmd,flush=True);r=subprocess.run(cmd,stdout=f,stderr=subprocess.STDOUT)
 if r.returncode:raise RuntimeError((out/(case+f'_r{rep}.log')).read_text()[-4000:])
 print('DONE',case,n,rep,flush=True)
cases=['Baseline','C1','C2','C1+C2']
prepare(R/'preflight')
for case in cases:run(case,20,1,R/'preflight')
(R/'preflight_passed.json').write_text(json.dumps({'all_four_algorithm_paths':True,'frames_each':20}))
prepare(R/'formal')
for rep in [1,2]:
 for case in cases:run(case,1001,rep,R/'formal',quality=rep==1)
(R/'formal_passed.json').write_text(json.dumps({'four_algorithm_paths_two_repeats':True,'C3':'identical trace; sharing model only'}))

from pathlib import Path
import os,subprocess,sys,concurrent.futures
r=Path(__file__).resolve().parents[1];env=os.environ.copy();env['SKEGS_V7_CONFIG']='T3_Q500';env['SKEGS_RUN_OUTPUT']=str(r/'build/candidate-v6')
jobs=[(g,'holdout',['--ordinary-policy','holdout_remaining.json']) for g in ['G2','G3','H0','H1']]+[('G0','backpressure',['--backpressure','29']),('G0','cancel',['--cancel-restart'])]
def run(j):
 g,label,args=j
 with (r/'build'/('extra_'+g+'_'+label+'.log')).open('wb') as f:p=subprocess.run([sys.executable,str(r/'verification/scripts/run_case.py'),'--design','candidate-v6','--group',g,'--profile','P12']+args,env=env,cwd=r,stdout=f,stderr=subprocess.STDOUT)
 print(g,label,p.returncode,flush=True)
with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:list(pool.map(run,jobs))

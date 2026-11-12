from pathlib import Path
import subprocess,os,sys,concurrent.futures,json
r=Path(__file__).resolve().parents[1];env=os.environ.copy();env['SKEGS_V7_CONFIG']='T3_Q500';env['SKEGS_RUN_OUTPUT']=str(r/'build/candidate-v6')
jobs=[(g,'development',[]) for g in ['G2','G3','H0','H1']]+[(g,'holdout',['--ordinary-policy','holdout_remaining.json']) for g in ['G0','G1','G2','G3','H0','H1']]+[('G0','backpressure',['--backpressure','29']),('G0','cancel',['--cancel-restart'])]
def run(j):
 g,label,args=j
 with (r/'reports_v6'/('parallel_'+g+'_'+label+'.log')).open('wb') as f:
  p=subprocess.run([sys.executable,str(r/'verification/scripts/run_case.py'),'--design','candidate-v6','--group',g,'--profile','P12']+args,env=env,cwd=r,stdout=f,stderr=subprocess.STDOUT)
 print(g,label,p.returncode,flush=True);return [g,label,p.returncode]
with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:results=list(pool.map(run,jobs))
(r/'reports_v6/parallel_results.json').write_text(json.dumps(results))

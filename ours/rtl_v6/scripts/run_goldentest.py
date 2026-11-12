from pathlib import Path
import os,sys,json,argparse,subprocess,concurrent.futures
R=Path(__file__).resolve().parents[1]
ap=argparse.ArgumentParser();ap.add_argument('--design',required=True,choices=['baseline-v3','candidate-v6']);ap.add_argument('--suite',choices=['release'],default='release');ap.add_argument('--workers',type=int,default=2);ap.add_argument('--start-index',type=int,default=0);a=ap.parse_args()
env=os.environ.copy();env['SKEGS_V7_CONFIG']='T3_Q500';env['SKEGS_RUN_OUTPUT']=str(R/'build'/a.design)
jobs=[(g,'development',[]) for g in ['G0','G1','G2','G3','H0','H1']]+[(g,'holdout',['--ordinary-policy','holdout_remaining.json']) for g in ['G0','G1','G2','G3','H0','H1']]+[('G0','backpressure',['--backpressure','29']),('G0','cancel',['--cancel-restart'])]
jobs=jobs[a.start_index:]
out=R/'build'/a.design;out.mkdir(parents=True,exist_ok=True)
def run(j):
 g,label,args=j;cmd=[sys.executable,str(R/'verification/scripts/run_case.py'),'--design',a.design,'--group',g,'--profile','P12']+args
 with (out/f'{g}_{label}.log').open('wb') as f:p=subprocess.run(cmd,cwd=R,env=env,stdout=f,stderr=subprocess.STDOUT)
 print(g,label,p.returncode,flush=True);return {'group':g,'suite':label,'exit':p.returncode}
with concurrent.futures.ThreadPoolExecutor(max_workers=a.workers) as pool:results=list(pool.map(run,jobs))
(out/'suite.json').write_text(json.dumps(results,indent=2));sys.exit(any(x['exit'] for x in results))

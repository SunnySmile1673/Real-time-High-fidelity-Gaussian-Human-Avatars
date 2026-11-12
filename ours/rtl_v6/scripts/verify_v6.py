"""Production system regression with mandatory original-Golden acceptance."""
from pathlib import Path
import argparse,os,sys,subprocess,json,hashlib
r=Path(__file__).resolve().parents[1]
a=argparse.ArgumentParser();a.add_argument('--workers',type=int,default=2);a.add_argument('--fresh',action='store_true');args=a.parse_args();assert args.workers>0
env=os.environ.copy();env.update(PYTHONUTF8='1',SKEGS_V7_CONFIG='T3_Q500',SKEGS_V5_CONFIG='color1024',SKEGS_V6_GATE='1',SKEGS_FORCE_NEW_RUN='1' if args.fresh else '0')
legacy=subprocess.run([sys.executable,str(r/'scripts/run_goldentest.py'),'--design','candidate-v6','--workers',str(args.workers)],cwd=r,env=env)
source=json.loads((r/'source_manifest.json').read_text())['files']
for p in (r/'build/candidate-v6').rglob('run.json'):
 d=json.loads(p.read_text())
 if d.get('selected_design_sha256')!=source or not d.get('functional_passed'):continue
 capture=p.parent/'actual_samples.txt';errors=p.parent/'sample_errors.json'
 assert errors.exists(),('Missing recorded capture hash',p)
 assert hashlib.sha256(capture.read_bytes()).hexdigest()==json.loads(errors.read_text())['capture_sha256'],('Capture modified since DUT run',p)
subprocess.run([sys.executable,str(r/'scripts/compare_original_v6.py')],cwd=r,env=env,check=True)
subprocess.run([sys.executable,str(r/'scripts/summarize_v6.py')],cwd=r,env=env,check=True)
summary=json.loads((r/'reports_v6/regression_summary.json').read_text())
accepted=len(summary)==14 and legacy.returncode==0 and all(x['compile'] and x['functional'] and x['existing_numerical_gate'] and x['original_golden_passed'] for x in summary)
result={'accepted':accepted,'legacy_runner_exit':legacy.returncode,'original_golden_passed_cases':sum(x['original_golden_passed'] for x in summary),'expected_cases':14,'criterion':'unchanged original Golden threshold; encoded-reference checks are supplemental'}
(r/'reports_v6/system_acceptance.json').write_text(json.dumps(result,indent=2))
print('ORIGINAL_GOLDEN_SYSTEM_ACCEPTANCE', 'PASS' if accepted else 'FAIL',result,flush=True)
sys.exit(0 if accepted else 2)

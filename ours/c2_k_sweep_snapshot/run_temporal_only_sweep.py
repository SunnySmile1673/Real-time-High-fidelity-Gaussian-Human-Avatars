from pathlib import Path
import argparse,json,subprocess,sys,datetime
root=Path(__file__).resolve().parent
p=argparse.ArgumentParser();p.add_argument('--ks',nargs='+',type=int,default=[1,2,4,6,8,10]);args=p.parse_args()
for person in ['black_skirt','white_jacket']:
 for k in args.ks:
  label=f'{person}_K{k}';print('START',label,flush=True)
  if (root/'results'/(label+'.json')).exists():print('SKIP_COMPLETE',label,flush=True);continue
  with (root/(label+'.log')).open('w') as log:
   r=subprocess.run([sys.executable,'-u',str(root/'evaluate_temporal_only_k.py'),'--subject',person,'--K',str(k)],stdout=log,stderr=subprocess.STDOUT)
  if r.returncode:print('FAILED',label,r.returncode,flush=True);sys.exit(r.returncode)
  print('DONE',label,flush=True)
(root/'complete.json').write_text(json.dumps(dict(status='complete',ks=args.ks,subjects=['black_skirt','white_jacket'],innovation1=False,completed_utc=datetime.datetime.now(datetime.timezone.utc).isoformat())))
print('ALL_PURE_TEMPORAL_COMPLETE',flush=True)

"""Re-execute identical algorithm, label only RTL-supported shared work."""
from pathlib import Path
import argparse,sys,ast,inspect,textwrap,contextlib,gzip,json,hashlib,time
p=argparse.ArgumentParser();p.add_argument('--previous',required=True);p.add_argument('--out',required=True);p.add_argument('--repeat',type=int,default=1);p.add_argument('--frames',type=int,default=1001);a=p.parse_args()
P=Path(a.previous);O=Path(a.out);O.mkdir(parents=True,exist_ok=True)
import shutil
for name in ['shared384.pt','Full_K4_shared384_bank8.pt.gz']:
 if not (O/name).exists():shutil.copy2(P/'formal'/name,O/name)
src=(P/'measure_area.py').read_text().split('# Independent warmup')[0]
sys.argv=[str(P/'measure_area.py'),'--runtime',str(P/'runtime'),'--out',str(O),'--case','C1+C2','--repeat',str(a.repeat),'--frames',str(a.frames)]
E={'__file__':str(P/'measure_area.py'),'__name__':'c3_instrumentation'};exec(compile(src,'c3_instrumentation','exec'),E)
core=E['core'];torch=E['torch'];front=E['front'];ns=E['ns']
@contextlib.contextmanager
def scope(label):
 old=E['stage'][0];E['stage'][0]=label
 try:yield
 finally:E['stage'][0]=old
def wrap(stmts):return ast.With(items=[ast.withitem(context_expr=ast.Call(func=ast.Name(id='_c3_scope',ctx=ast.Load()),args=[ast.Constant('M05_PRE')],keywords=[]))],body=stmts)
class Label(ast.NodeTransformer):
 def visit_Assign(self,node):
  self.generic_visit(node)
  if any(isinstance(t,ast.Name) and t.id in ['cv','dv','d','attr'] for t in node.targets):return ast.copy_location(wrap([node]),node)
  return node
 def visit_FunctionDef(self,node):
  self.generic_visit(node)
  if node.name=='prop':node.body=[wrap(node.body)]
  return node
source=textwrap.dedent(inspect.getsource(core.Frontend.__call__));tree=ast.fix_missing_locations(Label().visit(ast.parse(source)))
core.__dict__['_c3_scope']=scope;exec(compile(tree,'c3_stage_labels','exec'),core.__dict__);core.Frontend.__call__=core.__dict__['__call__']
eng=ns['engine'](900,5)
for j in range(5):eng.step(j)
eng=ns['engine'](900,a.frames);prior=json.loads((P/'formal/C1+C2_r1.json').read_text());summary=[];started=time.time()
with gzip.open(P/'formal/C1+C2_r1_events.jsonl.gz','rt') as old,gzip.open(O/f'workload_v2_r{a.repeat}.jsonl.gz','wt') as output:
 for j in range(a.frames):
  previous=json.loads(next(old));meter=E['Ordered']()
  with meter:state=eng.step(j)
  assert not meter.unknown,dict(meter.unknown)
  row=prior['counts'][j];assert E['digest'](state)==row['output_sha256'],('algorithm_changed',j)
  assert meter.total==sum(x['arithmetic'] for x in previous['events']),(j,meter.total)
  assert meter.mac==row['frontend_mac']
  events=[{k:x[k] for k in ['id','stage','op','arithmetic','mac','compare_elements','convert_elements','read_bytes','write_bytes','view']} for x in meter.seq]
  output.write(json.dumps(dict(frame=900+j,events=events,render=previous['render'],analytic_ops=previous['analytic_ops'],row=row),separators=(',',':'))+'\n')
  summary.append(dict(frame=900+j,output_sha256=row['output_sha256'],frontend_arithmetic=meter.total,network_mac=sum(x['mac'] for x in events if x['stage']=='network'),pre_mac=sum(x['mac'] for x in events if x['stage']=='M05_PRE')))
  if j%100==0:print('TRACE',a.repeat,j,round(time.time()-started,1),flush=True)
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
(O/f'trace_v2_r{a.repeat}.json').write_text(json.dumps(dict(frames=a.frames,algorithm_unchanged=True,all_frame_hashes_match_previous=True,source_sha256=sha(Path(__file__)),prior_source_sha256=sha(P/'measure_area.py'),previous_trace_sha256=sha(P/'formal/C1+C2_r1_events.jsonl.gz'),rows=summary),indent=2))
print('TRACE_COMPLETE',a.repeat,flush=True)

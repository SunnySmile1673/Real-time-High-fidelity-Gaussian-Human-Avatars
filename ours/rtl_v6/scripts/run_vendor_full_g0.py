from pathlib import Path
import tempfile,shutil,json,subprocess,sys,hashlib,re
from compile_local import run,tool
R=Path(__file__).resolve().parents[1];m=json.loads((R/'source_manifest.json').read_text())
refs=[]
for p in (R/'build/candidate-v5').rglob('run.json'):
 x=json.loads(p.read_text())
 if x['group']=='G0' and not (x['backpressure_seed'] or x['cancel_restart'] or x.get('ordinary_policy')) and x['selected_design_sha256']==m['files'] and x.get('all_requested_steps_passed'):refs.append(p.parent)
assert len(refs)==1,refs
out=R/'build/vendor_full_G0';out.mkdir(parents=True,exist_ok=True);t=Path(tempfile.mkdtemp(dir=str(Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]/'build'),prefix='skegs_v5_vendor_g0_'))
subprocess.run([sys.executable,str(R/'scripts/prepare_external_case.py'),'--run',str(refs[0]),'--output',str(t)],check=True)
for n in m['files']:
 (t/n).parent.mkdir(parents=True,exist_ok=True);shutil.copy2(R/n,t/n)
files=(R/'profiles/asic_design.f').read_text().splitlines();ip={}
for p in (R/'IP').glob('*/VERILOG/*tt1v25c.v'):
 shutil.copy2(p,t/p.name);files.append(p.name);ip[p.name]=hashlib.sha256(p.read_bytes()).hexdigest()
assert len(ip)==2
s=json.loads((refs[0]/'executed_manifest.json').read_text());defs=[d for d in s['defines'] if d!='SKEGS_SRAM_BEHAVIORAL']+['TSMC_CM_UNIT_DELAY'];files.append('tb_vendor_rtl.v')
(out/'inputs.json').write_text(json.dumps({'project_model_source_run':str(refs[0]),'RTL_sha256':m['files'],'vendor_files_sha256':ip,'defines':defs,'testbench_sha256':hashlib.sha256((t/'tb_vendor_rtl.v').read_bytes()).hexdigest(),'stage':str(t)},indent=2))
for n in ['external_case.json','tb_vendor_rtl.v','executed_case.json']:shutil.copy2(t/n,out/n)
run([tool('vlib'),'work'],t,out/'vlib.log')
run([tool('vlog'),'-vlog01compat']+['+define+'+d for d in defs]+['+incdir+.']+[f'+incdir+M{i:02d}' for i in range(1,11)]+files,t,out/'vlog.log')
print('Compiled vendor G0; executing actual DUT',flush=True)
with (out/'simulation.log').open('wb') as f:
 p=subprocess.run([tool('vsim'),'-c','work.tb_full_chain','-do','run -all; quit -f'],cwd=t,stdout=f,stderr=subprocess.STDOUT)
for n in ['actual_samples.txt','performance.txt','architecture_counters.txt']:
 if (t/n).exists():shutil.copy2(t/n,out/n)
with (out/'comparison.log').open('wb') as f:
 q=subprocess.run([sys.executable,str(R/'scripts/compare_external.py'),'--stage',str(out),'--simulation-log',str(out/'simulation.log')],stdout=f,stderr=subprocess.STDOUT)
errors=out/'original_golden_errors.json';comp=json.loads(errors.read_text()) if errors.exists() else {}
status={'simulation_exit':p.returncode,'comparison_exit':q.returncode,'fixed_reference_passed':comp.get('fixed384_passed',False),'original_2_5_passed':comp.get('original_2_5_percent_comparison_passed',False),'scope':'one G0 development sample case, original tt1v25c with unit delay; no SDF/DC signoff'}
(out/'result.json').write_text(json.dumps(status,indent=2));print(status,flush=True)
sys.exit(0 if p.returncode==q.returncode==0 and status['fixed_reference_passed'] and status['original_2_5_passed'] else 1)

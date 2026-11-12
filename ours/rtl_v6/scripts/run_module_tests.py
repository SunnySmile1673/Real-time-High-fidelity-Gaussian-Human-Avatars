from pathlib import Path
import tempfile,shutil,json,sys
from compile_local import tool,run
R=Path(__file__).resolve().parents[1]
tests=[(mod,top,R/mod/'verification'/(top+'.v')) for mod,top in [('M07','tb_write_combine64'),('M08','tb_m08_cancel_io'),('M08','tb_m08_terminal'),('M10','tb_key_visibility')]]
tests.append(('M10','tb_visibility_boundaries',R/'M10/verification/tb_visibility_boundaries.v'))
tests.append(('M10','tb_dma_sram',R/'M10/verification/tb_dma_sram.v'))
tests.append(('M08','tb_context_sram',R/'M08/verification/tb_context_sram.v'))
results=[]
only=sys.argv[1] if len(sys.argv)>1 else None
if only:tests=[t for t in tests if t[1]==only]
for mod,top,source in tests:
 tb=R/mod/'verification'/source.name;tb.parent.mkdir(exist_ok=True)
 assert tb.is_file(),('Missing delivered testbench',tb)
 t=Path(tempfile.mkdtemp(dir=str(Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]/'build'),prefix='skegs_v4_module_'));out=R/'build/module_tests'/top;out.mkdir(parents=True,exist_ok=True)
 for sub in [mod,'SRAM']:shutil.copytree(R/sub,t/sub)
 shutil.copy2(tb,t/tb.name)
 src=[p.relative_to(t).as_posix() for p in (t/mod).glob('*.v')]+['SRAM/rtl/skegs_sram.v','SRAM/verification/skegs_sram_model.v',tb.name]
 run([tool('iverilog'),'-g2001','-DSKEGS_SRAM_BEHAVIORAL','-s',top,'-I',mod,'-o','test.vvp']+src,t,out/'iverilog.log')
 run([tool('vlib'),'work'],t,out/'vlib.log')
 run([tool('vlog'),'-vlog01compat','+define+SKEGS_SRAM_BEHAVIORAL',f'+incdir+{mod}']+src,t,out/'vlog.log')
 run([tool('vsim'),'-c','work.'+top,'-do','run -all; quit -f'],t,out/'simulation.log')
 s=(out/'simulation.log').read_text(encoding='utf-8');ok='PASS' in s and 'FAIL' not in s
 results.append({'test':top,'passed':ok,'source':str(source),'capture':str(out/'simulation.log')});print(top,ok,flush=True)
(R/'reports'/('module_tests.json' if not only else only+'.json')).write_text(json.dumps(results,indent=2));sys.exit(not all(x['passed'] for x in results))

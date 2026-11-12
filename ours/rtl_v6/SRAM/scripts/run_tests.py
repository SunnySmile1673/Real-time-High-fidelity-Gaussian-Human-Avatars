from pathlib import Path
import sys,tempfile,shutil,json
R=Path(__file__).resolve().parents[2];sys.path.insert(0,str(R/'scripts'))
from compile_local import tool,run
out=R/'build/sram_tests';out.mkdir(parents=True,exist_ok=True)
t=Path(tempfile.mkdtemp(dir=R/'build',prefix='skegs_v6_sram_tests_'))
src=['SRAM/rtl/skegs_sram.v','SRAM/verification/skegs_sram_model.v','SRAM/verification/tb_sram.v']
for n in src:shutil.copy2(R/n,t/Path(n).name)
src=[Path(n).name for n in src]
results=[]
results.append(run([tool('iverilog'),'-g2001','-DSKEGS_SRAM_BEHAVIORAL','-s','tb_sram','-o','test.vvp']+src,t,out/'iverilog.log'))
run([tool('vvp'),'test.vvp'],t,out/'vvp.log')
assert 'PASS ALL SRAM' in (out/'vvp.log').read_text() and 'FAIL' not in (out/'vvp.log').read_text()
run([tool('vlib'),'work'],t,out/'vlib.log')
results.append(run([tool('vlog'),'-vlog01compat','+define+SKEGS_SRAM_BEHAVIORAL']+src,t,out/'vlog.log'))
results.append(run([tool('vsim'),'-c','work.tb_sram','-do','run -all; quit -f'],t,out/'simulation.log'))
s=(out/'simulation.log').read_text();assert 'PASS ALL SRAM' in s and 'FAIL' not in s
(out/'result.json').write_text(json.dumps(results,indent=2));print('PASS SRAM tests')

from pathlib import Path
import tempfile,shutil,sys,json
from compile_local import tool,run
R=Path(__file__).resolve().parents[1]
out=R/'build/v5_unit';out.mkdir(parents=True,exist_ok=True)
t=Path(tempfile.mkdtemp(dir=str(Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]/'build'),prefix='skegs_v5_unit_'))
src=['M05/m05_param_cache.v','M05/verification/tb_param_sram.v','SRAM/rtl/skegs_sram.v','SRAM/verification/skegs_sram_model.v']
for n in src:shutil.copy2(R/n,t/Path(n).name)
src=[Path(n).name for n in src]
run([tool('iverilog'),'-g2001','-DSKEGS_SRAM_BEHAVIORAL','-s','tb_param_sram','-o','test.vvp']+src,t,out/'iverilog.log')
run([tool('vlib'),'work'],t,out/'vlib.log')
run([tool('vlog'),'-vlog01compat','+define+SKEGS_SRAM_BEHAVIORAL']+src,t,out/'vlog.log')
run([tool('vsim'),'-c','work.tb_param_sram','-do','run -all; quit -f'],t,out/'simulation.log')
s=(out/'simulation.log').read_text();assert 'PASS PARAM CACHE' in s and 'FAIL' not in s
(out/'result.json').write_text(json.dumps({'passed':True,'test':'unchanged optional parameter cache contract, register implementation'},indent=2));print('PASS optional parameter cache contract')

from pathlib import Path
import tempfile,shutil,json,sys
VENDOR="--vendor" in sys.argv
RUN="--run" in sys.argv
TOP="tb_ct_run" if RUN else "tb_ct_finish"
from compile_local import tool,run
R=Path(__file__).resolve().parents[1];t=Path(tempfile.mkdtemp(dir=str(Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]/'build'),prefix='skegs_v5_ct_'));out=R/('build/ct_run_vendor_test' if RUN and VENDOR else 'build/ct_run_test' if RUN else 'build/ct_vendor_test' if VENDOR else 'build/ct_test');out.mkdir(parents=True,exist_ok=True)
for n in ['M09','SRAM']:shutil.copytree(R/n,t/n)
src=[p.relative_to(t).as_posix() for p in (t/'M09').glob('*.v')]+['M09/verification/'+TOP+'.v','SRAM/rtl/skegs_sram.v','SRAM/verification/skegs_sram_model.v']
if VENDOR:
 src.remove('SRAM/verification/skegs_sram_model.v')
 for p in (R/'IP').glob('*/VERILOG/*tt1v25c.v'):
  shutil.copy2(p,t/p.name);src.append(p.name)
idef='-DTSMC_CM_UNIT_DELAY' if VENDOR else '-DSKEGS_SRAM_BEHAVIORAL'
vdef='+define+TSMC_CM_UNIT_DELAY' if VENDOR else '+define+SKEGS_SRAM_BEHAVIORAL'
run([tool('iverilog'),'-g2001',idef,'-s',TOP,'-o','test.vvp']+src,t,out/'iverilog.log')
run([tool('vlib'),'work'],t,out/'vlib.log')
run([tool('vlog'),'-vlog01compat',vdef]+src,t,out/'vlog.log')
run([tool('vsim'),'-c','work.'+TOP,'-do','run -all; quit -f'],t,out/'simulation.log')
s=(out/'simulation.log').read_text();assert ('PASS CT RUN' if RUN else 'PASS CT FINISH') in s and 'FAIL' not in s
(out/'result.json').write_text(json.dumps({'passed':True,'vendor':VENDOR,'test':TOP,'scope':'directed alpha=0.5, two contributions, 256 pixels and backpressure; supplemental to Golden' if RUN else 'CT INIT/FINISH banks, backpressure, cancel/restart; not RUN alpha Golden'},indent=2));print('PASS',TOP)

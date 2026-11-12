from pathlib import Path
import tempfile,shutil,json
from compile_local import tool,run
R=Path(__file__).resolve().parents[1];t=Path(tempfile.mkdtemp(dir=str(Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]/'build'),prefix='skegs_v5_writeback_'));out=R/'build/writeback_test';out.mkdir(parents=True,exist_ok=True)
shutil.copytree(R/'M06',t/'M06')
shutil.copytree(R/'SRAM',t/'SRAM')
src=[p.relative_to(t).as_posix() for p in (t/'M06').glob('*.v')]+['M06/verification/m06_cluster_v4_reference.v','M06/verification/tb_local_writeback.v','SRAM/rtl/skegs_sram.v','SRAM/verification/skegs_sram_model.v']
run([tool('iverilog'),'-g2001','-DSKEGS_SRAM_BEHAVIORAL','-s','tb_local_writeback','-I','M06','-o','test.vvp']+src,t,out/'iverilog.log')
run([tool('vlib'),'work'],t,out/'vlib.log')
run([tool('vlog'),'-vlog01compat','+define+SKEGS_SRAM_BEHAVIORAL','+incdir+M06']+src,t,out/'vlog.log')
run([tool('vsim'),'-c','work.tb_local_writeback','-do','run -all; quit -f'],t,out/'simulation.log')
s=(out/'simulation.log').read_text();assert 'PASS LOCAL WRITEBACK' in s and 'FAIL' not in s
(out/'result.json').write_text(json.dumps({'passed':True,'scope':'writeback structural equivalence only; not numerical Golden'},indent=2));print('PASS local writeback')

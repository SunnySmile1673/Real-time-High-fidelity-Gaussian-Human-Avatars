from pathlib import Path
import shutil,tempfile,json
from compile_local import run,tool
R=Path(__file__).resolve().parents[1];t=Path(tempfile.mkdtemp(dir=str(Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]/'build'),prefix='skegs_v4_external_tb_'))
for d in [f'M{i:02d}' for i in range(1,11)]+['top','SRAM']:shutil.copytree(R/d,t/d)
for p in (R/'build/external_case_compile').iterdir():
 if p.is_file():shutil.copy2(p,t/p.name)
out=R/'build/external_case_compile'
run([tool('vlib'),'work'],t,out/'vlib.log')
src=(R/'profiles/rtl_design.f').read_text(encoding='utf-8').splitlines()+['SRAM/verification/skegs_sram_model.v']
defines=json.loads((out/'external_case.json').read_text(encoding='utf-8'))['source_snapshot']['defines']
defines=[d for d in defines if d!='SKEGS_SRAM_BEHAVIORAL']+['SKEGS_SRAM_BEHAVIORAL']
for tb in ['tb_vendor_rtl.v','tb_gls_ports.v']:
 run([tool('iverilog'),'-g2001','-s','tb_full_chain','-o',tb+'.vvp']+['-D'+d for d in defines]+['-I','.']+sum([['-I',f'M{i:02d}'] for i in range(1,11)],[])+src+[tb],t,out/(tb+'.iverilog.log'))
 run([tool('vlog'),'-vlog01compat']+['+define+'+d for d in defines]+['+incdir+.']+[f'+incdir+M{i:02d}' for i in range(1,11)]+src+[tb],t,out/(tb+'.log'))
print('PASS external TB port/reference compilation (project model only; no vendor/GLS run)')

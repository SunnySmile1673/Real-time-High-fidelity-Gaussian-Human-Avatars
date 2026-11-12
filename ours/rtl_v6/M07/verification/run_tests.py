from pathlib import Path
import sys,shutil,json
r=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(r/'scripts'))
from compile_local import run,tool
for top,marker in [('tb_write_combine64','PASS WRITE_COMBINE64'),('tb_combine_forwarding','PASS COMBINE_FORWARDING')]:
 out=r/'build/m07_tests'/top;out.mkdir(parents=True,exist_ok=True)
 src=['M07/m07_write_combine64.v','SRAM/rtl/skegs_sram.v','SRAM/verification/skegs_sram_model.v',f'M07/verification/{top}.v']
 for name in src:
  p=out/name;p.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(r/name,p)
 commands=[[tool('iverilog'),'-g2001','-DSKEGS_SRAM_BEHAVIORAL','-s',top,'-o','test.vvp']+src,[tool('vvp'),'test.vvp'],[tool('vlib'),'work'],[tool('vlog'),'-vlog01compat','+define+SKEGS_SRAM_BEHAVIORAL']+src,[tool('vsim'),'-c','work.'+top,'-do','run -all; quit -f']]
 for i,cmd in enumerate(commands):
  run(cmd,out,out/f'step_{i}.log')
  if i in [1,4]:
   text=(out/f'step_{i}.log').read_text();assert marker in text and 'FAIL' not in text,text
 (out/'result.json').write_text(json.dumps({'passed':True,'test':top,'simulators':['Icarus -g2001','ModelSim -vlog01compat']}))
 print('PASS',top,'both simulators',flush=True)

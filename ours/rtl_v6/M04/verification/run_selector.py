from pathlib import Path
import sys,json,shutil
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/'scripts'))
from compile_local import run,tool
r=Path(__file__).resolve().parents[2];out=r/'build/m04_selector';out.mkdir(parents=True,exist_ok=True)
src=[str(p.relative_to(r)).replace('\\','/') for p in (r/'M04').glob('*.v')]+['M04/verification/tb_geometry_select.v']
# Relative sources resolve from copied, isolated module directory.
for p in src:
 q=out/p;q.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(r/p,q)
commands=[[tool('iverilog'),'-g2001','-s','tb_geometry_select','-o','test.vvp']+src,[tool('vvp'),'test.vvp'],[tool('vlib'),'work'],[tool('vlog'),'-vlog01compat']+src,[tool('vsim'),'-c','work.tb_geometry_select','-do','run -all; quit -f']]
for i,c in enumerate(commands):
 run(c,out,out/f'step_{i}.log')
 if i in [1,4]:
  s=(out/f'step_{i}.log').read_text();assert 'PASS GEOMETRY SELECT' in s and 'FAIL' not in s,s
(out/'result.json').write_text(json.dumps({'passed':True,'checks_per_simulator':172908,'simulators':['Icarus -g2001','ModelSim -vlog01compat']}));print('PASS selector both simulators')

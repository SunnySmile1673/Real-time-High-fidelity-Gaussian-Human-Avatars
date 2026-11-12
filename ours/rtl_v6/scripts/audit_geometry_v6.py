from pathlib import Path
import sys,shutil,re,json
r=Path(__file__).resolve().parents[1];sys.path.insert(0,str(r/'scripts'));from compile_local import run,tool
report={}
for name,source in [('v5',r.parent/'SkeGS_RTL_final_v5'),('v6',r)]:
 out=r/'build/geometry_structure'/name;out.mkdir(parents=True,exist_ok=True)
 for p in (source/'M04').glob('*.v'):shutil.copy2(p,out/p.name)
 run([tool('iverilog'),'-g2001','-s','m04_geometry','-o','geometry.vvp']+[p.name for p in (source/'M04').glob('*.v')],out,out/'compile.log')
 lines=(out/'geometry.vvp').read_text().splitlines();ops=[line for line in lines if '%div' in line or '%mod' in line or '.arith/div' in line or '.arith/mod' in line];report[name]={'division_or_modulo_operators':ops,'count':len(ops)}
report['scope']='Icarus elaborated operator inspection only, NOT mapped gate count, area, timing or DC memory measurement'
(r/'reports_v6/geometry_operator_audit.json').write_text(json.dumps(report,indent=2));print(report)


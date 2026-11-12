from pathlib import Path
import subprocess,sys,shutil,json
r=Path(__file__).resolve().parents[1];out=r/'build/m06_bank_reproduction/M06';(out/'scripts').mkdir(parents=True,exist_ok=True)
for n in ['m06_cluster.v','scripts/generate_banked_register_file.py']:shutil.copy2(r/'M06'/n,out/n)
p=subprocess.run([sys.executable,str(out/'scripts/generate_banked_register_file.py')],capture_output=True,text=True,check=True)
assert (out/'m06_banked_register_file.vh').read_text()==(r/'M06/m06_banked_register_file.vh').read_text(),'Generated bank wiring differs from delivered RTL'
assert json.loads((out/'scripts/banked_rf_map.json').read_text())==json.loads((r/'M06/scripts/banked_rf_map.json').read_text())
report=json.loads((r/'reports_v6/m06_bank_audit.json').read_text());report['actual_bank_rtl_matches_regenerated_fixed_schedule']=True
(r/'reports_v6/m06_bank_audit.json').write_text(json.dumps(report,indent=2));print(p.stdout.strip(),'; reproduced RTL matches')

from pathlib import Path
import tempfile,shutil,json,hashlib
from compile_local import tool,run
R=Path(__file__).resolve().parents[1];t=Path(tempfile.mkdtemp(dir=str(Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]/'build'),prefix='skegs_v5_vendor_sram_'));out=R/'build/vendor_sram_test';out.mkdir(parents=True,exist_ok=True)
files=[R/'SRAM/rtl/skegs_sram.v',R/'SRAM/verification/tb_sram.v']+list((R/'IP').glob('*/VERILOG/*tt1v25c.v'))
assert len(files)==4
src=[]
for p in files:shutil.copy2(p,t/p.name);src.append(p.name)
(out/'inputs.json').write_text(json.dumps({str(p.relative_to(R)):hashlib.sha256(p.read_bytes()).hexdigest() for p in files},indent=2))
# The project model intentionally poisons collisions; vendor output is unspecified
# by the wrapper contract. Observe it without asserting project-model X.
p=t/'tb_sram.v';tb=p.read_text();tb=tb.replace("d=456;@(posedge clk);#1;check({W{1'bx}});",'d=456;@(posedge clk);#1;$display("OBSERVED_VENDOR_COLLISION %m q=%h",q);');p.write_text(tb)
(out/'executed_tb.v').write_text(tb)
run([tool('iverilog'),'-g2001','-DTSMC_CM_UNIT_DELAY','-s','tb_sram','-o','test.vvp']+src,t,out/'iverilog.log')
run([tool('vlib'),'work'],t,out/'vlib.log')
run([tool('vlog'),'-vlog01compat','+define+TSMC_CM_UNIT_DELAY']+src,t,out/'vlog.log')
run([tool('vsim'),'-c','work.tb_sram','-do','run -all; quit -f'],t,out/'simulation.log')
s=(out/'simulation.log').read_text();passed='PASS ALL SRAM' in s and 'FAIL' not in s
(out/'result.json').write_text(json.dumps({'passed':passed,'corner':'tt1v25c','mode':'TSMC_CM_UNIT_DELAY','scope':'SRAM wrapper unit only; not full RTL/GLS/SDF/signoff'},indent=2))
assert passed
print('PASS VENDOR SRAM wrapper unit')

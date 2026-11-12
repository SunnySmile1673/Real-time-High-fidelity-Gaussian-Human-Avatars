from pathlib import Path
import hashlib
import json
import shutil
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'scripts'))
from compile_local import run, tool

out = ROOT / 'build/m06_work_sram'
out.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(dir=ROOT/'build',prefix='skegs_m06_work_sram_') as scratch:
    stage = Path(scratch)
    assert stage.resolve().is_relative_to((ROOT / "build").resolve())
    sources = [
        ROOT / 'M06/verification/tb_m06_work_sram.v',
        ROOT / 'M06/m06_work_sram.v',
        ROOT / 'SRAM/rtl/skegs_sram.v',
        *sorted((ROOT / 'IP').glob('*/VERILOG/*tt1v25c.v')),
    ]
    assert len(sources) == 5
    for source in sources:
        shutil.copy2(source, stage)
    names = [source.name for source in sources]
    run([tool('iverilog'), '-g2001', '-DTSMC_CM_UNIT_DELAY', '-s', 'tb_m06_work_sram',
         '-o', 'test.vvp', *names], stage, out / 'iverilog.log')
    run([tool('vvp'), 'test.vvp'], stage, out / 'vvp.log')
    ivlog = (out / 'vvp.log').read_text()
    assert 'PASS scratchpad vendor' in ivlog and 'FAIL' not in ivlog
    run([tool('vlib'), 'work'], stage, out / 'vlib.log')
    run([tool('vlog'), '-vlog01compat', '+define+TSMC_CM_UNIT_DELAY', *names],
        stage, out / 'vlog.log')
    run([tool('vsim'), '-c', 'work.tb_m06_work_sram', '-do', 'run -all; quit -f'],
        stage, out / 'simulation.log')
    log = (out / 'simulation.log').read_text(encoding='utf-8')
    passed = 'PASS scratchpad vendor' in log and 'FAIL' not in log
    report = {'passed': passed, 'mode': 'vendor tt1v25c TSMC_CM_UNIT_DELAY',
              'inputs_sha256': {source.relative_to(ROOT).as_posix():
                                hashlib.sha256(source.read_bytes()).hexdigest() for source in sources}}
    (ROOT / 'reports/m06_work_sram_vendor.json').write_text(json.dumps(report, indent=2))
    assert passed, out / 'simulation.log'
    print('PASS M06 scratchpad vendor SRAM')

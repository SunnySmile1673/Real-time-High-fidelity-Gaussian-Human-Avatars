from pathlib import Path
import tkinter,json
r=Path(__file__).resolve().parents[1];t=tkinter.Tcl();files=[r/'0412DGStop_syn_v6_sram.tcl']+list((r/'scripts/dc').glob('*.tcl'))
for p in files:assert t.call('info','complete',p.read_text()),p
# Execute only ordinary Tcl configuration, not simulated DC commands.
t.eval('set env(HOME) /home/test_user');t.call('source',str(r/'scripts/dc/env.tcl'))
assert str(t.getvar('MAX_CORES'))=='1';assert str(t.getvar('ENABLE_CLOCK_GATING'))=='0'
assert str(t.getvar('TOP_PARAMETERS'))==''
assert Path(t.getvar('ENV_SDC')).is_file()
a=(r/'profiles/asic_design.f').read_text().splitlines()
assert len(a)==len(set(a))
for n in a:
 assert (r/n).is_file()
 assert not any(v in n.lower() for v in ['tb_','verification','stub','model'])
(r/'reports_v6/static_checks.json').write_text(json.dumps({'tcl_complete':len(files),'actual_config_execution':True,'production_source_count':len(a),'dc_commands_executed':False,'real_DC':'NOT_RUN'},indent=2))
print('PASS configuration and source checks; NOT DC validation')

from pathlib import Path
import ctypes
def simulator_cwd(p):
 import os
 if os.environ.get('SKEGS_ASCII_ROOT'):
  root=Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]
  return str(Path(os.environ['SKEGS_ASCII_ROOT'])/Path(p).relative_to(root))
 buf=ctypes.create_unicode_buffer(32768)
 if not ctypes.windll.kernel32.GetShortPathNameW(str(p),buf,len(buf)):raise OSError('GetShortPathNameW failed')
 return buf.value

import argparse,copy,datetime,hashlib,json,os,re,shutil,subprocess,sys,tempfile,uuid
import numpy as np
import msvcrt,time
root=Path(__file__).resolve().parents[2]
manifest_path=Path(os.environ.get('SKEGS_RUN_MANIFEST',str(root/'source_manifest.json')))
manifest=json.loads(manifest_path.read_text(encoding='utf-8'))
for section in ['files','baseline_files','parent_files','verification_support_sha256','verification_script_sha256','package_support_sha256']:
 for n,h in manifest.get(section,{}).items():assert hashlib.sha256((root/n).read_bytes()).hexdigest()==h,('changed source',n)
ap=argparse.ArgumentParser();ap.add_argument('--design',choices=['baseline-v3','candidate-v6'],default='candidate-v6');ap.add_argument('--group',required=True,choices=['G0','G1','G2','G3','H0','H1']);ap.add_argument('--baseline',action='store_true');ap.add_argument('--backpressure',type=int,choices=[1,29]);ap.add_argument('--compile-only',action='store_true');ap.add_argument('--profile',default='B0');ap.add_argument('--zeros',action='store_true');ap.add_argument('--legacy3',action='store_true');ap.add_argument('--ordinary',action='store_true');ap.add_argument('--ordinary-policy');ap.add_argument('--ddr-latency',type=int,default=0);ap.add_argument('--cancel-restart',action='store_true');ap.add_argument('--parent-reference',action='store_true');ap.add_argument('--report-only-numeric',action='store_true');ap.add_argument('--chip-only',action='store_true');ap.add_argument('--rtl-path');a=ap.parse_args()
assert not a.cancel_restart or (a.group=='G0' and not a.legacy3 and not a.baseline)
assert a.ddr_latency>=0
assert not(a.parent_reference and a.baseline)
assert not a.report_only_numeric or a.zeros
assert not (a.baseline or a.parent_reference or a.rtl_path), 'Use --design baseline-v3 or candidate-v6; historical source selectors are unsupported'
# A case lease allows several bounded release workers to share only fresh,
# completed runs from this package. Never imports historical DUT captures.
job_key=hashlib.sha256(json.dumps([a.design,a.group,a.profile,a.ordinary_policy,a.backpressure,a.cancel_restart,a.compile_only,manifest['files'],manifest['baseline_files'],manifest['verification_support_sha256'],manifest['verification_script_sha256']],sort_keys=True).encode()).hexdigest()
lease_dir=root/'build/job_leases';lease_dir.mkdir(parents=True,exist_ok=True)
job_lease=(lease_dir/(job_key+'.lock')).open('a+b')
if job_lease.seek(0,2)==0:job_lease.write(b'0');job_lease.flush()
while True:
 try:
  job_lease.seek(0);msvcrt.locking(job_lease.fileno(),msvcrt.LK_NBLCK,1);break
 except OSError:time.sleep(.2)
job_done=lease_dir/(job_key+'.success.json')
if job_done.exists() and os.environ.get('SKEGS_FORCE_NEW_RUN','0')!='1':
 previous=json.loads(job_done.read_text());prior=json.loads((Path(previous['directory'])/'run.json').read_text())
 assert prior['all_requested_steps_passed']
 print('Fresh current-package run already completed:',previous['directory'],flush=True);raise SystemExit(0)
v5_name=__import__('os').environ.get('SKEGS_V5_CONFIG','color1024')
v5_configs={'off':(0,0,6),'cache128':(1,0,6),'color128':(0,0,7),'color256':(0,0,8),'bypass':(0,1,6),'combined128':(1,1,7),'combined256':(1,1,8),'render128':(0,1,7),'render256':(0,1,8),'color512':(0,0,9),'color1024':(0,0,10)}
assert v5_name in v5_configs
v6_gate=0 if a.baseline else 1 if a.parent_reference else int(os.environ.get('SKEGS_V6_GATE','1'));assert v6_gate in [0,1]
assert not a.legacy3 or (a.group=='G0' and not a.zeros)
if not a.zeros and not a.legacy3:a.ordinary=True
assert not a.ordinary or not (a.zeros or a.legacy3)
profiles=json.loads((root/'verification/profiles.json').read_text());assert a.profile in profiles
# Baseline is V3; both unchanged numerical profiles are supported.
case_dir=root/'verification/cases'/a.group;c=json.loads((case_dir/'case.json').read_text(encoding='utf-8'))
assert hashlib.sha256((case_dir/'case.json').read_bytes()).hexdigest()==manifest['case_sha256'][a.group]
for n,h in c['vectors_sha256'].items():assert hashlib.sha256((case_dir/n).read_bytes()).hexdigest()==h,n
c['reference']=str((root/Path(c['reference'])).resolve())
original_case=c
c=copy.deepcopy(c)
# The case's historical 48-bank field describes the old fixture only.
# This patch exercises the production 32-bank RTL with no defparam override.
c['historical_visibility_banks']=c.get('visibility_banks',32)
c['visibility_banks']=32
c['production_default_banks_without_override']=True
if a.ordinary:
 policy_path=root/'verification'/(a.ordinary_policy or ('ordinary_sample_policy_v2_96.json' if (root/'verification/ordinary_sample_policy_v2_96.json').exists() else 'ordinary_sample_policy.json'))
 policy=json.loads(policy_path.read_text(encoding='utf-8'));c=copy.deepcopy(c);ids=policy['groups'][a.group]['pixel_ids'];c['samples']=[]
 with np.load(c['reference']) as z:
  lookup={int(i):v for i,v in zip(z['pixel_ids'],z['rgba_F32'])}
  for idx in ids:
   assert idx in lookup,'Pixel outside fixed384 reference scope'
   c['samples'].append({'pixel_index':idx,'x':idx%1500,'y':idx//1500,'tile':(idx//1500//16)*94+(idx%1500//16),'category':'ordinary','Golden_RGBA':[float(v) for v in lookup[idx]]})

 assert len(c['samples'])==len(set(ids));c['assessment_scope']='ordinary_foreground_interior';c['ordinary_policy_sha256']=hashlib.sha256(policy_path.read_bytes()).hexdigest();c['ordinary_policy_name']=policy_path.name
if a.legacy3:
 c=copy.deepcopy(c);c['samples']=[v for v in c['samples'] if v['category']=='original_G0'];assert len(c['samples'])==3
if a.zeros:
 import copy,numpy as np
 c=copy.deepcopy(c)
 with np.load(c['reference']) as z:
  for i in c['zero_reference_supplement_pixel_ids']:
   c['samples'].append({'pixel_index':i,'x':i%1500,'y':i//1500,'tile':(i//1500//16)*94+(i%1500//16),'category':'zero_reference_supplement','Golden_RGBA':[float(v) for v in np.r_[z['rgb_raw'][i//1500,i%1500],z['alpha'][i//1500,i%1500]]]})
rtl=root/'verification/baseline_v3' if a.design=='baseline-v3' else root
selected_files=manifest['files'] if a.design=='candidate-v6' else {n.removeprefix('verification/baseline_v3/'):h for n,h in manifest['baseline_files'].items()}
for n,h in selected_files.items():assert hashlib.sha256((rtl/n).read_bytes()).hexdigest()==h,('selected design changed',n)
out=Path(os.environ.get('SKEGS_RUN_OUTPUT',str(root/'build')))/'cases'/('baseline' if a.baseline else 'candidate_'+a.profile)/a.group/(('normal' if not a.backpressure else 'bp'+str(a.backpressure))+('_zeros' if a.zeros else '_legacy3' if a.legacy3 else '_'+policy.get('tag','ordinary') if a.ordinary else ''))/(datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%SZ')+'_'+uuid.uuid4().hex[:8]);out.mkdir(parents=True)
t=Path(tempfile.mkdtemp(dir=str(Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]/'build'),prefix='skegs_v5_sram_'))
for sub in [f'M{i:02d}' for i in range(1,11)]+['top']+(['SRAM'] if a.design=='candidate-v6' else []):shutil.copytree(rtl/sub,t/'rtl'/sub)
shutil.copy2(root/'verification/tb_cases.v',t/'tb_full_chain.v')
shutil.copy2(root/'verification/tb_cases.v',t/'tb_full_chain.v')
tb_path=t/'tb_full_chain.v';tb=tb_path.read_text()
assert 'defparam dut.u10.regions.READY_BANKS' not in tb
assert 'PRODUCTION_READY_BANKS=32 NO_OVERRIDE' in tb
for p in (root/'verification').glob('*.vh'):shutil.copy2(p,t/p.name)
for n in c['vectors_sha256']:shutil.copy2(case_dir/n,t/n)
if a.zeros or a.legacy3 or a.ordinary:
 (t/'sample_ids.hex').write_text(''.join(f"{v['pixel_index']:08x}\n" for v in c['samples']))
 (t/'sample_refs.hex').write_text(''.join(f"{int.from_bytes(np.array(v['Golden_RGBA'],dtype='<f4').tobytes(),'little'):032x}\n" for v in c['samples']))
executed_case=out/'executed_case.json';executed_case.write_text(json.dumps(c,ensure_ascii=False,indent=2),encoding='utf-8')
if c['kind']=='PRED':
 p=t/'tb_full_chain.v';tb=p.read_text();tb=tb.replace('memory[0:762351]',f"memory[0:{(c['physical_bytes']+63)//64-1}]")
 start=tb.index('function integer physical;');end=tb.index('end endfunction',start)+len('end endfunction')
 fn='function integer physical;input[63:0]addr;begin physical=-1;\n'
 for sg in c['segments']:fn+=f"if(addr>=64'h{sg['base']:x}&&addr<64'h{sg['base']+sg['size']:x})physical={sg['physical']}+addr-64'h{sg['base']:x};\n"
 fn+='end endfunction';tb=tb[:start]+fn+tb[end:];p.write_text(tb)

if a.cancel_restart:
 # Reserve 256 external DDR bytes for a HOST-uploaded epoch-1 M06D copy.
 # This fixture extension is disabled for all normal/performance/BP cases.
 p=t/'tb_full_chain.v';tb=p.read_text(encoding='utf-8')
 assert tb.count('memory[0:762351]')==1 and c['kind']=='FULL'
 tb=tb.replace('memory[0:762351]','memory[0:762355]')
 tb=tb.replace('end endfunction',"if(addr>=64'hc000800&&addr<64'hc000900)physical=48790528+addr-64'hc000800;\nend endfunction",1)
 p.write_text(tb,encoding='utf-8')
tiles=[] if a.legacy3 else sorted(set(v['tile'] for v in c['samples']));tile_bits=sum(v<<(16*i) for i,v in enumerate(tiles));assert len(tiles)<=32
(t/'case_config.vh').write_text(f"`define V2_SAMPLE_COUNT {len(c['samples'])}\n`define V2_CASE_LOCAL {c['local']}\n`define V2_CASE_TASK {c.get('task',1)}\n`define V2_CONTROL_COUNT {c['controls']}\n`define V2_FRAME_COUNT {len(c.get('frames',[0]))}\n`define V2_READY_BANKS {c.get('visibility_banks',32)}\n`define V2_IMAGE_BASE 64'h{(0x2a000000 if c['kind']=='PRED' else 0xa000000):x}\n`define V2_SCREEN_BASE 64'h{(0x26000000 if c['kind']=='PRED' else 0x6000000):x}\n`define V2_TILE_COUNT {len(tiles)}\n`define V2_TILE_IDS 512'h{tile_bits:0128x}\n")
if c['kind']!='PRED':(t/'frame_bases.hex').write_text('0000000000010000\n')
if a.backpressure:
 p=t/'tb_external_backpressure.vh';p.write_text(p.read_text().replace("32'd1",f"32'd{a.backpressure}"))
defines=(['TEST_EXTERNAL_BACKPRESSURE'] if a.backpressure else [])+['V2_PROFILE_ENABLED','V3_POOL_ENABLED']+[str(k)+'='+str(v) for k,v in profiles[a.profile].items()]
if a.design=='candidate-v6':defines.append('SKEGS_V5_COMPACT_PARAM_TAG')
defines+=['V7_SIM_STATS','V3_DDR_LATENCY='+str(a.ddr_latency)]+(['TEST_CANCEL_RESTART'] if a.cancel_restart else [])
defs=['+define+'+d for d in defines]
v5_pc,v5_bp,v5_cb=v5_configs[v5_name]
defines+=['V5_PARAM_CACHE_EN='+str(v5_pc),'V5_LOW_ALPHA_BYPASS_EN='+str(v5_bp),'V5_COLOR_BITS='+str(v5_cb),'V5_SUBTILE_GATE_EN='+str(v6_gate)]
if v6_gate:defines+=['V6_GATE_ON']
if a.parent_reference:defines+=['V7_RAW_PARENT_REFERENCE']
v7_name=os.environ.get('SKEGS_V7_CONFIG','T0')
v7_configs=json.loads((root/'verification/v7_configs.json').read_text())
assert v7_name in v7_configs
v7=v7_configs['E0' if a.parent_reference else v7_name]
assert v7_name=='T3_Q500','This frozen v3/v4 release uses T3_Q500'
for k in ['RGB_SPECIAL','TOKEN_CE','COMPACT_CACHE','OWNER_REUSE','GATE_Q16','COMMIT_STOP']:defines+=['V7_'+k+'='+str(v7[k])]
defines+=["V7_T_STOP=32'h"+v7['T_STOP_HEX']]

defines+=['SKEGS_SRAM_BEHAVIORAL'] if a.design=='candidate-v6' else []
defs=['+define+'+d for d in defines]
design_names=(root/'profiles/rtl_design.f').read_text().splitlines() if a.design=='candidate-v6' else [n.removeprefix('verification/baseline_v3/') for n in manifest['baseline_files']]
src=['rtl/'+n for n in design_names]+(['rtl/SRAM/verification/skegs_sram_model.v'] if a.design=='candidate-v6' else [])+['tb_full_chain.v']
inc=['.']+[f'rtl/M{i:02d}' for i in range(1,11)]
cmds=[[shutil.which(os.environ.get('IVERILOG', 'iverilog')),'-g2001','-s','tb_full_chain','-o','full.vvp']+['-D'+d for d in defines]+sum([['-I',p] for p in inc],[])+src,
 [shutil.which(os.environ.get('VLIB', 'vlib')),'work'],[shutil.which(os.environ.get('VLOG', 'vlog')),'-vlog01compat']+defs+['+incdir+'+p for p in inc]+src]
if not a.compile_only:cmds.append([shutil.which(os.environ.get('VSIM', 'vsim')),'-c','work.tb_full_chain','-do','run -all; quit -f'])
tb=t/'tb_full_chain.v';body=tb.read_text()
if (root/'verification/tb_v6_probe.vh').exists():body=body.replace('endmodule','`include \"tb_v6_probe.vh\"\nendmodule').replace('diag_finish;','v6_dump;diag_finish;')

lines=['$display("V5_COUNTERS param_hit=%0d param_miss=%0d color_hit=%0d color_miss=%0d",dut.u05.v5_param_hits,dut.u05.v5_param_misses,dut.u09.v5_color_hits,dut.u09.v5_color_misses);']
if 'v5_param_hits' not in (rtl/'M05/m05_array.v').read_text():lines=[]
if 'v5_color_hits' not in (rtl/'M09/m09_raster.v').read_text():lines=[x.replace('dut.u09.v5_color_hits','0').replace('dut.u09.v5_color_misses','0') for x in lines]
if 'v5_bypass_retired' in (rtl/'M09/m09_lane.v').read_text():
 lines += [f'$display("V5_LANE {i} bypass=%0d normal=%0d discard=%0d",dut.u09.lanes[{i}].lane.v5_bypass_retired,dut.u09.lanes[{i}].lane.v5_normal_retired,dut.u09.lanes[{i}].lane.v5_discarded);' for i in range(48)]
if os.environ.get('SKEGS_V7_ACTIVITY','0')=='1':body=body.replace('endmodule','`include "tb_v7_power.vh"\nendmodule').replace('v6_dump;diag_finish;','v7_power_dump;v6_dump;diag_finish;')
if a.design=='candidate-v6':
 mapping=json.loads((root/'sram_mapping.json').read_text())
 for item in mapping['interface_elaborated_instances']:
  path=item['hierarchy'].replace('skegs_top.','dut.').replace('.macro128.mem','.mem').replace('.macro512.mem','.mem')
  lines.append(f'$display("SRAM_COVER {path} reads=%0d writes=%0d collisions=%0d",{path}.reads,{path}.writes,{path}.collisions);')
body=body.replace('$display("PASS CASE_CHAIN','\n'.join(lines)+'\n$display("PASS CASE_CHAIN');tb.write_text(body)
files={p.relative_to(t).as_posix():hashlib.sha256(p.read_bytes()).hexdigest() for p in t.rglob('*') if p.is_file()}
snapshot={'staging_source_manifest_sha256':hashlib.sha256(manifest_path.read_bytes()).hexdigest(),'defines':defines,'sample_Tile_window':tiles,'files':files,'source_scope':a.design,'selected_design_sha256':selected_files,'case_sha256':hashlib.sha256((case_dir/'case.json').read_bytes()).hexdigest()}
(out/'executed_manifest.json').write_text(json.dumps(snapshot,indent=2))
shutil.copy2(t/'tb_full_chain.v',out/'executed_tb.v')
support=out/'execution_support';support.mkdir()
for p in list(t.glob('*.vh'))+[t/n for n in ['sample_ids.hex','sample_refs.hex','frame_bases.hex']]:
 if p.exists():shutil.copy2(p,support/p.name)
record={'design':a.design,'group':a.group,'baseline':a.baseline,'backpressure_seed':a.backpressure,'ddr_latency':a.ddr_latency,'cancel_restart':a.cancel_restart,'profile':a.profile,'legacy_original_three':a.legacy3,'temporary_workspace':str(t),'compilation_passed':False,'functional_passed':None,'numerical_sample_gate_passed':None,'results':[]}
record['v5_config']=v5_name
record['v6_gate']=v6_gate
record['chip_only']=a.chip_only
record['selected_design_sha256']=selected_files
record.update(v7_config=v7_name,v7_defines=v7,ordinary_policy=a.ordinary_policy if a.ordinary else None)
record.update(supplemental=a.zeros,parent_reference=a.parent_reference,primary_acceptance=not a.zeros,report_only_numeric=a.report_only_numeric)
(out/'run.json').write_text(json.dumps(record,indent=2))
# Serialize compiler expansion while permitting independent ModelSim runs.
# Large reference arrays are released above before starting native tools.
compile_dir=root/'build/compile_slots';compile_dir.mkdir(parents=True,exist_ok=True)
compile_lease=(compile_dir/'slot0.lock').open('a+b')
if compile_lease.seek(0,2)==0:compile_lease.write(b'0');compile_lease.flush()
while True:
 try:
  compile_lease.seek(0);msvcrt.locking(compile_lease.fileno(),msvcrt.LK_NBLCK,1);break
 except OSError:time.sleep(.2)
def release_compile_lease():
 global compile_lease
 if compile_lease is not None:
  compile_lease.seek(0);msvcrt.locking(compile_lease.fileno(),msvcrt.LK_UNLCK,1);compile_lease.close();compile_lease=None
for i,cmd in enumerate(cmds):
 if i==3:release_compile_lease()
 with (out/f'step_{i}.log').open('wb') as log:r=subprocess.run(cmd,cwd=simulator_cwd(t),stdout=log,stderr=subprocess.STDOUT)
 text=(out/f'step_{i}.log').read_text(errors='replace');ok=r.returncode==0 and '** Error:' not in text and '** Fatal:' not in text
 if i==3:ok=ok and 'PASS CASE_CHAIN real10 confirmed all configured outputs' in text and re.search(r'(?m)^(?:# )?(?:FAIL|ERROR)\b',text) is None
 record['results'].append({'command':cmd,'passed':ok,'exit_code':r.returncode});(out/'run.json').write_text(json.dumps(record,indent=2));print(i,ok,flush=True)
 if not ok:break
release_compile_lease()
record['compilation_passed']=len(record['results'])>=3 and all(x['passed'] for x in record['results'][:3])
if not a.compile_only:record['functional_passed']=len(record['results'])==4 and record['results'][3]['passed']
if a.cancel_restart and record['functional_passed']:
 record['functional_passed']='RESTART_NEW_EPOCH_INPUT_SUBMITTED epoch=1' in (out/'step_3.log').read_text(errors='replace')
for name in ['actual_adapter_gate.txt','actual_samples.txt','performance.txt','actual_screen.hex','actual_kernel.hex','actual_world.hex','actual_selected_sorted_keys.txt','actual_kernel_operands.txt','actual_sample_contributions.txt','precision_counters.txt','architecture_counters.txt','v6_gate_trace.txt','v6_gate_counts.txt','v7_activity.txt']:
 if (t/name).exists():shutil.copy2(str(t/name), chr(92)*2+'?'+chr(92)+str((out/name).resolve()))
if record['functional_passed']:
 cmd=[sys.executable,str(root/'verification/scripts/compare_cases.py'),'--case',str(executed_case.resolve()),'--capture',str((out/'actual_samples.txt').resolve())]
 with (out/'compare.log').open('wb') as log:r=subprocess.run(cmd,stdout=log,stderr=subprocess.STDOUT)
 record['numerical_sample_gate_passed']=r.returncode==0
record['all_requested_steps_passed']=record['compilation_passed'] and (a.compile_only or (record['functional_passed'] and record['numerical_sample_gate_passed']))
(out/'run.json').write_text(json.dumps(record,indent=2));print('Results:',out,flush=True)
if record['all_requested_steps_passed']:job_done.write_text(json.dumps({'directory':str(out),'job_key':job_key},indent=2))
raise SystemExit(0 if record['all_requested_steps_passed'] or (a.report_only_numeric and record['compilation_passed'] and record['functional_passed']) else 1)


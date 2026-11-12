from pathlib import Path
import hashlib,json,zipfile,shutil,tkinter,time
r=Path(__file__).resolve().parents[1]
assert (r/'reports_v6/VALIDATION.md').exists(),'Summarize completed current-source tests first'
allowed_scripts={'compile_local.py','run_goldentest.py','compare_original_v6.py','compare_latency_v6.py','audit_storage_v5.py','audit_m06_v6.py','check_asic_manifest.py','static_checks_v6.py','verify_v5_v6.py','summarize_v6.py','package_v6.py','refresh_manifest_v6.py','reproduce_m06_v6.py','verify_v6.py','compare_outputs_v5_v6.py'}
allowed_dc={'run_synth.tcl','env.tcl','io_constraints.tcl','expected_macros.tcl','check_macros.tcl','run_v6.csh','submit_v6.csh'}
def included(p):
 n=p.relative_to(r);parts=n.parts
 if '__pycache__' in parts or p.suffix in ['.pyc','.wlf']:return False
 if len(parts)==1:return p.name in ['README.md','DC_README.md','CHANGELOG.md','0412DGStop_syn_v6_sram.tcl','source_manifest.json','sram_mapping.json','SHA256SUMS']
 if parts[0]=='scripts':return (len(parts)==2 and p.name in allowed_scripts) or (len(parts)==3 and parts[1]=='dc' and p.name in allowed_dc)
 if parts[0]=='reports_v6':return not p.name.startswith('parallel_')
 return parts[0] in [f'M{i:02d}' for i in range(1,11)]+['top','IP','SRAM','profiles','verification','model_inputs','reports']
# Copy concise actual tool evidence; omit simulator binaries/work libraries/caches.
for folder in ['m04_selector','compile/asic-interface','sram_tests','m06_work_sram','m07_tests']:
 src=r/'build'/folder;dst=r/'reports_v6/tools'/folder;dst.mkdir(parents=True,exist_ok=True)
 for p in src.rglob('*'):
  if p.is_file() and p.suffix in ['.log','.json']:
   target=dst/p.relative_to(src);target.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(p,target)
before=json.loads((r/'reports_v6/v5_before.json').read_text())
immutable={n:h for n,h in before.items() if n.startswith(('verification/cases/','verification/reference/','model_inputs/'))}
for n,h in immutable.items():assert hashlib.sha256((r/n).read_bytes()).hexdigest()==h,n
(r/'reports/immutable_inputs_sha256.json').write_text(json.dumps(immutable,indent=2))
# Normalize script line endings, not vendor/RTL numerical contents.
for p in r.rglob('*'):
 if p.is_file() and included(p) and p.suffix in ['.py','.tcl','.csh','.sh','.do','.f']:
  data=p.read_bytes();p.write_bytes(data.replace(b'\r\n',b'\n'))
m=json.loads((r/'source_manifest.json').read_text())
for section in ['files','baseline_files','verification_support_sha256','verification_script_sha256']:
 for n in m.get(section,{}):assert (r/n).exists();m[section][n]=hashlib.sha256((r/n).read_bytes()).hexdigest()
m['package_support_sha256']={p.relative_to(r).as_posix():hashlib.sha256(p.read_bytes()).hexdigest() for p in r.rglob('*') if p.is_file() and included(p) and p.relative_to(r).parts[0] in ['scripts','profiles']}
(r/'source_manifest.json').write_text(json.dumps(m,indent=2),newline='\n')
delivery=r.parent/'SkeGS_RTL_final_v6_DC_READY.zip'
archive=r/'build/SkeGS_RTL_final_v6_DC_READY.next.zip'
def build():
 files=sorted(p for p in r.rglob('*') if p.is_file() and included(p) and p.name!='SHA256SUMS')
 sums=''.join(hashlib.sha256(p.read_bytes()).hexdigest()+'  '+p.relative_to(r).as_posix()+'\n' for p in files)
 (r/'SHA256SUMS').write_text(sums,encoding='utf-8',newline='\n')
 with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED,compresslevel=6) as z:
  for p in files+[r/'SHA256SUMS']:z.write(p,r.name+'/'+p.relative_to(r).as_posix())
 return files
files=build()
# Real extraction and checksum comparison, confined to v6 build.
dest=r/'build'/('package_check_'+str(time.time_ns()));dest.mkdir(parents=True)
with zipfile.ZipFile(archive) as z:
 assert z.testzip() is None
 assert all(n.startswith(r.name+'/') and '..' not in Path(n).parts for n in z.namelist())
 z.extractall(dest)
q=dest/r.name
for line in (q/'SHA256SUMS').read_text().splitlines():
 h,n=line.split('  ',1);assert hashlib.sha256((q/n).read_bytes()).hexdigest()==h,n
for n in (q/'profiles/asic_design.f').read_text().splitlines():
 assert (q/n).is_file();assert not any(t in n.lower() for t in ['verification','stub','tb_','model'])
t=tkinter.Tcl();t.eval('set env(HOME) /home/test_user');t.call('source',str(q/'scripts/dc/env.tcl'))
assert Path(t.getvar('ENV_SDC')).is_file()
for p in q.rglob('*'):
 if p.suffix in ['.py','.tcl','.csh','.sh','.do','.f'] and p.is_file():assert b'\r\n' not in p.read_bytes(),p
report={'zip_roundtrip':True,'checksum_match':True,'single_root':r.name,'source_paths_present':True,'no_simulation_models_in_synthesis':True,'script_LF':True,'extracted_config_executed':True,'commercial_DC_executed':False,'file_count':len(files)+1}
(r/'reports_v6/package_check.json').write_text(json.dumps(report,indent=2));files=build()
with zipfile.ZipFile(archive) as z:
 assert z.testzip() is None
 for p in files+[r/'SHA256SUMS']:assert z.read(r.name+'/'+p.relative_to(r).as_posix())==p.read_bytes()
# Publish only after full CRC, extraction and payload checks.
archive.replace(delivery)
archive=delivery
(archive.with_suffix('.zip.sha256')).write_text(hashlib.sha256(archive.read_bytes()).hexdigest()+'  '+archive.name+'\n')
print(archive,archive.stat().st_size,'bytes; verified')

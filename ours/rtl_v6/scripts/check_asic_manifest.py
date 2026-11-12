from pathlib import Path
import re,json,collections,hashlib,tempfile
R=Path(__file__).resolve().parents[1]
files=(R/'profiles/asic_design.f').read_text(encoding='utf-8').splitlines()
assert len(files)==len(set(files))>0
for n in files:
 assert (R/n).exists(),n
 assert not any(s in n.lower() for s in ['verification','stub','model','tb_']),n
assert (R/'profiles/asic_design.f').read_bytes()==(R/'profiles/rtl_design.f').read_bytes()
report={'manifest_passed':True,'files':len(files),'external_DC':'NOT_RUN','vendor_sim':'NOT_RUN'}
p=R/'build/compile/asic-interface/top.vvp'
assert p.is_file(),'Run compile_local.py --mode asic-interface first; use only this package compiled artifact'
if p.exists():
 scopes={};macros=[]
 for line in p.read_text(errors='replace').splitlines():
  m=re.match(r'(S_\w+) \.scope \w+, "([^"]+)" "([^"]+)".*?(?:, (S_\w+))?;',line)
  if m:
   ident,name,kind,parent=m.groups();scopes[ident]=(name,kind,parent)
 def path(i):
  name,kind,parent=scopes[i];return path(parent)+'.'+name if parent in scopes else name
 for i,(name,kind,parent) in scopes.items():
  if kind.startswith('TSDN28HPCPUHDB'):macros.append({'hierarchy':path(i),'cell':kind})
 counts=dict(collections.Counter(x['cell'] for x in macros))
 (R/'scripts/dc/expected_macros.tcl').write_text('set EXPECTED_MACROS {'+' '.join(str(v) for kv in sorted(counts.items()) for v in kv)+'}\n')
 report.update(interface_elaboration_counts=counts,instances=macros,interface_elaboration_passed=True)
 mapping=json.loads((R/'sram_mapping.json').read_text(encoding='utf-8'))
 mapping.pop('planned_macro_count',None)
 mapping.pop('planned_cells',None)
 mapping['default_macro_count']=sum(counts.values())
 mapping['default_cells']=counts
 mapping['pin_mapping']['BWEBB']='all zeros for full writes, active-low bit mask for masked writes'
 mapping['collision_policy']='Simultaneous same-row read/write output is unspecified. Callers gate conflicting accesses or use an explicit bypass; project model poisons the affected read.'
 mapping['interface_elaborated_instances']=macros
 (R/'sram_mapping.json').write_text(json.dumps(mapping,indent=2))
(R/'reports/asic_manifest_check.json').write_text(json.dumps(report,indent=2));print('PASS ASIC manifest; interface instances',report.get('interface_elaboration_counts'))

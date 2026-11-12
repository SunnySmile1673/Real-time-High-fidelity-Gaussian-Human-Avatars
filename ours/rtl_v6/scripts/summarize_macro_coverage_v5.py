from pathlib import Path
import json,re,collections
R=Path(__file__).resolve().parents[1];m=json.loads((R/'source_manifest.json').read_text());rows=[];seen=collections.defaultdict(set);totals=collections.Counter()
for p in (R/'build/candidate-v5').rglob('run.json'):
 x=json.loads(p.read_text())
 if x['selected_design_sha256']!=m['files'] or not x.get('functional_passed'):continue
 tally=collections.defaultdict(collections.Counter)
 for l in (p.parent/'step_3.log').read_text(errors='replace').splitlines():
  q=re.search(r'SRAM_COVER (\S+) reads=(\d+) writes=(\d+) collisions=(\d+)',l)
  if not q:continue
  name,rd,wr,c=q.groups();rd,wr,c=map(int,(rd,wr,c))
  wrapper=name.rsplit('.banks[',1)[0]
  cat=re.sub(r'\[\d+\]','[*]',wrapper)
  cat=re.sub(r'\.rf_bank_\d+$','.rf_bank_*',cat)
  tally[cat].update({'macros_reported':1,'reads':rd,'writes':wr,'collisions':c});totals[cat]+=c
  if rd or wr:seen[cat].add(name)
 rows.append({'group':x['group'],'ordinary_policy':x.get('ordinary_policy'),'bp':x.get('backpressure_seed'),'cancel':x.get('cancel_restart'),'macro_io':dict(tally),'capture_directory':str(p.parent)})
report={'scope':'new final-source ModelSim full-chain behavioral macro counters; not DC','completed_cases':len(rows),'unique_exercised_macros':{k:len(v) for k,v in seen.items()},'collisions_by_storage':dict(totals),'cases':rows}
(R/'reports/golden_macro_coverage_v5.json').write_text(json.dumps(report,indent=2));print('Fresh cases',len(rows),'exercised macros',report['unique_exercised_macros'],'collisions',report['collisions_by_storage'])

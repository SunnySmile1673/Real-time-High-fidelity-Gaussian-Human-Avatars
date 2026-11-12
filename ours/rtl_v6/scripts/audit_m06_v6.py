from pathlib import Path
import json,re
r=Path(__file__).resolve().parents[1];p=r/'M06/scripts/generate_banked_register_file.py'
ns={'__file__':str(p)};exec(compile(p.read_text().split('colors = {}')[0],str(p),'exec'),ns)
banks=json.loads((r/'M06/scripts/banked_rf_map.json').read_text());loc={int(w):(int(b),row) for b,words in banks.items() for row,w in enumerate(words)}
assert set(loc)==set(range(480));checks=0
for a,others in enumerate(ns['neighbors']):
 for b in others:assert loc[a][0]!=loc[b][0];checks+=1
rtl=(r/'M06/m06_banked_register_file.vh').read_text()
for b,words in banks.items():
 assert f'.DEPTH({len(words)})' in rtl
 for w in words:assert f'assign r[{w}]=bank_output[{int(b)*32}+:32];' in rtl
result={'banks_per_cluster':len(banks),'cluster_count':4,'useful_bits':480*32*4,'physical_bits':len(banks)*8192*4,'utilization':480*32/(len(banks)*8192),'directed_conflict_edges_checked':checks,'instructions':len(ns['operations']),'bank_depths':{k:len(v) for k,v in banks.items()},'passed':True,'scope':'static fixed schedule distinct-word read/write conflict check; no new bank layout introduced'}
(r/'reports_v6/m06_bank_audit.json').write_text(json.dumps(result,indent=2));print(result)

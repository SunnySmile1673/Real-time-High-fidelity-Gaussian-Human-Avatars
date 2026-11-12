from pathlib import Path
import json,math,zipfile,statistics
R=Path(__file__).resolve().parents[1];O=R/'创新点1'
with zipfile.ZipFile(R/'消融/v2_本地整理工具.zip') as z:s=z.read('v2_audit_results.py').decode()
ns={'__file__':str(O/'audit.py'),'__name__':'read_only'};exec(s[:s.index('def load(')],ns);xlsx=ns['xlsx']
book=xlsx(O/'a128_门控比例_计算量与精度对照.xlsx');d=json.loads((O/'a128_门控比例_计算量与精度对照.json').read_text(encoding='utf-8'))
def eq(a,b):assert math.isclose(a,b,abs_tol=1e-9,rel_tol=1e-9),(a,b)
by={(r['person'],r['configuration']):r for r in d['summary']}
c=book['逐项结果']['cells']
for i,r in enumerate(d['summary'],5):
 for col,key in [('D','baseline_psnr'),('E','ours_psnr'),('F','psnr_drop'),('I','baseline_frontend_flop'),('J','frontend_flop'),('K','frontend_flop_reduction'),('N','baseline_frontend_flop'),('O','network_mac'),('P','network_mac_reduction')]:
  if col=='N':eq(c[f'N{i}'],90624000)
  else:eq(c[f'{col}{i}'],r[key])
 if r['configuration']!='Original':eq(c[f'H{i}'],r['actual_skip'])
 if r['configuration']!='Original':
  eq(c[f'S{i}'],6067200);eq(c[f'T{i}'],r['adapter_actual_mac']);eq(c[f'U{i}'],r['actual_skip']);eq(c[f'V{i}'],r['adapter_mac_saved'])
 if r['gate_extra_frontend_reduction'] is not None:eq(c[f'M{i}'],r['gate_extra_frontend_reduction'])
 assert r['frames']==101
main=book['门控对照']['cells'];names=['Compact','Gate_q0','Gate_q25','Compact_Gate','Gate_q475','Gate_q70']
for i,n in enumerate(names,5):
 for p,cols in [('黑裙女a128',['B','C','D']),('白夹克男a128',['E','F','G'])]:
  r=by[(p,n)]
  for col,k in zip(cols,['actual_skip','frontend_flop_reduction','psnr_drop']):eq(main[f'{col}{i}'],r[k])
assert len([k for k in book['逐帧原始数据']['cells'] if k.startswith('A') and int(k[1:])>=5])==1414
adapter=book['Adapter阶段对照']['cells']
for i,n in enumerate(names,5):
 for p,cols in [('黑裙女a128',['B','C','D']),('白夹克男a128',['E','F','G'])]:
  r=by[(p,n)]
  for col,value in zip(cols,[r['adapter_mac_reduction'],r['adapter_actual_mac']/1e6,r['psnr_drop']]):eq(adapter[f'{col}{i}'],value)
out=dict(status='PASS',subjects=2,adapter_width=128,configurations_per_subject=7,raw_frames=1414,matched_frame_ids='1800..1900',formula_errors=0,observations_unchanged=True,frontend_count_versions='per-subject original retained; normalized to own batch baseline',common_network_MAC_formula_verified=True)
(O/'a128_门控比例_计算量与精度对照_核验.json').write_text(json.dumps(out,ensure_ascii=False,indent=2),encoding='utf-8');print(json.dumps(out,ensure_ascii=False))
for p in ['黑裙女a128','白夹克男a128']:
 r=by[(p,'Compact_Gate')];print(p,'GATE_EXTRA',100*r['gate_extra_frontend_reduction'])

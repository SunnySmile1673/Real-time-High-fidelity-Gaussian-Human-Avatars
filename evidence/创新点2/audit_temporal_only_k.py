from pathlib import Path
import json,math,statistics,zipfile,hashlib
R=Path(__file__).resolve().parents[1];O=R/'创新点2';KS=[1,2,4,6,8,10]
with zipfile.ZipFile(R/'消融/v2_本地整理工具.zip') as z:s=z.read('v2_audit_results.py').decode()
ns={'__file__':str(O/'audit.py'),'__name__':'read_only'};exec(s[:s.index('def load(')],ns);xlsx=ns['xlsx']
def eq(a,b,tol=1e-9):assert math.isclose(float(a),float(b),abs_tol=tol,rel_tol=tol),(a,b)
summary=json.loads((O/'仅创新点2_K扫描_汇总.json').read_text(encoding='utf-8'))['summary'];source_hashes=None;baseline_hashes=None
quality_count=stable_count=0;k4_comparison=[]
for r in summary:
 d=json.loads((O/f'仅创新点2_{r["person"]}_K{r["K"]}.json').read_text(encoding='utf-8'));k=r['K']
 assert d['K'] in KS and d['network']=='original' and d['original_network_parameters']==91017000
 assert not any(d[x] for x in ['innovation1_enabled','student_loaded','adapters_enabled','gate_enabled'])
 assert d['gaussians']==20000 and d['iteration']==120000 and d['max_xyz_counter_vs_aligned_m']<=1e-4
 algorithm_hashes={p:h for p,h in d['source_sha256'].items() if p!='run_temporal_only_sweep.py'}
 if source_hashes is None:source_hashes=algorithm_hashes;baseline_hashes=d['baseline_source_sha256']
 assert algorithm_hashes==source_hashes and d['baseline_source_sha256']==baseline_hashes
 assert d['continuous_calls']['full_frontend']==1000//k+1
 assert [x['frame_id'] for x in d['stability']]==list(range(900,1901)) and all(x['finite'] and x['gaussians']==20000 and x['lookahead']<=d['lookahead_limit'] for x in d['stability'])
 for split,ids in [('validation',list(range(1400,1437))),('test',list(range(1800,1901)))]:
  q=[x for x in d['quality'] if x['split']==split];assert [x['frame_id'] for x in q]==ids
  assert sum(x['full_frontend_calls'] for x in q)==(len(ids)-1)//k+1
  for x in q:eq(x['psnr'],-10*math.log10(x['mse']));assert x['finite'] and x['gaussians']==20000
 test=[x for x in d['quality'] if x['split']=='test'];eq(r['psnr'],statistics.mean(x['psnr'] for x in test));eq(r['flop'],statistics.mean(x['flop_equivalents'] for x in test))
 if k>1:assert d['bank_fit_frames']==[0,1399] and d['bank_fit_K']==k and d['bank_file_sha256']
 if k==4:
  prior=O/('黑裙女a128_Temporal_only.json' if r['person']=='black_skirt' else 'v2_white_jacket_Temporal_only.json')
  old=json.loads(prior.read_text(encoding='utf-8'));oldpsnr=statistics.mean(x['psnr'] for x in old['quality'] if x['split']=='test')
  k4_comparison.append(dict(subject=r['person'],previous_psnr=oldpsnr,current_psnr=r['psnr'],delta_db=r['psnr']-oldpsnr))
 quality_count+=len(d['quality']);stable_count+=len(d['stability'])
assert len(summary)==12 and quality_count==1656 and stable_count==12012
historical=json.loads((R/'消融/RGB_baseline_全部原始数据.json').read_text(encoding='utf-8'))['measurements']['native_black']['source_sha256']
assert baseline_hashes==historical,'Official baseline sources changed'
book=xlsx(O/'仅创新点2_K扫描_两人物对照.xlsx');cells=book['K扫描对照']['cells'];rows=book['逐项结果']['cells']
for i,r in enumerate(summary,5):
 for c,key in [('D','flop'),('F','psnr'),('I','mac'),('J','full_calls'),('K','bone_calls'),('M','lookahead'),('N','stability_frames')]:eq(rows[f'{c}{i}'],r[key])
 eq(rows[f'E{i}'],r['flop']/1e6);base=next(v for v in summary if v['person']==r['person'] and v['K']==1);eq(rows[f'H{i}'],base['psnr']-r['psnr'])
for row,k in enumerate(KS,5):
 for person,cols in [('black_skirt',['C','D']),('white_jacket',['E','F'])]:
  v=next(r for r in summary if r['person']==person and r['K']==k);eq(cells[f'{cols[0]}{row}'],v['flop']/1e6);eq(cells[f'{cols[1]}{row}'],v['psnr'])
result=dict(status='PASS',subjects=2,K_values=KS,configurations=12,quality_frames=quality_count,continuous_stability_frames=stable_count,original_network_parameters=91017000,innovation1_enabled=False,source_unchanged_during_sweep=True,baseline_sources_unchanged=True,per_K_banks_fitted_on_0_1399=True,formula_errors=0,prior_K4_quality_comparison=k4_comparison,server_temporary_cleanup='pending')
(O/'仅创新点2_K扫描_核验.json').write_text(json.dumps(result,ensure_ascii=False,indent=2),encoding='utf-8');print(json.dumps(result,ensure_ascii=False))

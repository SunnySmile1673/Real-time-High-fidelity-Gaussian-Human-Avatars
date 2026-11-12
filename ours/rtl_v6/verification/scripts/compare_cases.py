from pathlib import Path
import argparse,hashlib,json,math,struct
import numpy as np
ap=argparse.ArgumentParser();ap.add_argument('--case',type=Path,required=True);ap.add_argument('--capture',type=Path,required=True);a=ap.parse_args()
c=json.loads(a.case.read_text(encoding='utf-8'));ref=Path(c['reference']);assert hashlib.sha256(ref.read_bytes()).hexdigest()==c['reference_sha256']
expected={s['pixel_index']:s for s in c['samples']};seen=set();rows=[]
with np.load(ref) as z:
 lookup={int(i):v for i,v in zip(z['pixel_ids'],z['rgba_F32'])}
 for line in a.capture.read_text().splitlines():
  i,d,g=line.split();i=int(i);assert i in expected and i not in seen;seen.add(i)
  actual=struct.unpack('<4e',int(d,16).to_bytes(8,'little'))
  original=np.asarray(lookup[i],dtype='<f4')
  assert int(g,16).to_bytes(16,'little')==original.tobytes();assert all(math.isfinite(v) for v in actual)
  ae=[abs(x-float(y)) for x,y in zip(actual,original)];re=[ae[k]/abs(float(y)) if y!=0 else None for k,y in enumerate(original)]
  rows.append({'pixel_index':i,'x':i%1500,'y':i//1500,'category':expected[i]['category'],'DUT_RGBA':actual,'Golden_RGBA':[float(v) for v in original],'absolute_error_RGBA':ae,'relative_error_RGBA':re})
assert seen==set(expected)
def nr(v,q):return sorted(v)[max(0,math.ceil(q*len(v))-1)] if v else None
def statistics(rows):
 stats={}
 for k,n in enumerate(['R','G','B','Alpha']):
  ae=[v['absolute_error_RGBA'][k] for v in rows];re=[v['relative_error_RGBA'][k] for v in rows if v['relative_error_RGBA'][k] is not None]
  stats[n]={'mean_absolute_error':sum(ae)/len(ae),'max_absolute_error':max(ae),'mean_relative_error':sum(re)/len(re) if re else None,'P80_relative_error':nr(re,.8),'P95_relative_error':nr(re,.95),'P99_relative_error':nr(re,.99),'max_relative_error':max(re) if re else None,'over_2_5_percent_count':sum(v>.025 for v in re),'over_5_percent_count':sum(v>.05 for v in re),'over_5_percent_fraction':sum(v>.05 for v in re)/len(re) if re else None,'zero_reference_count':sum(v['Golden_RGBA'][k]==0 for v in rows),'zero_reference_nonzero_DUT':sum(v['Golden_RGBA'][k]==0 and v['DUT_RGBA'][k]!=0 for v in rows),'worst_sample':max(rows,key=lambda v:-1 if v['relative_error_RGBA'][k] is None else v['relative_error_RGBA'][k])['pixel_index']}
 return stats
foreground=[v for v in rows if v['category']!='zero_reference_supplement']
zeros=[v for v in rows if v['category']=='zero_reference_supplement']
stats=statistics(foreground);zero_stats=statistics(zeros) if zeros else None
ordinary=c.get('assessment_scope')=='ordinary_foreground_interior'
limits={'R':.025,'G':.025,'B':.025,'Alpha':.025} if ordinary else {n:.05 for n in ['R','G','B','Alpha']}
foreground_passed=all((v['mean_relative_error'] is None or v['mean_relative_error']<=limits[n]) for n,v in stats.items()) if ordinary else all((v['mean_relative_error'] is None or v['mean_relative_error']<=limits[n]) and not v['zero_reference_nonzero_DUT'] for n,v in stats.items())
zero_passed=all(not v['zero_reference_nonzero_DUT'] for v in zero_stats.values()) if zero_stats else None
passed=foreground_passed and zero_passed is not False
out={'group':c['group'],'local':c['local'],'source':c['source'],'sample_count':len(rows),'numerical_sample_gate_passed':passed,'channels':stats,'foreground_mean_relative_error_limits':limits,'foreground_sample_count':len(foreground),'foreground_numerical_gate_passed':foreground_passed,'zero_reference_statistics':zero_stats,'zero_reference_gate_passed':zero_passed,'samples':rows,'reference_sha256':c['reference_sha256'],'capture_sha256':hashlib.sha256(a.capture.read_bytes()).hexdigest(),'quantile_method':'nearest-rank','epsilon':None}
(a.capture.parent/'sample_errors.json').write_text(json.dumps(out,ensure_ascii=False,indent=2),encoding='utf-8')
print(json.dumps({'group':c['group'],'passed':passed,'channels':stats},indent=2));raise SystemExit(0 if passed else 2)

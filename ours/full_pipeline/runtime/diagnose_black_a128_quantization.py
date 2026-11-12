"""Untimed saturation/error diagnostics; no changes to production timings."""
from pathlib import Path
import argparse,collections,json,sys
parser=argparse.ArgumentParser();parser.add_argument('--case',required=True);options=parser.parse_args()
root=Path(__file__).resolve().parent
sys.argv=[str(root/'evaluate_black_a128.py'),'--case',options.case]
source=(root/'evaluate_black_a128.py').read_text().split('# First pass counts a common')[0]
source=source.replace("if dest.exists():print('SKIP_COMPLETE',name);sys.exit(0)",'')
ns={'__file__':str(root/'evaluate_black_a128.py'),'__name__':'quantization_setup'}
exec(compile(source,'quantization_setup','exec'),ns)
torch,np=ns['torch'],ns['np'];totals=collections.Counter();maxerror={}
def quantize(x,bits,scale,offset=0,signed=True):
 lo,hi=(-(1<<(bits-1)),(1<<(bits-1))-1) if signed else (0,(1<<bits)-1)
 raw=torch.round((x-offset)/scale);q=raw.clamp(lo,hi).to(torch.int32)
 totals[(bits,'clipped')]+=int(((raw<lo)|(raw>hi)).sum());totals[(bits,'elements')]+=raw.numel()
 maxerror[bits]=max(maxerror.get(bits,0),float((x-(q*scale+offset)).abs().max()))
 return q,0
ns['e'].temporal.quantize=quantize;rows=[]
for split,start,n in [('validation',1400,37),('test',1800,101),('continuous',900,1001)]:
 eng=ns['engine'](start,n)
 for i in range(n):
  before=totals.copy();maxerror.clear();state=eng.step(i)
  rows.append(dict(split=split,frame=start+i,delta10_clipped=totals[(10,'clipped')]-before[(10,'clipped')],delta10_elements=totals[(10,'elements')]-before[(10,'elements')],xyz16_clipped=totals[(16,'clipped')]-before[(16,'clipped')],xyz16_elements=totals[(16,'elements')]-before[(16,'elements')],delta10_max_error=maxerror.get(10),xyz16_max_error_m=maxerror.get(16)))
result=dict(subject='black_skirt_a128',configuration=options.case,diagnostic_only=True,excluded_from_FPS_and_FLOP=True,bank_fit_saturation=ns['bank'].get('saturation_fit'),rows=rows)
(root/'results'/(options.case+'_quantization.json')).write_text(json.dumps(result,indent=2));print('QUANTIZATION_COMPLETE',options.case,len(rows),flush=True)

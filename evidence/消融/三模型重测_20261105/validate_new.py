from pathlib import Path
import sys,json,numpy as np
R=Path(__file__).resolve().parent;sys.path.insert(0,str(R/'runtime'))
import raster_three as x
from rtl_kernel import value,abc,half
data=json.loads((R/'runtime/RTL核函数验证向量.json').read_text())
ps=[];xy=[];expected=[]
for row in data['vectors']:
    w=int(row['param'],16);ps.append([value((w&((1<<23)-1))<<9),value(((w>>23)&((1<<23)-1))<<9),abc((w>>46)&65535),abc((w>>62)&65535),abc((w>>78)&65535),half((w>>94)&65535)])
    xy.append([row['x'],row['y']]);expected.append(row['expected'])
got=x.ext.validate(x.torch.tensor(np.asarray(ps),device='cuda'),x.torch.tensor(xy,dtype=x.torch.int32,device='cuda')).cpu().numpy().astype('int64');got[:,0]&=0xffffffff
want=np.asarray(expected,dtype='int64');assert np.array_equal(got,want)
assert np.array_equal(x.ABC_LUT.view('uint32'),np.asarray([abc(h) for h in range(65536)],dtype='float32').view('uint32'))
# Independently calculate a small event's compute/transfer/setup decomposition.
from virtual_cycles import event_cycles,MODEL
event=['mm',128,64,64,32,8,8,128,1]
c=event_cycles([event]);assert c==dict(compute=28,memory=6,setup=4,total=38),c
out=dict(production_kernel_vectors=len(xy),kernel_exact_matches=len(xy),ABC_LUT_values=65536,ABC_LUT_matches=True,cycle_event_known_case=c,cycle_validation_scope='arithmetic/formula unit check only, not RTL cycle-by-cycle alignment',RGB_scope='new approximate RGB accumulator has no full RTL verification')
(R/'new_validation.json').write_text(json.dumps(out,indent=2));print(out,flush=True)

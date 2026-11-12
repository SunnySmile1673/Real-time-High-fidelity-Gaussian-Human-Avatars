"""Unchanged historical shared384 construction, frozen per subject before testing."""
from pathlib import Path
import inspect,textwrap,json,hashlib
import numpy as np
import torch
import schsc_functions as F
def install_shared(core,a,folder):
    path=folder/'shared384.pt'
    if path.exists():s=torch.load(path,map_location='cuda',weights_only=True)
    else:
        _,_,top=F.make_topk(a['_weights'],4)
        labels,ids,w,dense,it=F.fit_sparse_codebook(top,384,8,25,20261001,4)
        w=w.cpu().numpy().astype('float64');scaled=w/w.sum(1,keepdims=True)*32768;q=np.floor(scaled).astype('int64')
        for j in range(384):
            rem=32768-int(q[j].sum());order=np.argsort(-(scaled[j]-q[j]),kind='stable');q[j,order[:rem]]+=1
        assert (q.sum(1)==32768).all()
        s=dict(ids=ids.cpu(),weights=torch.tensor(q,dtype=torch.float32)/32768,labels=labels.cpu(),source_asset_sha256=a['asset_sha256'],seed=20261001,iterations_actual=it)
        torch.save(s,path);s=torch.load(path,map_location='cuda',weights_only=True)
    assert s['source_asset_sha256']==a['asset_sha256']
    core._shared_bones=s['ids'];core._shared_weights=s['weights'];core._shared_mapping=s['labels']
    source=textwrap.dedent(inspect.getsource(core.Frontend.__call__))
    needle="Gw = torch.einsum('nj,jab->nab', a['_weights'], G)"
    assert source.count(needle)==1
    source=source.replace(needle,"P = (_shared_weights[...,None,None]*G[_shared_bones]).sum(1)\n    Gw = P[_shared_mapping]")
    exec(compile(source,'subject_shared384','exec'),core.__dict__);core.Frontend.__call__=core.__dict__['__call__']
    # Keep an inspectable source for Alignment's one-time covariance transformation.
    import linecache
    linecache.cache['subject_shared384']=(len(source),None,source.splitlines(True),'subject_shared384')

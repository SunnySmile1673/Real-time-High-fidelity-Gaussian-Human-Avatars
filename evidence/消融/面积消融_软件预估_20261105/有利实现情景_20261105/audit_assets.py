"""Read checkpoint shapes for conditional residency scenarios, no algorithm edits."""
from pathlib import Path
import sys,json,hashlib,codecs
import torch,numpy as np
sys.path.insert(0,'/tmp/area_20261105_2030/runtime');import core
torch.serialization.add_safe_globals([codecs.encode,np.core.multiarray.scalar,np.dtype,type(np.dtype('float32')),type(np.dtype('float64'))])
M=Path('/root/autodl-tmp/experiment_data/models/avrex_lbn1_full')
raw=core.safe_checkpoint(M/'chkpnt120000.pth',Path('/root/autodl-tmp/code/baseline'))
student=torch.load(M/'frozen_v11_a128.pt',map_location='cpu',weights_only=True)
teacher=[]
for key,t in raw['encoder_feat_params'].items():
 if key.endswith('weight'):
  bias=raw['encoder_feat_params'].get(key.replace('weight','bias'))
  teacher.append(dict(name=key,shape=list(t.shape),per_anchor_weight_bytes=t[0].numel()*4,per_anchor_bias_bytes=bias[0].numel()*4 if bias is not None else 0))
layers=[];state=student['state']
for key,t in state.items():
 if key in ['w1','w2']:
  b=state['b1' if key=='w1' else 'b2'];wb=t[0].numel()*4;bb=b[0].numel()*4
 elif key.endswith('.weight') and 'embedding' not in key:
  b=state.get(key.replace('.weight','.bias'));wb=t.numel()*4;bb=b.numel()*4 if b is not None else 0
 else:continue
 layers.append(dict(name=key,shape=list(t.shape),weight_bytes=wb,bias_bytes=bb))
result=dict(gaussians=raw['_weights'].shape[0],bones=raw['_weights'].shape[1],dense_weight_bytes_fp32=raw['_weights'].numel()*4,
 teacher_layers=teacher,student_layers=layers,
 teacher_largest_layer_bytes=max(x['per_anchor_weight_bytes']+x['per_anchor_bias_bytes'] for x in teacher),
 student_largest_layer_bytes=max(x['weight_bytes']+x['bias_bytes'] for x in layers),
 shared384_fp32_weights_u16_indices_bytes=384*4*(4+2)+len(raw['_weights'])*2,
 sha256={f.name:core.file_hash(f) for f in [M/'chkpnt120000.pth',M/'frozen_v11_a128.pt']})
Path('asset_residency_audit.json').write_text(json.dumps(result,indent=2));print(json.dumps(result,indent=2))

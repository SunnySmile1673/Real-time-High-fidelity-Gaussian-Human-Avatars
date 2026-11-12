"""Portable helpers for the unchanged white a128 fixed-step training recipe."""
from pathlib import Path
import codecs,json,os,sys,types
os.environ['PATH']='/root/miniconda3/envs/mmlphuman/bin:'+os.environ.get('PATH','')
os.environ['TORCH_EXTENSIONS_DIR']='/root/.cache/torch_extensions'
sys.path.insert(0,'/root/autodl-tmp/code/v11')
import numpy as np,torch,cv2,gsplat
from PIL import Image
import core,network
from recenter_assets import apply as recenter
torch.set_num_threads(4);torch.set_num_interop_threads(1);torch.set_grad_enabled(False)
torch.set_float32_matmul_precision('highest');torch.backends.cuda.matmul.allow_tf32=False;torch.backends.cudnn.allow_tf32=False;cv2.setNumThreads(0)
torch.serialization.add_safe_globals([codecs.encode,np.core.multiarray.scalar,np.dtype,type(np.dtype('float32')),type(np.dtype('float64'))])
original_safe=core.safe_checkpoint
core.safe_checkpoint=lambda path,source:original_safe(path,Path('/root/autodl-tmp/code/baseline'))
def dump(path,data):
 path=Path(path);path.write_text(json.dumps(data,ensure_ascii=False,indent=2),encoding='utf-8')
def cpu_pack(value):
 if isinstance(value,torch.Tensor):return value.detach().cpu()
 if isinstance(value,dict):return {k:cpu_pack(v) for k,v in value.items()}
 return value
class OriginalFront:
 def __init__(self,a,net=None):self.a=a;self.inner=core.Frontend(a,net);self.network=net or types.SimpleNamespace(identity=lambda:'teacher_original_'+a['asset_sha256'])
 def __call__(self,p,r,t):return self.inner(p,r,t,representation='original')
 def bones(self,p,r,t):return self.inner.bones(p,r,t)
def components(net,x):
 h=torch.stack([tr(x) for tr in net.trunks],1);selected=h[:,net.part_ids]
 shared=torch.stack([head(h[:,i]) for i,head in enumerate(net.heads)],1)[:,net.part_ids]
 ad=torch.einsum('aoh,bah->bao',net.w2,(torch.einsum('ahi,bai->bah',net.w1,selected)+net.b1).relu())+net.b2
 scores=net.gate(torch.cat([net.summary(selected),net.embedding.weight[None].expand(len(x),-1,-1)],-1)).squeeze(-1)
 return shared,ad,scores
def teacher_batch(a,x):
 x=x[:,None,:].expand(-1,300,-1);layer=0
 while f'layers.{layer}.weight' in a['encoder_feat_params']:
  x=torch.einsum('aoi,bai->bao',a['encoder_feat_params'][f'layers.{layer}.weight'],x)+a['encoder_feat_params'][f'layers.{layer}.bias']
  if f'layers.{layer+2}.weight' in a['encoder_feat_params']:x=x.relu()
  layer+=2
 return x

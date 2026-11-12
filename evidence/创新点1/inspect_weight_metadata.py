"""Read PyTorch ZIP tensor metadata without loading tensor payloads or torch."""
from pathlib import Path
import collections,dataclasses,hashlib,io,json,math,pickle,zipfile
import numpy as np
@dataclasses.dataclass
class Tensor:
 shape:tuple
 dtype:str
 storage:str=''
 @property
 def numel(self):return math.prod(self.shape)
class Dummy:
 def __new__(cls,*a,**kw):return object.__new__(cls)
 def __setstate__(self,state):self.state=state
def rebuild(storage,offset,size,stride,*rest):return Tensor(tuple(size),storage['dtype'],storage['id'])
def meta(dtype,size,*rest):return Tensor(tuple(size),str(dtype))
class Reader(pickle.Unpickler):
 def find_class(self,module,name):
  if module=='collections' and name=='OrderedDict':return collections.OrderedDict
  if module=='torch' and name.endswith('Storage'):return name
  if module=='torch' and name in ['float32','float16','int64','int32','int16','int8','uint8','bool','float64']:return name
  if module=='torch._utils' and name in ['_rebuild_tensor','_rebuild_tensor_v2','_rebuild_tensor_v3']:return rebuild
  if module=='torch._utils' and name=='_rebuild_meta_tensor_no_storage':return meta
  if module=='torch._utils' and name in ['_rebuild_parameter','_rebuild_parameter_with_state']:return lambda data,*a:data
  if module in ['numpy.core.multiarray','numpy._core.multiarray'] and name in ['scalar','_reconstruct']:return getattr(np.core.multiarray,name)
  if module=='numpy' and name in ['dtype','ndarray']:return getattr(np,name)
  if module=='_codecs' and name=='encode':return __import__('codecs').encode
  if module in ['builtins','__builtin__'] and name in ['set','slice','complex']:return getattr(__import__('builtins'),name)
  if module.startswith('torch.nn.') or (module=='scene.mlp' and name=='MLP'):return Dummy
  raise ValueError('Unsupported pickle symbol: '+module+'.'+name)
 def persistent_load(self,value):
  assert value[0]=='storage',value
  return dict(dtype=value[1],id=value[2],numel=value[4])
def read(path):
 with zipfile.ZipFile(path) as z:
  name=next(n for n in z.namelist() if n.endswith('/data.pkl'))
  return Reader(io.BytesIO(z.read(name))).load()
def flatten(value,prefix=''):
 if isinstance(value,Tensor):return [dict(name=prefix,shape=value.shape,dtype=value.dtype,elements=value.numel)]
 if isinstance(value,dict):return [r for k,v in value.items() for r in flatten(v,prefix+'.'+str(k) if prefix else str(k))]
 return []
if __name__=='__main__':
 root=Path(__file__).resolve().parents[1]
 files={
 'white_baseline':root/'models/测试-models/white_jacket_man_20000gs_120000steps/chkpnt120000.pth',
 'black_baseline':root/'models/测试-models/avrex_lbn1_20000gs_120000steps/chkpnt120000.pth',
 'white_student':root/'创新点1/最终固定配置复测_20261026/white_jacket/final_student.pt',
 'black_student':root/'创新点1/最终固定配置复测_20261026/avrex/final_student.pt',
 'white_student_a40':root/'创新点1/创新点1与2精度验证_20261025/white_jacket/student_medium_a40_gate0475.pt'}
 out={}
 for key,path in files.items():
  data=read(path);h=hashlib.sha256()
  with path.open('rb') as f:
   for chunk in iter(lambda:f.read(8<<20),b''):h.update(chunk)
  out[key]=dict(file=str(path),sha256=h.hexdigest(),keys=list(data),tensors=flatten(data),metadata={k:v for k,v in data.items() if k in ['iteration','asset_sha256','profile','sh_degree','num_basis','num_vt_basis']})
  print(key,out[key]['sha256'],len(out[key]['tensors']))
 (root/'创新点1/权重统计_原始元数据.json').write_text(json.dumps(out,ensure_ascii=False,indent=2),encoding='utf-8')

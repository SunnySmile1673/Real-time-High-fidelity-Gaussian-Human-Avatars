"""Executed-shape arithmetic model. Not a GPU hardware performance counter.
MAC=2; scalar arithmetic, activation/transcendental=1 operation equivalent.
Comparisons, indexing, copies, packing and integer arithmetic are excluded.
"""
import math, collections, torch
from torch.utils._python_dispatch import TorchDispatchMode
from torch.utils._pytree import tree_flatten

class ArithmeticCounter(TorchDispatchMode):
 def __init__(self):
  super().__init__(); self.total=0; self.by_op=collections.Counter(); self.unknown=collections.Counter(); self.region='shared'; self.by_region=collections.Counter()
 def __torch_dispatch__(self,func,types,args=(),kwargs=None):
  kwargs=kwargs or {}; out=func(*args,**kwargs); op=func._schema.name.split('::')[-1]
  flat,_=tree_flatten(out); ts=[x for x in flat if isinstance(x,torch.Tensor) and x.is_floating_point()]
  if not ts:return out
  n=ts[0].numel(); cost=0
  if op in ['mm','bmm']:
   cost=2*n*args[0].shape[-1]
  elif op=='addmm':cost=2*n*args[1].shape[-1]+n
  elif op in ['add','sub','rsub','mul','div','pow','square','neg','abs','sqrt','rsqrt','reciprocal','exp','expm1','log','log1p','tanh','sigmoid','relu','clamp','clamp_min','clamp_max','round','floor','ceil','lerp']:
   cost=n*(3 if op=='lerp' else 1)
  elif op in ['sum','mean']:
   cost=max(0,args[0].numel()-n)+(n if op=='mean' else 0)
  elif op=='linalg_vector_norm':cost=2*args[0].numel()
  elif op in ['linalg_inv_ex','_linalg_inv_ex']:
   d=args[0].shape[-1];cost=round((8/3)*d**3)*(args[0].numel()//(d*d))
  elif op in ['repeat','amax','amin','max','min','topk','sort','where','isfinite','eq','ne','lt','le','gt','ge','all','any','nonzero','argmax','argmin','_local_scalar_dense','empty','empty_like','empty_strided','zeros','zeros_like','ones','ones_like','full','full_like','arange','eye','lift_fresh','detach','clone','copy_','_to_copy','to','view','_unsafe_view','reshape','as_strided','permute','transpose','t','unsqueeze','squeeze','expand','select','slice','index','index_put_','index_select','gather','scatter_','cat','stack','unbind','split','diagonal','diag_embed','fill_','resize_','resolve_conj','resolve_neg','alias','new_zeros','new_empty','new_ones','new_full']:
   pass
  else:self.unknown[op]+=1
  self.total+=cost;self.by_op[op]+=cost; self.by_region[self.region]+=cost
  return out


"""Exact static sparse packing of existing residual parts and constant LBS top2.

No pose-dependent values are precomputed. Same SO3, bone blend, residual and fusion
equations; FP32 reduction order may differ. Audit before claiming equivalence.
"""
import torch

def prepare(front,bank):
 if '_packed_q' in bank:return
 N=bank['bank_q'].shape[1];dev=bank['bank_q'].device
 dims=torch.zeros((6,12),dtype=torch.long,device=dev)
 valid=torch.zeros((6,12),dtype=torch.bool,device=dev)
 for part in range(6):
  ds=bank['part_masks'][part].nonzero().flatten();assert len(ds)<=12
  dims[part,:len(ds)]=ds;valid[part,:len(ds)]=True
 gd=dims[bank['part_ids']];gv=valid[bank['part_ids']]
 full=bank['bank_q'];gids=torch.arange(N,device=dev)
 # Every discarded coefficient is checked to be exactly zero, all four clusters.
 mask=bank['part_masks'][bank['part_ids']].bool()
 assert torch.count_nonzero(full.masked_select(~mask[None,:,:,None].expand_as(full)))==0
 packed=full.gather(2,gd[None,:,:,None].expand(4,N,12,3))*gv[None,:,:,None]
 bank['_packed_q']=packed;bank['_packed_dims']=gd;bank['_packed_gids']=gids
 topw,top=front.a['_weights'].topk(2,dim=1)
 ambiguity=topw[:,0]-topw[:,1]
 boundary=(ambiguity<=torch.quantile(ambiguity,.25)).nonzero().flatten()
 bank['_top_bones']=top;bank['_boundary']=boundary
 bank['_alpha']=(topw[boundary,0]/topw[boundary].sum(1)).unsqueeze(1)
 bank['_deployment_packing']={'coefficient_shape':list(packed.shape),'coefficient_q_bytes':packed.numel(),
   'logical_coefficient_bits':bank['residual_bits'],'all_discarded_coefficients_exactly_zero':True,
   'padded_dimensions':12,'original_dimensions':63,'static_top2_reused':True,
   'static_extra_bytes':sum(bank[k].numel()*bank[k].element_size() for k in ['_packed_dims','_packed_gids','_top_bones','_boundary','_alpha'])}

def install(temporal,anchor_cached=True):
 Original=temporal.Temporal
 class Packed(Original):
  def __init__(self,front,seq,bank,k=2,lookahead=6):
   prepare(front,bank)
   super().__init__(front,seq,bank,k,lookahead)
  def prediction(self,anchor,current):
   p,r,th=current;b=self.bank
   bones=self.front.bones(p,r,th).float()
   xyz=anchor['state']['world_xyz'].float()
   rel=bones @ torch.linalg.inv(anchor['bones'])
   one=torch.cat([xyz,torch.ones_like(xyz[:,:1])],1)
   top=b['_top_bones'];ids=b['_boundary'];alpha=b['_alpha']
   moved=torch.einsum('nij,nj->ni',rel[top[:,0]],one)[:,:3]
   if len(ids):
    other=torch.einsum('nij,nj->ni',rel[top[ids,1]],one[ids])[:,:3]
    moved[ids]=alpha*moved[ids]+(1-alpha)*other
   d=temporal.rotation_delta(p,anchor['pose'])
   q,sat=temporal.quantize(d,10,b['delta_scale']);self.saturation+=sat
   delta=(q*b['delta_scale'])*b['bank_scale']
   ap=anchor['pose'][3:66].float()
   dist=torch.linalg.vector_norm(ap[None,None]*b['part_masks'][:,None]-b['centers'],dim=-1)
   vals,near=dist.topk(2,largest=False)
   w=1/vals.clamp_min(1e-7);w=w/w.sum(1,keepdim=True)
   near=near[b['part_ids']];blend=w[b['part_ids']];gids=b['_packed_gids']
   coeff=(b['_packed_q'][near[:,0],gids].float()*blend[:,0,None,None]+
          b['_packed_q'][near[:,1],gids].float()*blend[:,1,None,None])
   return moved+torch.einsum('nd,ndc->nc',delta[b['_packed_dims']],coeff)
 class AnchorCached(Packed):
  def anchor(self,t):
   a=super().anchor(t)
   if '_coeff' not in a:
    b=self.bank;ap=a['pose'][3:66].float()
    dist=torch.linalg.vector_norm(ap[None,None]*b['part_masks'][:,None]-b['centers'],dim=-1)
    vals,near=dist.topk(2,largest=False);w=1/vals.clamp_min(1e-7);w=w/w.sum(1,keepdim=True)
    near=near[b['part_ids']];blend=w[b['part_ids']];ids=b['_packed_gids']
    a['_coeff']=(b['_packed_q'][near[:,0],ids].float()*blend[:,0,None,None]+
                 b['_packed_q'][near[:,1],ids].float()*blend[:,1,None,None])
    a['_inverse']=torch.linalg.inv(a['bones'])
    xyz=a['state']['world_xyz'].float()
    a['_homogeneous']=torch.cat([xyz,torch.ones_like(xyz[:,:1])],1)
   return a
  def prediction(self,anchor,current):
   p,r,th=current;b=self.bank
   if getattr(self,'_bones_frame',None)!=self.gate.current:
    self._current_bones=self.front.bones(p,r,th).float();self._bones_frame=self.gate.current
   rel=self._current_bones @ anchor['_inverse']
   one=anchor['_homogeneous'];top=b['_top_bones'];ids=b['_boundary'];alpha=b['_alpha']
   moved=torch.einsum('nij,nj->ni',rel[top[:,0]],one)[:,:3]
   if len(ids):
    other=torch.einsum('nij,nj->ni',rel[top[ids,1]],one[ids])[:,:3]
    moved[ids]=alpha*moved[ids]+(1-alpha)*other
   d=temporal.rotation_delta(p,anchor['pose'])
   q,sat=temporal.quantize(d,10,b['delta_scale']);self.saturation+=sat
   delta=(q*b['delta_scale'])*b['bank_scale']
   return moved+torch.einsum('nd,ndc->nc',delta[b['_packed_dims']],anchor['_coeff'])
 temporal.Temporal=AnchorCached if anchor_cached else Packed
 return Original

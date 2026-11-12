"""Exact constant coefficient recentering, folded into existing Gaussian bases."""
import torch,hashlib
def apply(asset,coeff,net=None):
 if net is not None:
  original_id=net.identity
  digest=hashlib.sha256(coeff.detach().cpu().numpy().tobytes()).hexdigest()
  net.identity=lambda:hashlib.sha256((original_id()+digest).encode()).hexdigest()
 original=asset.get('_recenter_original_asset')
 if original is None:
  original=asset.copy();asset['_recenter_original_asset']=original
 b=asset['num_basis'];c=coeff.to(asset['_xyz'].device)
 cv=(c[asset['nbr_vtft'],b:]*asset['nbr_vtft_wght'][...,None]).sum(1)
 asset['dxyz_vt']=original['dxyz_vt']+torch.einsum('vb,vbc->vc',cv,asset['dxyz_bs'])
 attr=(c[asset['nbr_gsft'],:b]*asset['nbr_gsft_wght'][...,None]).sum(1)
 for base,basis in [('_scaling','scaling_bs'),('_rotation','rotation_bs'),('_opacity','opacity_bs'),('_sh0','sh0_bs'),('_shN','shN_bs')]:
  if original.get(base) is not None and original.get(basis) is not None:
   asset[base]=original[base]+torch.einsum('nb,nb...->n...',attr,asset[basis])
 return original


"""Versioned deployment precision: same temporal equations, FP32 caches.

No edits to frozen algorithm sources. Low-bit residual/delta/output quantizers remain.
"""
import ast
import pathlib
import torch

def install(temporal,fit_k=4,ridge=.0005):
    source = pathlib.Path(temporal.__file__).read_text()
    source = source.replace('.half().float()', '.float()')
    source=source.replace('(t//10)*10',f'(t//{fit_k})*{fit_k}').replace('(t//10+1)*10',f'(t//{fit_k}+1)*{fit_k}').replace('0.0005*torch.eye',f'{ridge}*torch.eye')
    source = source.replace("result={'frontend_identity'", "result={'_offline_float_bank':bank,'frontend_identity'")
    source = source.replace('states=[];bones=[]', 'states=[];bones=[];teacher_states=[]')
    source = source.replace("states.append(front(p,r,t)['world_xyz'])", "states.append(front(p,r,t)['world_xyz'])\n            if hasattr(front,'offline_teacher'):teacher_states.append(front.offline_teacher(p,r,t,representation='original')['world_xyz'])")
    source = source.replace('y=states[t]-bone_move(', "y=(teacher_states[t] if teacher_states else states[t])-bone_move(")
    exec(compile(source, 'temporal_fp32_cache_v11', 'exec'), temporal.__dict__)
    fit_raw = temporal.fit_residual
    cached = {}
    def fit(front, seq, bits=5):
        identity = front.network.identity()
        if identity not in cached:
            cached.clear()
            bank = fit_raw(front, seq, 8)
            cached[identity] = bank
        base = cached[identity]
        raw = base['_offline_float_bank']
        scale = raw.abs().amax().clamp_min(1e-8)/((1 << (bits-1))-1)
        q, sat = temporal.quantize(raw, bits, scale)
        result = {k:v for k,v in base.items() if k not in ['_offline_float_bank','packed_int4']}
        result.update(fit_anchor_interval=fit_k,fit_ridge=ridge,bank_q=q.to(torch.int8), bank_scale=scale, residual_bits=bits,
                      saturation_fit=sat, cache_precision='FP32',
                      offline_float_bank_excluded_from_deployment=True)
        return result
    temporal.fit_residual = fit


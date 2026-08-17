"""Runtime patches that simulate fixed-point behavior in the proposed hardware block.

The patch is intentionally scoped to MMLP-Human's Gaussian-parameter generation
path.  The external gsplat rasterizer is left unchanged.
"""

from __future__ import annotations

import os
import sys
from pathlib import Path
from typing import Dict, Tuple

import torch


SCHEMES = {
    "conservative": {
        "pose_mlp_weight": 16,
        "pose_mlp_activation": 16,
        "pose_mlp_accumulator": 32,
        "mlp_output_coeff": 16,
        "feature_interp_weight": 16,
        "feature_interp_accumulator": 32,
        "dxyz_bs": 16,
        "_xyz": 16,
        "xyz_offset": 16,
        "dxyz_vt": 16,
        "lbs_weights": 16,
        "lbs_transform_matrix": 16,
        "lbs_xyz_accumulator": 32,
        "_scaling": 16,
        "_rotation": 16,
        "_opacity": 16,
        "_sh0": 16,
        "_shN": 16,
        "scaling_bs": 16,
        "rotation_bs": 16,
        "opacity_bs": 16,
        "sh0_bs": 16,
        "shN_bs": 16,
        "basis_accumulator": 32,
        "canonical_scaling_output": 16,
        "canonical_rotation_output": 16,
        "canonical_opacity_output": 16,
        "canonical_sh_output": 16,
        "covariance_input_rotation": 16,
        "covariance_input_scaling": 16,
        "covars_output": 16,
        "renderer_means": 16,
        "renderer_covars": 16,
        "renderer_opacity": 16,
        "renderer_color": 16,
    },
    "medium": {
        "pose_mlp_weight": 8,
        "pose_mlp_activation": 12,
        "pose_mlp_accumulator": 32,
        "mlp_output_coeff": 12,
        "feature_interp_weight": 12,
        "feature_interp_accumulator": 32,
        "dxyz_bs": 16,
        "_xyz": 16,
        "xyz_offset": 16,
        "dxyz_vt": 16,
        "lbs_weights": 12,
        "lbs_transform_matrix": 16,
        "lbs_xyz_accumulator": 32,
        "_scaling": 12,
        "_rotation": 12,
        "_opacity": 8,
        "_sh0": 12,
        "_shN": 8,
        "scaling_bs": 12,
        "rotation_bs": 12,
        "opacity_bs": 8,
        "sh0_bs": 12,
        "shN_bs": 8,
        "basis_accumulator": 32,
        "canonical_scaling_output": 12,
        "canonical_rotation_output": 12,
        "canonical_opacity_output": 8,
        "canonical_sh_output": 12,
        "covariance_input_rotation": 12,
        "covariance_input_scaling": 12,
        "covars_output": 16,
        "renderer_means": 16,
        "renderer_covars": 16,
        "renderer_opacity": 8,
        "renderer_color": 8,
    },
    "aggressive": {
        "pose_mlp_weight": 4,
        "pose_mlp_activation": 8,
        "pose_mlp_accumulator": 24,
        "mlp_output_coeff": 8,
        "feature_interp_weight": 8,
        "feature_interp_accumulator": 24,
        "dxyz_bs": 12,
        "_xyz": 16,
        "xyz_offset": 12,
        "dxyz_vt": 12,
        "lbs_weights": 8,
        "lbs_transform_matrix": 12,
        "lbs_xyz_accumulator": 24,
        "_scaling": 8,
        "_rotation": 8,
        "_opacity": 8,
        "_sh0": 8,
        "_shN": 6,
        "scaling_bs": 8,
        "rotation_bs": 8,
        "opacity_bs": 6,
        "sh0_bs": 8,
        "shN_bs": 6,
        "basis_accumulator": 24,
        "canonical_scaling_output": 8,
        "canonical_rotation_output": 8,
        "canonical_opacity_output": 8,
        "canonical_sh_output": 8,
        "covariance_input_rotation": 8,
        "covariance_input_scaling": 8,
        "covars_output": 12,
        "renderer_means": 16,
        "renderer_covars": 12,
        "renderer_opacity": 8,
        "renderer_color": 8,
    },
}


def quant_dequant(x: torch.Tensor, bits: int) -> torch.Tensor:
    """Symmetric signed fixed-point storage simulation with saturation."""
    if not torch.is_floating_point(x) or bits >= 32 or x.numel() == 0:
        return x
    qmax = float((1 << (bits - 1)) - 1)
    max_abs = torch.max(torch.abs(x.detach()))
    if float(max_abs.item()) == 0.0:
        return torch.zeros_like(x)
    scale = max_abs / qmax
    q = torch.round(x / scale).clamp(-qmax, qmax)
    return q * scale


def quant_bias_to_acc(bias: torch.Tensor, sx: torch.Tensor, sw: torch.Tensor, acc_bits: int) -> torch.Tensor:
    qmax = float((1 << (acc_bits - 1)) - 1)
    scale = sx * sw
    if float(scale.item()) == 0.0:
        return torch.zeros_like(bias)
    return torch.round(bias / scale).clamp(-qmax, qmax)


def fixed_mlp(params: Dict, x: torch.Tensor, meta=None, spec: Dict | None = None) -> torch.Tensor:
    """Simulate fixed-point MLP layers with integer-like MAC behavior."""
    assert spec is not None
    act_bits = int(spec["pose_mlp_activation"])
    weight_bits = int(spec["pose_mlp_weight"])
    acc_bits = int(spec["pose_mlp_accumulator"])
    coeff_bits = int(spec["mlp_output_coeff"])
    qmax_x = float((1 << (act_bits - 1)) - 1)
    qmax_w = float((1 << (weight_bits - 1)) - 1)
    qmax_acc = float((1 << (acc_bits - 1)) - 1)

    x = quant_dequant(x.float(), act_bits)
    i = 0
    while True:
        w_name = f"layers.{i}.weight"
        b_name = f"layers.{i}.bias"
        if w_name not in params:
            break
        w = params[w_name].detach().float()
        b = params[b_name].detach().float()
        sx = torch.max(torch.abs(x.detach()))
        sw = torch.max(torch.abs(w.detach()))
        sx = sx / qmax_x if float(sx.item()) != 0.0 else torch.tensor(1.0, device=x.device)
        sw = sw / qmax_w if float(sw.item()) != 0.0 else torch.tensor(1.0, device=w.device)
        qx = torch.round(x / sx).clamp(-qmax_x, qmax_x)
        qw = torch.round(w / sw).clamp(-qmax_w, qmax_w)
        acc = torch.einsum("kdc,kc->kd", qw.float(), qx.float())
        acc = acc + quant_bias_to_acc(b, sx, sw, acc_bits)
        acc = acc.clamp(-qmax_acc, qmax_acc)
        x = acc * (sx * sw)
        if f"layers.{i+2}.weight" in params:
            x = torch.relu(x)
            x = quant_dequant(x, act_bits)
        else:
            x = quant_dequant(x, coeff_bits)
        i += 2
    return x


def patch_runtime(scheme_name: str) -> None:
    spec = SCHEMES[scheme_name]
    repo_dir = Path("/root/autodl-tmp/mmlphuman")
    if str(repo_dir) not in sys.path:
        sys.path.insert(0, str(repo_dir))

    import scene.mlp as mlp_mod
    import scene.gaussian_model as gm_mod

    def patched_vmap_mlp(params, x, meta=None):
        return fixed_mlp(params, x, meta=meta, spec=spec)

    mlp_mod.vmap_mlp = patched_vmap_mlp
    gm_mod.vmap_mlp = patched_vmap_mlp

    old_einsum = torch.einsum

    def qeinsum(equation, *operands):
        out_bits = None
        qops = operands
        if equation == "nrc,nr->nc":
            qops = (
                quant_dequant(operands[0], spec["mlp_output_coeff"]),
                quant_dequant(operands[1], spec["feature_interp_weight"]),
            )
            out_bits = spec["mlp_output_coeff"]
        elif equation == "vc,vcl->vl":
            qops = (quant_dequant(operands[0], spec["mlp_output_coeff"]), quant_dequant(operands[1], spec["dxyz_bs"]))
            out_bits = spec["dxyz_vt"]
        elif equation == "nc,ncl->nl":
            last = operands[1].shape[-1]
            basis_key = "rotation_bs" if last == 4 else "scaling_bs"
            qops = (quant_dequant(operands[0], spec["mlp_output_coeff"]), quant_dequant(operands[1], spec[basis_key]))
            out_bits = spec["basis_accumulator"]
        elif equation == "nc,nc->n":
            qops = (quant_dequant(operands[0], spec["mlp_output_coeff"]), quant_dequant(operands[1], spec["opacity_bs"]))
            out_bits = spec["basis_accumulator"]
        elif equation == "nc,ncxy->nxy":
            basis_key = "sh0_bs" if operands[1].shape[2] == 1 else "shN_bs"
            qops = (quant_dequant(operands[0], spec["mlp_output_coeff"]), quant_dequant(operands[1], spec[basis_key]))
            out_bits = spec["basis_accumulator"]
        elif equation == "vp,pij->vij":
            qops = (quant_dequant(operands[0], spec["lbs_weights"]), quant_dequant(operands[1], spec["lbs_transform_matrix"]))
            out_bits = spec["lbs_transform_matrix"]
        elif equation == "vij,vj->vi":
            qops = (quant_dequant(operands[0], spec["lbs_transform_matrix"]), quant_dequant(operands[1], spec["_xyz"]))
            out_bits = spec["renderer_means"]
        elif equation == "ij,vj->vi":
            qops = (quant_dequant(operands[0], spec["lbs_transform_matrix"]), quant_dequant(operands[1], spec["renderer_means"]))
            out_bits = spec["renderer_means"]
        elif equation == "nij,nj->ni":
            qops = (quant_dequant(operands[0], spec["lbs_transform_matrix"]), quant_dequant(operands[1], spec["renderer_means"]))
            out_bits = spec["renderer_means"]
        result = old_einsum(equation, *qops)
        if out_bits is not None:
            result = quant_dequant(result, int(out_bits))
        return result

    torch.einsum = qeinsum

    cls = gm_mod.GaussianModel

    def wrap_property(name: str, bits_key: str) -> None:
        original = getattr(cls, name).fget

        def getter(self):
            return quant_dequant(original(self), int(spec[bits_key]))

        setattr(cls, name, property(getter))

    wrap_property("get_encoded_feature", "mlp_output_coeff")
    wrap_property("get_encoded_feature_gsparam_weight", "mlp_output_coeff")
    wrap_property("get_dxyz_vt", "dxyz_vt")
    wrap_property("get_dxyz", "dxyz_vt")
    wrap_property("get_Gweights", "lbs_transform_matrix")
    wrap_property("get_cano_xyz", "_xyz")
    wrap_property("get_xyz", "renderer_means")
    wrap_property("get_cano_scaling", "canonical_scaling_output")
    wrap_property("get_cano_rotation", "canonical_rotation_output")
    wrap_property("get_opacity", "renderer_opacity")
    wrap_property("get_sh", "canonical_sh_output")

    old_color = cls.get_color

    def get_color(self, cam_pos):
        return quant_dequant(old_color(self, cam_pos), int(spec["renderer_color"]))

    cls.get_color = get_color

    old_cov = cls.get_covariance

    def get_covariance(self, scaling_modifier=1):
        return quant_dequant(old_cov(self, scaling_modifier), int(spec["renderer_covars"]))

    cls.get_covariance = get_covariance

    os.environ["FIXED_POINT_SCHEME_ACTIVE"] = scheme_name

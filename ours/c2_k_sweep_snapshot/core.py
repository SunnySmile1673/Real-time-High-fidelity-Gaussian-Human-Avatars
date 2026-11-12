"""Independent copy per package. Equations traced to scene/gaussian_model.py.
No renderer, SMPL model instantiation, or cross-package imports.
"""
import hashlib
import importlib.util
import json
import pathlib
import sys
import types
import numpy as np
import torch
from scipy.spatial.transform import Rotation


def file_hash(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for b in iter(lambda: f.read(1 << 20), b''):
            h.update(b)
    return h.hexdigest()


def safe_checkpoint(path, source):
    # The checkpoint embeds ONLY the original network's metadata class.
    # Load an audited local class and use restricted weights_only deserialization.
    name = 'scene.mlp'
    scene = types.ModuleType('scene')
    scene.__path__ = [str(source/'scene')]
    sys.modules.setdefault('scene', scene)
    spec = importlib.util.spec_from_file_location(name, source/'scene/mlp.py')
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    torch.serialization.add_safe_globals([mod.MLP, torch.nn.Sequential, torch.nn.Linear,
                                         torch.nn.ReLU, set,
                                         torch._utils._rebuild_meta_tensor_no_storage])
    raw = torch.load(path, map_location='cpu', weights_only=True)
    if isinstance(raw, (tuple, list)):
        raw = raw[0]
    if not isinstance(raw, dict):
        raise ValueError('Unsupported checkpoint container')
    return raw


def fk(pose, joints, parents):
    rot = torch.as_tensor(Rotation.from_rotvec(pose.detach().cpu().numpy().reshape(-1, 3)).as_matrix(),
                          dtype=joints.dtype, device=joints.device)
    if len(rot) != len(joints):
        raise ValueError('Full skeleton pose shape mismatch')
    G = torch.eye(4, device=joints.device).repeat(len(joints), 1, 1)
    G[:, :3, :3] = rot
    for j, pa in enumerate(parents.tolist()):
        if j == 0:
            if pa not in (-1, 0):
                raise ValueError('Invalid root parent')
            G[j, :3, 3] = joints[j]
        else:
            if not 0 <= pa < j:
                raise ValueError('Parents must precede children')
            G[j, :3, 3] = joints[j] - joints[pa]
            G[j] = G[pa] @ G[j]
    return G


class SyntheticAssetProvider:
    def __init__(self, root):
        self.root = pathlib.Path(root)

    def load(self, path, device):
        a = torch.load(path, map_location='cpu', weights_only=True)
        if not a.get('synthetic'):
            raise ValueError('Synthetic asset must declare synthetic=true')
        return validate_asset(a, device)


class RealAssetProvider:
    def __init__(self, root):
        self.root = pathlib.Path(root)

    def load(self, path, device):
        if not path or not pathlib.Path(path).is_file():
            raise FileNotFoundError('real requires explicit checkpoint; no synthetic fallback')
        a = safe_checkpoint(path, self.root/'sources/snapshot/开发资源/mmlphuman-master')
        required = ['_xyz', '_weights', 't_joints', 'joint_parents', 'dxyz_bs',
                    'encoder_feat_params', 'nbr_gs', 'nbr_gs_invdist', 'nbr_vtft',
                    'nbr_vtft_wght', 'nbr_gsft', 'nbr_gsft_wght', '_scaling',
                    '_rotation', '_opacity', '_sh0', 'dxyz_vt', 'xyz_offset']
        missing = [k for k in required if k not in a or a[k] is None]
        if missing:
            raise ValueError('Real checkpoint missing assets: ' + ', '.join(missing))
        # Source init_smpl_pose defines bigpose at indices 5,8; no SMPL-X mesh
        # asset is needed for FK when joints, parents, weights are checkpointed.
        J = len(a['joint_parents'])
        bind = torch.zeros(J*3)
        bind[5], bind[8] = np.deg2rad(25), np.deg2rad(-25)
        a['inverse_bind'] = torch.linalg.inv(fk(bind, a['t_joints'].cpu(), a['joint_parents'].cpu()))
        a['synthetic'] = False
        a['weights_origin'] = 'user_checkpoint'
        a['asset_sha256'] = file_hash(path)
        a.pop('encoder_feat_model_meta', None)
        return validate_asset(a, device)


def validate_asset(a, device):
    for k, v in list(a.items()):
        if isinstance(v, torch.Tensor):
            a[k] = v.detach().to(device)
        elif k == 'encoder_feat_params':
            a[k] = {name: t.detach().to(device) for name, t in v.items()}
    N, J = len(a['_xyz']), len(a['joint_parents'])
    w = a['_weights']
    if w.shape != (N, J) or not torch.isfinite(w).all() or (w < -1e-6).any():
        raise ValueError('Invalid LBS weights')
    if not torch.allclose(w.sum(1), torch.ones(N, device=device), atol=1e-3):
        raise ValueError('LBS weights do not sum to one')
    for key, upper, rows in [('nbr_gs', len(a['dxyz_vt']), N),
                             ('nbr_gsft', len(a['encoder_feat_params']['layers.0.weight']), N),
                             ('nbr_vtft', len(a['encoder_feat_params']['layers.0.weight']), len(a['dxyz_vt']))]:
        idx = a[key]
        if idx.shape != (rows, 3) or (idx < 0).any() or (idx >= upper).any():
            raise ValueError('Invalid neighbor indices: ' + key)
    for key in ['nbr_gsft_wght', 'nbr_vtft_wght']:
        w = a[key]
        if not torch.isfinite(w).all() or (w < 0).any() or not torch.allclose(w.sum(1), torch.ones(len(w), device=device), atol=1e-4):
            raise ValueError('Invalid normalized interpolation weights: ' + key)
    if not torch.isfinite(a['nbr_gs_invdist']).all() or (a['nbr_gs_invdist'] <= 0).any():
        raise ValueError('Invalid control-to-Gaussian inverse distance')
    a['num_basis'] = int(a['num_basis'])
    a['num_vt_basis'] = int(a['num_vt_basis'])
    return a


def original_coeff(a, features):
    params = a['encoder_feat_params']
    x = features.expand(len(params['layers.0.weight']), -1)
    i = 0
    while 'layers.%d.weight' % i in params:
        x = torch.einsum('aoi,ai->ao', params['layers.%d.weight' % i], x) + params['layers.%d.bias' % i]
        if 'layers.%d.weight' % (i+2) in params:
            x = x.relu()
        i += 2
    return x


def quaternion_matrix(q):
    q = torch.nn.functional.normalize(q, dim=-1)
    w, x, y, z = q.unbind(-1)
    return torch.stack([1-2*(y*y+z*z), 2*(x*y-w*z), 2*(x*z+w*y),
                        2*(x*y+w*z), 1-2*(x*x+z*z), 2*(y*z-w*x),
                        2*(x*z-w*y), 2*(y*z+w*x), 1-2*(x*x+y*y)], -1).reshape(-1,3,3)


class Frontend:
    def __init__(self, asset, network=None, feature_profile='raw63'):
        self.a, self.network, self.feature_profile = asset, network, feature_profile
        self.counts = {'full_frontend': 0, 'basis': 0, 'multiweight_lbs': 0, 'bone_solve': 0}
        self.pca = None
        if feature_profile == 'pca20':
            poses = torch.stack(list(asset['all_poses'].values())).to(asset['_xyz'].device).reshape(-1, len(asset['joint_parents'])*3)[:,3:66]
            mean = poses.mean(0)
            _, s, v = torch.linalg.svd(poses-mean, full_matrices=False)
            self.pca = (mean, v[:20], s[:20]/max(len(poses)-1, 1)**0.5)

    def features(self, pose):
        f = pose.reshape(-1)[3:66]
        if f.shape != (63,):
            raise ValueError('Expected complete skeleton with raw63 body feature')
        if self.pca is not None:
            mean, v, std = self.pca
            f = (((f-mean) @ v.T).clamp(-2*std, 2*std)) @ v + mean
        return f

    def bones(self, pose, Rh, Th):
        self.counts['bone_solve'] += 1
        a = self.a
        G = fk(pose, a['t_joints'], a['joint_parents']) @ a['inverse_bind']
        root = torch.eye(4, device=G.device)
        root[:3,:3], root[:3,3] = Rh, Th
        return root[None] @ G

    def __call__(self, pose, Rh, Th, representation='spherical_static'):
        a = self.a
        self.counts['full_frontend'] += 1
        f = self.features(pose)
        c = original_coeff(a, f) if self.network is None else self.network(f)
        b = a['num_basis']
        cv = (c[a['nbr_vtft'], b:] * a['nbr_vtft_wght'][...,None]).sum(1)
        dv = a['dxyz_vt'] + torch.einsum('vb,vbc->vc', cv, a['dxyz_bs']) if a['is_dxyz_bs'] else a['dxyz_vt']
        w = a['nbr_gs_invdist']
        d = (dv[a['nbr_gs']] * w[...,None]).sum(1)/w.sum(1,keepdim=True)
        cano = a['_xyz'] + d + a['xyz_offset'].tanh()*0.008
        G = self.bones(pose, Rh, Th)
        Gw = torch.einsum('nj,jab->nab', a['_weights'], G)
        xyz = torch.einsum('nij,nj->ni', Gw[:,:3,:3], cano) + Gw[:,:3,3]
        self.counts['basis'] += 1
        self.counts['multiweight_lbs'] += 1
        if representation == 'original':
            attr = (c[a['nbr_gsft'], :b] * a['nbr_gsft_wght'][...,None]).sum(1)
            def prop(base, basis):
                return a[base] + torch.einsum('nb,nb...->n...', attr, a[basis]) if a['is_gsparam_bs'] else a[base]
            scale = prop('_scaling', 'scaling_bs').exp()
            q = prop('_rotation', 'rotation_bs')
            rot = quaternion_matrix(q)
            local = rot @ torch.diag_embed(scale.square()) @ rot.transpose(-1,-2)
            lin = Gw[:,:3,:3]
            cov = lin @ local @ lin.transpose(-1,-2)
            sh0 = prop('_sh0', 'sh0_bs')
            opacity = prop('_opacity', 'opacity_bs').sigmoid()
            shN = prop('_shN', 'shN_bs') if int(a['sh_degree'])>0 and a.get('_shN') is not None else None
            appearance = {'sh0': sh0, 'shN': shN, 'sh_degree': int(a['sh_degree']),
                          'appearance_frame': 'canonical_SH; directions transformed by LBS linear transpose',
                          'appearance_world_to_canonical': lin.transpose(-1,-2)}
        else:
            # Explicit independent world-space spherical assumption, not full LBS covariance.
            radius = a['_scaling'].exp().mean(-1)
            cov = torch.diag_embed(radius.square()[:,None].expand(-1,3))
            opacity = a['_opacity'].sigmoid()
            appearance = {'rgb': (a['_sh0'][:,0]*0.28209479177387814+0.5).clamp_min(0), 'radius': radius}
        return {'world_xyz': xyz, 'world_covariance': cov, 'opacity': opacity, **appearance}


def make_synthetic(path):
    from scipy.spatial import cKDTree
    rng = torch.Generator().manual_seed(20261020)
    N,V,A,J,B = 96,48,12,24,15
    joints = torch.zeros(J,3)
    parents = torch.tensor([-1]+[(i-1)//2 for i in range(1,J)])
    for i in range(1,J):
        joints[i] = joints[parents[i]] + torch.tensor([(-1)**i*0.03,0.05,0.015])
    xyz = torch.randn(N,3,generator=rng)*0.1 + torch.tensor([0,0.15,0])
    vt = torch.randn(V,3,generator=rng)*0.1 + torch.tensor([0,0.15,0])
    anchors = torch.randn(A,3,generator=rng)*0.12
    def nn(src,dst):
        dist,idx=cKDTree(src.numpy()).query(dst.numpy(),k=3)
        inv=torch.tensor(1/np.maximum(dist,1e-6),dtype=torch.float32)
        return torch.tensor(idx),inv,inv/inv.sum(1,keepdim=True)
    gv,inv,_=nn(vt,xyz)
    ga,_,gaw=nn(anchors,xyz)
    va,_,vaw=nn(anchors,vt)
    weights=torch.zeros(N,J)
    top=torch.arange(N)%J
    weights[torch.arange(N),top]=0.8
    weights[torch.arange(N),(top+1)%J]=0.2
    params={}
    sizes=[63,32,24,30]
    for i,(ni,no) in enumerate(zip(sizes,sizes[1:])):
        params[f'layers.{i*2}.weight']=torch.randn(A,no,ni,generator=rng)*0.05
        params[f'layers.{i*2}.bias']=torch.randn(A,no,generator=rng)*0.01
    def rand(*shape,scale=0.01):
        return torch.randn(*shape,generator=rng)*scale
    a={'synthetic':True,'weights_origin':'synthetic','seed':20261020,
       '_xyz':xyz,'xyz_offset':rand(N,3),'dxyz_vt':rand(V,3,scale=0.001),
       '_scaling':torch.full((N,3),-5.),'_rotation':torch.tensor([[1.,0,0,0]]).repeat(N,1),
       '_opacity':torch.ones(N),'_sh0':rand(N,1,3),'_shN':rand(N,3,3), 'sh_degree':1,
       '_weights':weights,'t_joints':joints,'joint_parents':parents,
       'inverse_bind':torch.linalg.inv(fk(torch.zeros(J*3),joints,parents)),
       'nbr_gs':gv,'nbr_gs_invdist':inv,'nbr_gsft':ga,'nbr_gsft_wght':gaw,
       'nbr_vtft':va,'nbr_vtft_wght':vaw,'xyz_vt':vt,'xyz_ft':anchors,
       'num_basis':B,'num_vt_basis':B,'encoder_feat_params':params,
       'dxyz_bs':rand(V,B,3),'sh0_bs':rand(N,B,1,3),'shN_bs':rand(N,B,3,3),
       'scaling_bs':rand(N,B,3),'rotation_bs':rand(N,B,4),'opacity_bs':rand(N,B),
       'is_dxyz_bs':True,'is_gsparam_bs':True}
    seq=pose_sequence(J,120)
    a['all_poses']={str(i):p for i,p in enumerate(seq['pose'])}
    torch.save(a,path)


def pose_sequence(J, frames, offset=0):
    t=torch.arange(offset,offset+frames,dtype=torch.float32)
    pose=torch.zeros(frames,J,3)
    for j in range(J):
        pose[:,j,j%3]=0.12*torch.sin(t*0.04+j*0.3)
    # Static interval and local / large changes; deterministic separate time spans.
    if offset == 0 and frames >= 16:
        pose[8:16]=pose[8]
    Rh=torch.as_tensor(Rotation.from_rotvec(np.stack([np.zeros(frames),0.1*np.sin(t.numpy()*0.03),np.zeros(frames)],1)).as_matrix(),dtype=torch.float32)
    Th=torch.stack([0.02*torch.sin(t*0.02),0.01*torch.cos(t*0.03),torch.full_like(t,0.03)],1)
    return {'pose':pose.flatten(1),'Rh':Rh,'Th':Th}


def dump_output(path, states, metadata):
    xyz=torch.stack([s['world_xyz'].detach().cpu() for s in states])
    N=xyz.shape[1]
    out={'schema_version':'1.0','frame_id':torch.arange(len(states)),
         'gaussian_id':torch.arange(N),'world_xyz':xyz,'units':'meter',
         'coordinate_system':'right-handed world; independent Rh/Th',
         'dtype':'float32','metadata':metadata}
    for key in states[0]:
        if key=='world_xyz': continue
        val=states[0][key]
        out[key]=torch.stack([s[key].detach().cpu() for s in states]) if isinstance(val,torch.Tensor) else val
    validate_output(out)
    torch.save(out,path)
    return file_hash(path)


def validate_output(out):
    x=out['world_xyz']
    if x.ndim!=3 or x.shape[-1]!=3 or not torch.isfinite(x).all():
        raise ValueError('Invalid world_xyz')
    for k in ['world_covariance','opacity','rgb','sh0','shN']:
        if isinstance(out.get(k),torch.Tensor) and not torch.isfinite(out[k]).all():
            raise ValueError('Non-finite '+k)
    if (out['opacity']<0).any() or (out['opacity']>1).any():
        raise ValueError('Invalid opacity')
    if len(torch.unique(out['gaussian_id'])) != x.shape[1]:
        raise ValueError('Invalid gaussian IDs')

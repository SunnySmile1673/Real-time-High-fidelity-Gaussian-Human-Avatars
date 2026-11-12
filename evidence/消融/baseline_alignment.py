"""Align non-innovative V11 operations to official MMLPHuman primitives.

No network weights, gate, temporal schedule, bank or quantizers are changed.
Only CPU input placement, deterministic frame-local reuse, FK and covariance
implementation are aligned. Call reset() at every new sequence.
"""
import collections,inspect,sys,textwrap,types
from pathlib import Path
import numpy as np
import torch
from scipy.spatial.transform import Rotation

class Alignment:
 def __init__(self,core,temporal,front,sequence,raw):
  baseline=Path('/root/autodl-tmp/code/baseline')
  if str(baseline) not in sys.path:sys.path.insert(0,str(baseline))
  from utils.smpl_utils import rigid_transform_numba
  from gsplat import quat_scale_to_covar_preci
  self.front=front;self.bone_cache=collections.OrderedDict();self.rotation_cache=collections.OrderedDict()
  self.cpu_sequence={k:torch.as_tensor(raw[k][:len(v)]) for k,v in sequence.items()}
  # This registers already-loaded input values only, never rotations or bones.
  self.cpu={}
  for k,v in sequence.items():
   for i in range(len(v)):
    self.cpu[v[i].data_ptr()]=raw[k][i]
    self.cpu[self.cpu_sequence[k][i].data_ptr()]=raw[k][i]
  BaseGate=temporal.InputGate;owner=self;device=front.a['_xyz'].device
  class OnlineInputGate(BaseGate):
   def __init__(self,*a,**kw):
    super().__init__(*a,**kw);self.gpu_inputs=collections.OrderedDict()
   def read(self,frame):
    cpu_values=super().read(frame)
    if frame not in self.gpu_inputs:
     values=tuple(v.to(device,non_blocking=True) for v in cpu_values)
     for cpu,gpu in zip(cpu_values,values):owner.cpu[gpu.data_ptr()]=owner.cpu[cpu.data_ptr()]
     self.gpu_inputs[frame]=values
     if len(self.gpu_inputs)>8:self.gpu_inputs.popitem(last=False)
    return self.gpu_inputs[frame]
  temporal.InputGate=OnlineInputGate
  joints=front.a['t_joints'].cpu().numpy();parents=front.a['joint_parents'].cpu().numpy();inverse=front.a['inverse_bind'].cpu().numpy()
  self.old_bones=front.bones;self.old_delta=temporal.rotation_delta
  def bones(instance,pose,rh,th):
   key=tuple(self.cpu[v.data_ptr()].ctypes.data for v in [pose,rh,th])
   if key not in self.bone_cache:
    instance.counts['bone_solve']+=1
    rotations=Rotation.from_rotvec(self.cpu[pose.data_ptr()].reshape(-1,3)).as_matrix().astype('float32')
    G=rigid_transform_numba(rotations,joints,parents)@inverse
    root=np.eye(4,dtype='float32');root[:3,:3]=self.cpu[rh.data_ptr()];root[:3,3]=self.cpu[th.data_ptr()]
    self.bone_cache[key]=torch.as_tensor(root[None]@G).to(front.a['_xyz'].device)
    if len(self.bone_cache)>8:self.bone_cache.popitem(last=False)
   return self.bone_cache[key]
  front.bones=types.MethodType(bones,front)
  def rotations(pose):
   key=self.cpu[pose.data_ptr()].ctypes.data
   if key not in self.rotation_cache:
    value=self.cpu[pose.data_ptr()].reshape(-1,3)[1:22]
    self.rotation_cache[key]=Rotation.from_rotvec(value.astype(np.float16).astype(np.float32)).as_matrix()
    if len(self.rotation_cache)>8:self.rotation_cache.popitem(last=False)
   return self.rotation_cache[key]
  def delta(current,anchor):
   cr,ar=rotations(current),rotations(anchor)
   value=Rotation.from_matrix(cr@ar.swapaxes(-1,-2)).as_rotvec().reshape(-1)
   return torch.as_tensor(value,dtype=current.dtype,device=current.device)
  temporal.rotation_delta=delta
  # Replace exactly the original local covariance construction, leaving all
  # pose-dependent basis/LBS/appearance equations and frozen parameters intact.
  old=core.Frontend.__call__;source=textwrap.dedent(inspect.getsource(old))
  needle='rot = quaternion_matrix(q)\n        local = rot @ torch.diag_embed(scale.square()) @ rot.transpose(-1,-2)'
  replacement='local = _baseline_covariance(q, scale)'
  assert source.count(needle)==1,'Unexpected canonical covariance source'
  def covariance(q,scale):
   return quat_scale_to_covar_preci(quats=torch.nn.functional.normalize(q,dim=-1),scales=scale,compute_preci=False)[0]
  env=dict(core.__dict__);env['_baseline_covariance']=covariance
  # Use the live module dictionary so the existing teacher-fallback prohibition
  # and all other installed equations remain active.
  core.__dict__['_baseline_covariance']=covariance
  exec(compile(source.replace(needle,replacement),'baseline_aligned_covariance','exec'),core.__dict__)
  core.Frontend.__call__=core.__dict__['__call__']
  self.old_frontend=old
 def reset(self):
  self.bone_cache.clear();self.rotation_cache.clear()

"""Static layout packing only; identical six independent trunk/head equations."""
import types,torch
def install_packed_components(net):
 original=net.components
 assert len(net.trunks)==6 and all(len(tr)==3 for tr in net.trunks)
 assert all(tr[0].in_features==63 and tr[0].out_features==192 and tr[2].out_features==128 for tr in net.trunks)
 with torch.no_grad():
  w0=torch.stack([tr[0].weight.detach() for tr in net.trunks]);b0=torch.stack([tr[0].bias.detach() for tr in net.trunks])
  w1=torch.stack([tr[2].weight.detach() for tr in net.trunks]);b1=torch.stack([tr[2].bias.detach() for tr in net.trunks])
  wh=torch.stack([head.weight.detach() for head in net.heads]);bh=torch.stack([head.bias.detach() for head in net.heads])
 def packed(self,pose):
  assert pose.shape==(63,)
  h=(torch.matmul(w0,pose)+b0).relu()
  h=torch.bmm(w1,h.unsqueeze(-1)).squeeze(-1)+b1
  shared=(torch.bmm(wh,h.unsqueeze(-1)).squeeze(-1)+bh)[self.part_ids]
  inp=torch.cat([self.summary(h)[self.part_ids],self.embedding.weight],-1)
  return h[self.part_ids],shared,self.gate(inp).squeeze(-1)
 result=types.MethodType(packed,net);net.components=result
 net.static_packed_weight_bytes=sum(x.numel()*x.element_size() for x in [w0,b0,w1,b1,wh,bh])
 return original,result

def install_static_all_on_forward(net,diagnostics=False):
 """Specialize the already supported all-on configuration; execute all 300 Adapters."""
 assert net.threshold is None and len(net.part_ids)==300
 assert len(net.trunks)==6 and all(len(tr)==3 for tr in net.trunks)
 original=net.forward
 with torch.no_grad():
  w0=torch.stack([tr[0].weight.detach() for tr in net.trunks]);b0=torch.stack([tr[0].bias.detach() for tr in net.trunks])
  w1=torch.stack([tr[2].weight.detach() for tr in net.trunks]);b1=torch.stack([tr[2].bias.detach() for tr in net.trunks])
  wh=torch.stack([head.weight.detach() for head in net.heads]);bh=torch.stack([head.bias.detach() for head in net.heads])
 def full(self,pose,dense_mask=False):
  assert self.threshold is None and pose.shape==(63,)
  h=(torch.matmul(w0,pose)+b0).relu();h=torch.bmm(w1,h.unsqueeze(-1)).squeeze(-1)+b1
  shared=(torch.bmm(wh,h.unsqueeze(-1)).squeeze(-1)+bh)[self.part_ids];selected=h[self.part_ids]
  residual=torch.einsum('aoh,ah->ao',self.w2,(torch.einsum('ahi,ai->ah',self.w1,selected)+self.b1).relu())+self.b2
  if diagnostics:
   H,D=self.w1.shape[1:];O=self.w2.shape[1]
   self.trace.append({'active_ids':list(range(300)),'adapter_count':300,'adapter_mac':300*(H*D+O*H),'adapter_weight_elements':300*(H*D+H+O*H+O),'accounting':'all-on specialization; all 300 Adapter tensors execute, no skipped-Adapter credit'})
  return shared+residual
 result=types.MethodType(full,net);net.forward=result
 net.static_packed_weight_bytes=sum(x.numel()*x.element_size() for x in [w0,b0,w1,b1,wh,bh])
 return original,result

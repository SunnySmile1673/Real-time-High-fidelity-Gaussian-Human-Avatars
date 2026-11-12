import hashlib
import json
import torch
from torch import nn

PROFILES={'smoke':([63,24,16],8),'safe':([63,256,256,128],64),
          'medium':([63,192,128],32),'aggressive':([63,128],16)}

def mlp(sizes):
    seq=[]
    for i in range(len(sizes)-1):
        seq.append(nn.Linear(sizes[i],sizes[i+1]))
        if i<len(sizes)-2: seq.append(nn.ReLU())
    return nn.Sequential(*seq)


class Student(nn.Module):
    def __init__(self, anchors, profile='medium', out_dim=30, part_ids=None):
        super().__init__()
        torch.manual_seed(20261021)
        sizes,hidden=PROFILES[profile]
        H=sizes[-1]
        self.profile=profile
        self.trunks=nn.ModuleList([mlp(sizes) for _ in range(6)])
        self.heads=nn.ModuleList([nn.Linear(H,out_dim) for _ in range(6)])
        self.w1=nn.Parameter(torch.randn(anchors,hidden,H)*0.02)
        self.b1=nn.Parameter(torch.zeros(anchors,hidden))
        self.w2=nn.Parameter(torch.randn(anchors,out_dim,hidden)*0.02)
        self.b2=nn.Parameter(torch.zeros(anchors,out_dim))
        self.summary=nn.Linear(H,16)
        self.embedding=nn.Embedding(anchors,4)
        self.gate=nn.Sequential(nn.Linear(20,8),nn.ReLU(),nn.Linear(8,1))
        self.register_buffer('part_ids',torch.arange(anchors)%6 if part_ids is None else part_ids.cpu())
        self.threshold=None
        self.trace=[]

    def components(self,pose):
        h=torch.stack([tr(pose) for tr in self.trunks])
        shared=torch.stack([head(h[i]) for i,head in enumerate(self.heads)])[self.part_ids]
        inp=torch.cat([self.summary(h)[self.part_ids],self.embedding.weight],-1)
        score=self.gate(inp).squeeze(-1)
        return h[self.part_ids],shared,score

    def adapter(self,selected,ids):
        # Weight gather occurs ONLY after active-ID compaction.
        return torch.einsum('aoh,ah->ao',self.w2[ids],
             (torch.einsum('ahi,ai->ah',self.w1[ids],selected[ids])+self.b1[ids]).relu())+self.b2[ids]

    def forward(self,pose,dense_mask=False):
        selected,shared,score=self.components(pose)
        active=torch.ones_like(score,dtype=torch.bool) if self.threshold is None else score>=self.threshold
        ids=active.nonzero().flatten()
        if dense_mask:
            allids=torch.arange(len(score),device=pose.device)
            return shared+self.adapter(selected,allids)*active[:,None]
        out=shared.clone()
        if len(ids): out[ids]+=self.adapter(selected,ids)
        H,D=self.w1.shape[1:]
        O=self.w2.shape[1]
        self.trace.append({'active_ids':ids.detach().cpu().tolist(),'adapter_count':len(ids),
                           'adapter_mac':len(ids)*(H*D+O*H),
                           'adapter_weight_elements':len(ids)*(H*D+H+O*H+O),
                           'accounting':'logical operations/weights, not measured DRAM traffic'})
        return out

    def identity(self):
        h=hashlib.sha256()
        for name,t in self.state_dict().items():
            h.update(name.encode());h.update(t.detach().cpu().numpy().tobytes())
        h.update(json.dumps({'threshold':self.threshold,'profile':self.profile}).encode())
        return h.hexdigest()


def train_student(net,poses,labels=None,epochs=80):
    # Teacher tensors, if present, were exported by a separate baseline process.
    before=net.identity()
    if labels is not None:
        opt=torch.optim.Adam([p for n,p in net.named_parameters() if not n.startswith(('summary.','embedding.','gate.'))],lr=0.003)
        for epoch in range(epochs):
            loss=0
            for idx in torch.randperm(len(poses),device=poses.device)[:16]:
                h,s,_=net.components(poses[idx])
                ids=torch.arange(len(net.part_ids),device=poses.device)
                loss=loss+(s+net.adapter(h,ids)-labels[idx]).square().mean()
            opt.zero_grad(); (loss/16).backward();opt.step()
    # Actual supervised gate fitting: log(1+L2 residual).
    hs,ys=[],[]
    with torch.no_grad():
        for pose in poses:
            h,_,_=net.components(pose)
            ids=torch.arange(len(net.part_ids),device=pose.device)
            hs.append(h.detach())
            ys.append(torch.log1p(net.adapter(h,ids).norm(dim=-1)).detach())
    hs,ys=torch.stack(hs),torch.stack(ys)
    opt=torch.optim.Adam(list(net.summary.parameters())+list(net.embedding.parameters())+list(net.gate.parameters()),lr=0.005)
    for _ in range(100):
        inp=torch.cat([net.summary(hs),net.embedding.weight[None].expand(len(hs),-1,-1)],-1)
        pred=net.gate(inp).squeeze(-1)
        loss=(pred-ys).square().mean()
        opt.zero_grad();loss.backward();opt.step()
    with torch.no_grad():
        scores=torch.stack([net.components(p)[2] for p in poses])
        thresholds={str(rate):float(torch.quantile(scores,rate)) for rate in [0.,0.1,0.25,0.5]}
        mse=float((torch.stack([net.components(p)[2] for p in poses])-ys).square().mean())
    return {'initial_identity':before,'trained_identity':net.identity(),'gate_training_mse':mse,
            'thresholds':thresholds,'distillation_epochs':epochs if labels is not None else 0,
            'distillation_status':'synthetic engineering only' if labels is None else 'development fit to separate teacher export; real quality unvalidated'}

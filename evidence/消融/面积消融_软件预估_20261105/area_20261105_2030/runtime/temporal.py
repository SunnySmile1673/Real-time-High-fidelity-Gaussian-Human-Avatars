"""Source schedule: FusedRenderer.step, historical K10 robust fusion.
CPU/GPU arithmetic is floating point with explicit low-bit storage simulation.
"""
import numpy as np
import torch
from scipy.spatial.transform import Rotation


class InputGate:
    def __init__(self,sequence,lookahead=6):
        self.sequence=sequence
        self.lookahead=lookahead
        self.current=-1
        self.max_read=-1
        self.reads=[]

    def read(self,frame):
        if frame<0 or frame>=len(self.sequence['pose']) or frame>self.current+self.lookahead:
            raise RuntimeError('Input gate rejected unavailable future frame')
        self.max_read=max(self.max_read,frame)
        self.reads.append((self.current,frame))
        return tuple(self.sequence[k][frame] for k in ['pose','Rh','Th'])


def rotation_delta(current,anchor):
    c=current.detach().cpu().numpy().reshape(-1,3)[1:22]
    a=anchor.detach().cpu().numpy().reshape(-1,3)[1:22]
    # Source caches raw pose63 in FP16 before computing SO(3) relative rotation.
    cr=Rotation.from_rotvec(c.astype(np.float16).astype(np.float32)).as_matrix()
    ar=Rotation.from_rotvec(a.astype(np.float16).astype(np.float32)).as_matrix()
    d=Rotation.from_matrix(cr @ ar.swapaxes(-1,-2)).as_rotvec().reshape(-1)
    return torch.as_tensor(d,dtype=current.dtype,device=current.device)


def quantize(x,bits,scale,offset=0,signed=True):
    qmin,qmax=(-(1<<(bits-1)),(1<<(bits-1))-1) if signed else (0,(1<<bits)-1)
    raw=torch.round((x-offset)/scale)
    sat=int(((raw<qmin)|(raw>qmax)).sum())
    return raw.clamp(qmin,qmax).to(torch.int32),sat


def pack_int4(q):
    flat=q.flatten().to(torch.int64)
    if (flat < -8).any() or (flat > 7).any(): raise ValueError('int4 overflow')
    if len(flat)%2: flat=torch.cat([flat,flat.new_zeros(1)])
    u=flat & 15
    return (u[0::2] | (u[1::2]<<4)).to(torch.uint8)


def unpack_int4(p,shape):
    flat=torch.stack([p & 15,p>>4],1).flatten().to(torch.int32)
    flat=torch.where(flat>=8,flat-16,flat)
    return flat[:int(np.prod(shape))].reshape(shape)


def bone_move(xyz,oldbones,newbones,weights):
    topw,top=weights.topk(2,dim=1)
    rel=newbones @ torch.linalg.inv(oldbones)
    one=torch.cat([xyz,torch.ones_like(xyz[:,:1])],1)
    moved=torch.einsum('nij,nj->ni',rel[top[:,0]],one)[:,:3]
    # Historical world.boundary_mask: lowest ambiguity quartile, inclusive ties.
    ambiguity=topw[:,0]-topw[:,1]
    ids=(ambiguity<=torch.quantile(ambiguity,0.25)).nonzero().flatten()
    if len(ids):
        other=torch.einsum('nij,nj->ni',rel[top[ids,1]],one[ids])[:,:3]
        alpha=(topw[ids,0]/topw[ids].sum(1)).unsqueeze(1)
        moved[ids]=alpha*moved[ids]+(1-alpha)*other
    return moved


def fit_residual(front,seq,bits=4):
    a=front.a
    N=len(a['_xyz'])
    device=a['_xyz'].device
    frames=len(seq['pose'])
    with torch.no_grad():
        states=[];bones=[]
        for i in range(frames):
            p,r,t=(seq[k][i] for k in ['pose','Rh','Th'])
            states.append(front(p,r,t)['world_xyz'])
            bones.append(front.bones(p,r,t).half().float())
        states=torch.stack(states)
        f=seq['pose'][:,3:66].half().float()
        # Actual four-cluster fit on training data, never evaluation frames.
        jointmap=torch.tensor([0,4,5,0,4,5,0,4,5,0,4,5,1,2,3,1,2,3,2,3,2,3,2,3],device=device)
        jointids=a['_weights'].argmax(1)
        part_ids=torch.where(jointids<24,jointmap[jointids.clamp_max(23)],1)
        groups=[[2,5,8,11],[11,14],[12,15,17,19],[13,16,18,20],[0,3,6,9],[1,4,7,10]]
        masks=torch.zeros(6,63,device=device)
        for p,group in enumerate(groups):
            masks[p,[3*j+c for j in group for c in range(3)]]=1
        centers=torch.stack([f[torch.linspace(0,frames-1,4,device=device).long()]*mask for mask in masks])
        for p in range(6):
            pf=f*masks[p]
            for _ in range(12):
                ids=torch.cdist(pf,centers[p]).argmin(1)
                for q in range(4):
                    if (ids==q).any():centers[p,q]=pf[ids==q].mean(0)
        xs=[];ys=[];anchors=[]
        for t in range(frames):
            for anchor in sorted(set([max(0,(t//10)*10),min(frames-1,(t//10+1)*10)])):
                if anchor==t:continue
                x=rotation_delta(seq['pose'][t],seq['pose'][anchor])
                y=states[t]-bone_move(states[anchor].half().float(),bones[anchor],bones[t],a['_weights'])
                xs.append(x);ys.append(y);anchors.append(anchor)
        bank=torch.zeros(4,N,63,3,device=device)
        X,Y=torch.stack(xs),torch.stack(ys)
        dmax=X.abs().amax(0)
        for p in range(6):
            gids=(part_ids==p).nonzero().flatten()
            if not len(gids):continue
            dims=masks[p].nonzero().flatten()
            xp=X[:,dims]
            delta_scale=dmax[dims].clamp_min(1e-5)/511
            xq,_=quantize(xp,10,delta_scale)
            xp=xq*delta_scale
            assignments=torch.cdist(f[anchors]*masks[p],centers[p]).argmin(1)
            def ridge(x,y):
                c=torch.linalg.solve(x.T@x+0.0005*torch.eye(len(dims),device=device),x.T@y.flatten(1))
                return c.reshape(len(dims),len(gids),3).permute(1,0,2)
            fallback=ridge(xp,Y[:,gids])
            for q in range(4):
                chosen=assignments==q
                fitted=ridge(xp[chosen],Y[chosen][:,gids]) if int(chosen.sum())>=max(12,2*len(dims)) else fallback
                # Explicit indices preserve Gaussian identity and part dimensions.
                bank[q,gids[:,None],dims[None,:],:]=fitted
        scale=bank.abs().amax().clamp_min(1e-8)/((1<<(bits-1))-1)
        qbank,sat=quantize(bank,bits,scale)
        lo=states.amin((0,1))-0.1
        hi=states.amax((0,1))+0.1
        result={'frontend_identity':front.network.identity(),'residual_bits':bits,
                'bank_q':qbank.to(torch.int8),'bank_scale':scale,'centers':centers,
                'part_ids':part_ids,'part_masks':masks,
                'delta_scale':dmax.clamp_min(1e-5)/511,'xyz_lo':lo,
                'xyz_scale':((hi-lo)/65535).clamp_min(1e-9),'fit_frames':frames,
                'nonzero_coefficients':int((qbank!=0).sum()),'saturation_fit':sat,
                'status':'development fit; six source-defined pose parts, four clusters; padded63 storage',
                'boundary_policy':'source ambiguity bottom quartile, inclusive ties; top2 normalized blend'}
        if bits==4:
            result['packed_int4']=pack_int4(qbank)
            assert torch.equal(unpack_int4(result['packed_int4'],qbank.shape),qbank)
        return result


class Temporal:
    def __init__(self,front,seq,bank,k=10,lookahead=6):
        if k not in (1,2,4,6,8,10):raise ValueError('Unsupported K')
        if k>1 and lookahead < int(np.ceil(k/2+1)):raise ValueError('Lookahead incompatible with fusion schedule')
        if bank['frontend_identity']!=front.network.identity():raise ValueError('Residual bank frontend identity mismatch')
        self.front,self.bank,self.k=front,bank,k
        self.gate=InputGate(seq,lookahead)
        self.cache={};self.trace=[];self.predicted=0;self.saturation=0

    def reset(self):
        self.cache.clear();self.trace.clear();self.predicted=0;self.saturation=0
        self.gate.current=-1;self.gate.max_read=-1;self.gate.reads.clear()

    def anchor(self,t):
        if t not in self.cache:
            p,r,th=self.gate.read(t)
            state=self.front(p,r,th)
            self.cache[t]={'state':state,'pose':p,'bones':self.front.bones(p,r,th).half().float()}
        return self.cache[t]

    def prediction(self,anchor,current):
        p,r,th=current
        b=self.bank
        bones=self.front.bones(p,r,th).half().float()
        xyz=bone_move(anchor['state']['world_xyz'].half().float(),anchor['bones'],bones,self.front.a['_weights'])
        d=rotation_delta(p,anchor['pose'])
        q,sat=quantize(d,10,b['delta_scale']);self.saturation+=sat
        delta=q*b['delta_scale']
        ap=anchor['pose'][3:66].half().float()
        dist=torch.linalg.vector_norm(ap[None,None]*b['part_masks'][:,None]-b['centers'],dim=-1)
        vals,ids=dist.topk(2,largest=False)
        w=1/vals.clamp_min(1e-7);w=w/w.sum(1,keepdim=True)
        gids=torch.arange(len(xyz),device=xyz.device)
        near=ids[b['part_ids']];blend=w[b['part_ids']]
        coeff=(b['bank_q'][near[:,0],gids].float()*blend[:,0,None,None]+
               b['bank_q'][near[:,1],gids].float()*blend[:,1,None,None])*b['bank_scale']
        return xyz+torch.einsum('d,ndc->nc',delta,coeff)

    def step(self,t):
        if t!=self.gate.current+1:raise ValueError('Frame discontinuity: reset before restart')
        self.gate.current=t
        prev=(t//self.k)*self.k;nxt=prev+self.k;h=t-prev
        last=len(self.gate.sequence['pose'])-1
        refs=[]
        if h==0:
            result={**self.anchor(prev)['state']};refs=[prev];kind='full'
        else:
            current=self.gate.read(t)
            if nxt>last or h<self.k/2-1:
                xyz=self.prediction(self.anchor(prev),current);refs=[prev]
            elif abs(h-self.k/2)<=1:
                xyz=(1-h/self.k)*self.prediction(self.anchor(prev),current)+(h/self.k)*self.prediction(self.anchor(nxt),current);refs=[prev,nxt]
            else:
                xyz=self.prediction(self.anchor(nxt),current);refs=[nxt]
            q,sat=quantize(xyz,16,self.bank['xyz_scale'],self.bank['xyz_lo'],False)
            self.saturation+=sat
            result={**self.anchor(prev)['state'],'world_xyz':q*self.bank['xyz_scale']+self.bank['xyz_lo']}
            self.predicted+=1;kind='predicted'
        self.trace.append({'frame_id':t,'kind':kind,'temporal_anchor_frames':refs,'max_read_frame':self.gate.max_read,'allowed_max':min(t+self.gate.lookahead,last)})
        self.cache={i:a for i,a in self.cache.items() if i>=prev}
        return result

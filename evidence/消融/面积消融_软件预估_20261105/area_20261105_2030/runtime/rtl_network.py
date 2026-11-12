"""Production M04 binary-weight, FP16/BFP, four-accumulator-tree CPU model."""
from pathlib import Path
import numpy as np,json
F=np.float32

def block_encode(x,layer):
    x=x.copy().astype('float32')
    if layer in [0,4,6]:x=np.maximum(x,F(0))
    shape=x.shape;pad=(-shape[-1])%8
    z=np.pad(x,[(0,0)]*(x.ndim-1)+[(0,pad)]).reshape(*shape[:-1],-1,8)
    b=z.view('uint32');mag=b&0x7fffffff;exp=(b>>23)&255
    maxmag=mag.max(-1,keepdims=True)
    em=exp.max(-1,keepdims=True).astype('int32')
    emin=np.where(mag!=0,exp,254).min(-1,keepdims=True).astype('int32')
    scale=np.ldexp(np.ones_like(z[...,0:1]),em-141)
    quant=np.rint(z/scale)
    overflow=np.max(np.abs(quant),-1,keepdims=True)>32767
    em=em+overflow;scale=np.ldexp(np.ones_like(scale),em-141)
    compact=(maxmag!=0)&(maxmag<=0x477fe000)&(emin>=113)&(em<=142)&((em-emin)<=4)
    if layer==5:compact[:]=False
    result=np.where(compact,np.rint(z/scale)*scale,z.astype('float16').astype('float32'))
    return result.reshape(*shape[:-1],-1)[...,:shape[-1]]

def coeff_encode(x):
    b=x.astype('float32').view('uint32');sgn=b>>31
    e=((b>>23)&255).astype('int32')-127+10
    m=(b&0x7fffff)|np.where((b&0x7f800000)!=0,0x800000,0).astype('uint32')
    shift=np.where(e>0,17,18-e).clip(1,63).astype('uint64')
    mm=m.astype('uint64');v=mm>>shift;rem=mm&((np.uint64(1)<<shift)-np.uint64(1))
    half=np.uint64(1)<<(shift-np.uint64(1))
    v+=((rem>half)|((rem==half)&((v&1)!=0))).astype('uint64')
    sub=e<=0;en=np.where(sub,np.where((v&64)!=0,1,0),e)
    carry=(~sub)&((v&128)!=0);v=np.where(carry,v>>np.uint64(1),v);en=en+carry
    mant=(v&63).astype('uint32')
    normal=((sgn<<31)|((en-10+127).astype('uint32')<<23)|(mant<<17)).view('float32')
    subval=np.ldexp(mant.astype('float32'),-15)*np.where(sgn!=0,F(-1),F(1))
    return np.where(en==0,subval,normal).astype('float32')

class Network:
    def __init__(self,folder):
        folder=Path(folder);self.raw=(folder/'network_model.bin').read_bytes()
        meta=(folder/'network_meta.bin').read_bytes()
        self.part=np.frombuffer(meta[64:364],dtype='uint8').astype('int64')
        self.embedding=np.frombuffer(meta[512:2912],dtype='<f2').astype('float32').reshape(300,4)
        self.threshold=np.frombuffer(meta[32:34],dtype='<f2').astype('float32')[0]
        self.layers={}
        for part in range(6):
            for layer,offset,nout,groups in [(0,4096+part*86752,192,8),(1,4096+part*86752+24960,128,24),
                    (2,4096+part*86752+74368,30,16),(3,4096+part*86752+82624,16,16)]:
                self.layers[(layer,part)]=self.load(offset,nout,groups)
        self.layers[(4,0)]=self.load(524608,8,3)
        self.layers[(5,0)]=self.load(525008,1,1)
        for anchor in range(300):
            self.layers[(6,anchor)]=self.load(525152+anchor*12944,40,16)
            self.layers[(7,anchor)]=self.load(525152+anchor*12944+10320,30,5)
        self.last_scores=None;self.last_ids=None
    def load(self,offset,nout,groups):
        blocks=(nout+7)//8;words=groups*8+1
        a=np.frombuffer(self.raw,dtype='<f2',count=blocks*words*8,offset=offset-4096).astype('float32').reshape(blocks,words,8)
        return a[:,:-1].reshape(blocks,8,groups,8).reshape(blocks*8,groups,8),a[:,-1].reshape(-1),nout
    def layer(self,x,layer,identity):
        w,b,nout=self.layers[(layer,identity)];G=w.shape[1]
        z=np.pad(np.asarray(x,F),(0,G*8-len(x))).reshape(G,8)
        prod=(w*z[None]).astype('float32')
        s=(prod[:,:,0]+prod[:,:,1]).astype('float32')
        s=(s+(prod[:,:,2]+prod[:,:,3]).astype('float32')).astype('float32')
        t=(prod[:,:,4]+prod[:,:,5]).astype('float32')
        t=(t+(prod[:,:,6]+prod[:,:,7]).astype('float32')).astype('float32')
        sums=(s+t).astype('float32');acc=np.zeros((len(w),4),'float32')
        for g in range(G):acc[:,g%4]=(acc[:,g%4]+sums[:,g]).astype('float32')
        v=((acc[:,0]+acc[:,1]).astype('float32')+(acc[:,2]+acc[:,3]).astype('float32')).astype('float32')
        v=(v+b).astype('float32')[:nout]
        return v if layer==5 else block_encode(v,layer)
    def __call__(self,features):
        f=np.asarray(features,dtype='float16').astype('float32');hidden=[];heads=[];summary=[]
        for part in range(6):
            h=self.layer(self.layer(f,0,part),1,part)
            hidden.append(h);heads.append(self.layer(h,2,part));summary.append(self.layer(h,3,part))
        heads=np.asarray(heads);out=coeff_encode(heads[self.part]);scores=[];active=[]
        for anchor in range(300):
            inp=np.r_[summary[self.part[anchor]],self.embedding[anchor]].astype('float32')
            score=self.layer(self.layer(inp,4,0),5,0)[0];scores.append(score)
            if score>=self.threshold:active.append(anchor)
        for anchor in active:
            h=self.layer(hidden[self.part[anchor]],6,anchor)
            adapter=self.layer(h,7,anchor)
            out[anchor]=coeff_encode((heads[self.part[anchor]]+adapter).astype('float32'))
        self.last_scores=np.asarray(scores,'float32');self.last_ids=np.asarray(active,'int64')
        return out

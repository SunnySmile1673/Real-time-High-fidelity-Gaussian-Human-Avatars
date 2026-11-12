"""Scalar port of production P12 M05 kernel, for independent trace validation."""
import json,struct
from pathlib import Path
import numpy as np
F=np.float32
def bits(x):return struct.unpack('<I',struct.pack('<f',float(x)))[0]
def value(x):return F(struct.unpack('<f',struct.pack('<I',int(x)))[0])
def half(x):return np.array([x],dtype=np.uint16).view(np.float16).astype(np.float32)[0]
def quant(x,m):
    b=bits(x);s=23-m
    if b&0x7f800000==0x7f800000:return F(x)
    return value((b+((1<<(s-1))-1)+((b>>s)&1))&~((1<<s)-1)) if s else F(x)
def mul(x,y,m):
    x,y=quant(x,m),quant(y,m)
    # Exact product of the narrowed significands, with one native-width rounding.
    d=struct.unpack('<Q',struct.pack('<d',float(x)*float(y)))[0];s=52-m
    d=(d+((1<<(s-1))-1)+((d>>s)&1))&~((1<<s)-1)
    return F(struct.unpack('<d',struct.pack('<Q',d))[0])
def add(x,y):return F(F(x)+F(y))
def abc(h):
    e=(h>>10)&31;v=(h&1023)>>4;tail=h&15
    if e==31:
        if h&1023:v=32
    else:
        v+=int(tail>8 or (tail==8 and v&1))
        if v&64:e+=1
    return half(((h>>15)<<15)|((e&31)<<10)|((v&63)<<4))
LUT=json.loads((Path(__file__).parent/'rtl_exp_lut.json').read_text())
def kernel(param,pixel_x,pixel_y):
    mu=value((param&((1<<23)-1))<<9);mv=value(((param>>23)&((1<<23)-1))<<9)
    a,b,c=[abc((param>>s)&65535) for s in [46,62,78]]
    opacity=half((param>>94)&65535)
    dx=add(F(pixel_x+.5),-mu);dy=add(F(pixel_y+.5),-mv)
    p0=mul(mul(a,dx,10),dx,10);p1=mul(mul(b,dx,10),dy,10);p2=mul(mul(c,dy,10),dy,10)
    q=add(add(p0,p1),p2);negative=q<0;cut=q>=2048
    qe=F(0) if negative or cut else q
    z=F(qe*value(0x3fb8aa3b));n=int(np.floor(z));f=add(z,-F(n))
    ff=F(f*256);idx=min(255,int(np.floor(ff)));t=add(ff,-F(np.floor(ff)))
    word=LUT[idx];base=half(word&65535);slope=half(word>>16)
    ef=add(base,mul(slope,t,12));raw=mul(ef,opacity,12)
    scaled=F(np.ldexp(raw,-n)) if n<=255 else F(0)
    clipped=min(scaled,value(0x3f7c0000));low=clipped<value(0x3b808081)
    rb=bits(raw);e=((rb>>23)&255)+1920-n;m=(rb&0x7fffff)|(0x800000 if rb&0x7f800000 else 0)
    shift=18 if e>0 else 19-e
    v=m>>shift if 0<=shift<64 else 0
    if 0<shift<64:
        rem=m&((1<<shift)-1);v+=rem>(1<<(shift-1)) or (rem==(1<<(shift-1)) and v&1)
    if e<=0:
        e=0
        if v&32:e=1
    elif v&64:v>>=1;e+=1
    code=min(0xffdf,(e<<5)|(v&31))
    if negative or cut or not rb&0x7fffffff or n>4096:code=0
    return bits(q),code,int(negative),int(low)

def validate(data):
    errors=[]
    for i,row in enumerate(data['vectors']):
        actual=kernel(int(row['param'],16),row['x'],row['y'])
        if tuple(row['expected'])!=actual:errors.append({'row':i,'got':actual,'expected':row['expected']})
    return {'vectors':len(data['vectors']),'exact_matches':len(data['vectors'])-len(errors),'mismatches':errors[:12]}

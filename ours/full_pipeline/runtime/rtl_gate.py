"""Integer port of production T3_Q500 m09_subtile_gate, not a new gate rule."""
import numpy as np
from numba import njit

@njit
def abc_pack(h):
    e=(h>>10)&31;v=(h&1023)>>4;tail=h&15
    if e==31:
        if h&1023:v=32
    else:
        v+=tail>8 or (tail==8 and (v&1)!=0)
        if v&64:e+=1
    return ((h>>15)<<11)|((e&31)<<6)|(v&63)

@njit
def abc_q20(h):
    p=abc_pack(h);e=(p>>6)&31;m=p&63
    if e==31:return 0
    if e:m=(m|64)<<(e-1)
    return -m if p&2048 else m

@njit
def half_q4(h):
    e=(h>>10)&31;m=(h&1023)|(1024 if e else 0);n=21-e if e else 20
    if n<=0:v=m<<(-n);lost=False
    elif n>=32:v=0;lost=m!=0
    else:v=m>>n;lost=(m&((1<<n)-1))!=0
    return -(v+(1 if lost else 0)) if h&32768 else v

@njit
def gate_one(x,y,ah,bh,ch,oh,ox,oy,W,H):
    a=abc_q20(ah);b=abc_q20(bh);c=abc_q20(ch)
    cx=ox*16+64-half_q4(x);cy=oy*16+64-half_q4(y)
    ex=(x>>10)&31;ey=(y>>10)&31
    px=(1<<(ex-21) if ex>=21 else 1)+2
    py=(1<<(ey-21) if ey>=21 else 1)+2
    hx=56+px+((abs(cx)+192+px)>>10)+2
    hy=56+py+((abs(cy)+192+py)>>10)+2
    mx=abs(cx)+128+hx;my=abs(cy)+128+hy
    legal=(W>0 and H>0 and W<=4096 and H<=4096 and ox<W and oy<H
        and (x&32767)<=27648 and (y&32767)<=27648
        and ((ah>>10)&31)!=31 and ((bh>>10)&31)!=31 and ((ch>>10)&31)!=31
        and (ah&32767)<=19456 and (bh&32767)<=19456 and (ch&32767)<=19456
        and (not ah&32768 or not ah&32767) and (not ch&32768 or not ch&32767)
        and not oh&32768 and oh<=15360 and a>=0 and c>=0
        and a<=16777216 and c<=16777216 and abs(b)<=16777216
        and mx<=131072 and my<=131072)
    if not legal or (a*c*4<b*b):return 15,0
    sx=(a*mx+4095)>>12;sc=(c*my+4095)>>12;sb=(abs(b)*mx+4095)>>12
    ta=(a*cx)>>12;tb=(b*cx)>>12;tc=(c*cy)>>12
    supper=sx*mx+sb*my+sc*my
    gx0=2*ta+((b*cy)>>12);gy0=tb+2*tc
    qbase=ta*cx+tb*cy+tc*cy
    fixed_error=abs(cx)+2*abs(cy)+768+5*(hx+hy)
    mask=0
    for block in range(4):
        bx=block&1;by=block>>1;dx=cx+128*bx;dy=cy+128*by
        gx=gx0+(a>>4)*bx+(b>>5)*by;gy=gy0+(b>>5)*bx+(c>>4)*by
        qc=qbase+(gx0*128+a*4)*bx+(gy0*128+c*4)*by+(b*4 if block==3 else 0)
        nearx=max(abs(dx)-hx,0);neary=max(abs(dy)-hy,0)
        farx=abs(dx)+hx;fary=abs(dy)+hy
        low=qc-abs(gx)*hx-abs(gy)*hy-fixed_error-((supper+511)>>9)-512
        ia=(a*nearx)>>12;ic=(c*neary)>>12;ib=(abs(b)*farx+4095)>>12
        interval=ia*nearx+ic*neary-ib*fary-((supper+511)>>9)-512
        if low<327680 and interval<327680:mask|=1<<block
    return mask,1

@njit
def gate_lists(params,offsets,ids,W,H):
    out=np.empty(len(ids),np.uint8);legal=0;TW=(W+15)//16
    for tile in range(len(offsets)):
        end=offsets[tile+1] if tile+1<len(offsets) else len(ids)
        for i in range(offsets[tile],end):
            g=ids[i];p=params[g]
            out[i],valid=gate_one(int(p[0]),int(p[1]),int(p[2]),int(p[3]),int(p[4]),int(p[5]),
                (tile%TW)*16,(tile//TW)*16,W,H)
            legal+=valid
    return out,legal

def validate(vectors):
    failed=[]
    for j,v in enumerate(vectors):
        got,_=gate_one(*v['params'],v['ox'],v['oy'],v['W'],v['H'])
        if got!=v['mask']:failed.append([j,int(got),v['mask']])
    assert not failed,failed[:10]
    return {'vectors':len(vectors),'exact_keep_mask_matches':len(vectors)}

"""Common unfused projection-equation accounting; not GPU instruction counters."""
def account(e,torch,state,view,K,W,H):
    p=state['world_xyz'];S=state['world_covariance'];R=view[0,:3,:3];t=view[0,:3,3];k=K[0]
    meter=e.Counter()
    with meter:
        cp=p@R.T+t
        cs=R[None]@S@R.T[None]
        x,y,z=cp.unbind(-1);fx,fy,cx,cy=k[0,0],k[1,1],k[0,2],k[1,2]
        px=x/z;py=y/z
        xy=torch.stack([fx*px+cx,fy*py+cy],-1)
        rx=px.clamp(-cx/fx-.3*W/(2*fx),(W-cx)/fx+.3*W/(2*fx))
        ry=py.clamp(-cy/fy-.3*H/(2*fy),(H-cy)/fy+.3*H/(2*fy))
        J=torch.zeros((len(p),2,3),device=p.device)
        J[:,0,0]=fx/z;J[:,0,2]=-fx*rx/z
        J[:,1,1]=fy/z;J[:,1,2]=-fy*ry/z
        S2=J@cs@J.transpose(-1,-2)
        S2[:,0,0]=S2[:,0,0]+.3;S2[:,1,1]=S2[:,1,1]+.3
        det=(S2[:,0,0]*S2[:,1,1]-S2[:,0,1]*S2[:,1,0]).clamp_min(1e-10)
        conic=torch.stack([S2[:,1,1]/det,-(S2[:,0,1]+S2[:,1,0])*.5/det,S2[:,0,0]/det],-1)
        b=(S2[:,0,0]+S2[:,1,1])*.5
        radius=(3*(b+(b.square()-det).clamp_min(.01).sqrt()).sqrt()).ceil()
    assert not meter.unknown,dict(meter.unknown)
    return dict(ops=meter.total,mac=meter.mac,by_op=dict(meter.by_op),gaussians=len(p),
        scope='all-N common projection/covariance/conic/radius equations; analytical shape model; comparisons/indexing excluded',
        SH0_color_ops=9*len(p),RGB8_clamp_multiply_ops=6*W*H,
        RGB8_integer_conversions=3*W*H)

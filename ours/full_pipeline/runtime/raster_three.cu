#include <torch/extension.h>
#include <ATen/cuda/CUDAContext.h>
#include <c10/cuda/CUDAException.h>
#include <cuda_fp16.h>
#include "rtl_exp_lut.cuh"

__device__ float rq(float a,int m){
    unsigned b=__float_as_uint(a);int s=23-m;
    if((b&0x7f800000)==0x7f800000)return a;
    return __uint_as_float((b+((1u<<(s-1))-1)+((b>>s)&1))&~((1u<<s)-1));
}
__device__ float rm(float a,float b,int m){
    a=rq(a,m);b=rq(b,m);unsigned long long u=__double_as_longlong((double)a*(double)b);
    int s=52-m;u=(u+((1ull<<(s-1))-1)+((u>>s)&1))&~((1ull<<s)-1);
    return (float)__longlong_as_double(u);
}
__device__ float hp(unsigned h){return __half2float(__ushort_as_half(h));}
__device__ unsigned e11(float raw,int n){
    unsigned rb=__float_as_uint(raw);int e=((rb>>23)&255)+1920-n;
    unsigned long long mag=(rb&0x7fffff)|((rb&0x7f800000)?0x800000:0);
    int s=e>0?18:19-e;unsigned long long v=(s>=0&&s<64)?mag>>s:0;
    if(s>0&&s<64){auto rem=mag&((1ull<<s)-1),h=1ull<<(s-1);v+=rem>h||(rem==h&&(v&1));}
    if(e<=0){e=0;if(v&32)e=1;}else if(v&64){v>>=1;++e;}
    unsigned code=min(0xffdfu,(unsigned)((e<<5)|(v&31)));
    return (!(rb&0x7fffffff)||n>4096)?0:code;
}
__device__ float e11value(unsigned code){
    int e=(code>>5)-1920;
    if(e<=0)return 0.f;
    return __uint_as_float((e<<23)|((code&31)<<18));
}
__device__ void eval_kernel(const float*p,float x,float y,float &q,unsigned &code,int &neg,int &low){
    float dx=__fadd_rn(x,-p[0]),dy=__fadd_rn(y,-p[1]);
    float p0=rm(rm(p[2],dx,10),dx,10),p1=rm(rm(p[3],dx,10),dy,10),p2=rm(rm(p[4],dy,10),dy,10);
    q=__fadd_rn(__fadd_rn(p0,p1),p2);neg=q<0.f;bool cut=q>=2048.f;
    float z=__fmul_rn((neg||cut)?0.f:q,__uint_as_float(0x3fb8aa3b));
    int n=(int)floorf(z);float f=__fadd_rn(z,-(float)n),ff=__fmul_rn(f,256.f);
    int idx=min(255,(int)floorf(ff));float t=__fadd_rn(ff,-floorf(ff));
    unsigned word=rtl_exp_lut[idx];float ef=__fadd_rn(hp(word&65535),rm(hp(word>>16),t,12));
    float raw=rm(ef,p[5],12),scaled=n<=255?ldexpf(raw,-n):0.f;
    low=fminf(scaled,__uint_as_float(0x3f7c0000))<__uint_as_float(0x3b808081);
    code=(neg||cut)?0:e11(raw,n);
}
__global__ void validate_kernel(const float*p,const int*xy,int n,int*out){
    int i=blockIdx.x*blockDim.x+threadIdx.x;if(i>=n)return;
    float q;unsigned code;int neg,low;eval_kernel(p+i*6,xy[i*2]+.5f,xy[i*2+1]+.5f,q,code,neg,low);
    out[i*4]=__float_as_int(q);out[i*4+1]=code;out[i*4+2]=neg;out[i*4+3]=low;
}
__global__ void raster(const float*p,const int*off,const int*ids,const unsigned char*mask,const float*colors,float*rgb,float stop,
    int n,int W,int H,int TW,int TH,int64_t*counts,float*alpha){
    int pix=blockIdx.x*blockDim.x+threadIdx.x;if(pix>=W*H)return;
    int x=pix%W,y=pix/W,tile=(y/16)*TW+x/16,sub=((y&15)>=8)*2+((x&15)>=8);
    int begin=off[tile],end=tile+1<TW*TH?off[tile+1]:n;
    int64_t tests=0,passes=0,contrib=0,stopped=0,gate_skips=0;float T=1.f;float C[3]={0.f,0.f,0.f};
    for(int j=begin;j<end;++j){
        if(!(mask[j]&(1<<sub))){++gate_skips;continue;}
        ++tests;float q;unsigned code;int neg,low;
        eval_kernel(p+ids[j]*6,x+.5f,y+.5f,q,code,neg,low);
        if(neg||low)continue;
        ++passes;float a=e11value(code),nt=rm(T,__fadd_rn(1.f,-a),12);
        if(nt<=stop){stopped=1;break;}
        ++contrib;float w=rm(T,a,12);for(int k=0;k<3;++k)C[k]=__fadd_rn(C[k],rm(w,colors[ids[j]*3+k],12));T=nt;
    }
    counts[pix*5]=tests;counts[pix*5+1]=passes;counts[pix*5+2]=contrib;
    counts[pix*5+3]=stopped;counts[pix*5+4]=gate_skips;alpha[pix]=__fadd_rn(1.f,-T);for(int k=0;k<3;++k)rgb[pix*3+k]=fminf(1.f,fmaxf(0.f,__fadd_rn(C[k],T)));
}
torch::Tensor validate(torch::Tensor p,torch::Tensor xy){
    auto out=torch::empty({p.size(0),4},p.options().dtype(torch::kInt32));
    validate_kernel<<<(p.size(0)+255)/256,256,0,at::cuda::getCurrentCUDAStream()>>>(p.data_ptr<float>(),xy.data_ptr<int>(),p.size(0),out.data_ptr<int>());
    C10_CUDA_KERNEL_LAUNCH_CHECK();return out;
}
std::vector<torch::Tensor> count(torch::Tensor p,torch::Tensor off,torch::Tensor ids,torch::Tensor masks,torch::Tensor colors,int64_t W,int64_t H,double stop){
    auto c=torch::empty({W*H,5},p.options().dtype(torch::kInt64));auto a=torch::empty({H,W},p.options());auto rgb=torch::empty({H,W,3},p.options());
    raster<<<(W*H+255)/256,256,0,at::cuda::getCurrentCUDAStream()>>>(p.data_ptr<float>(),off.data_ptr<int>(),ids.data_ptr<int>(),masks.data_ptr<unsigned char>(),colors.data_ptr<float>(),rgb.data_ptr<float>(),(float)stop,ids.numel(),W,H,(W+15)/16,(H+15)/16,c.data_ptr<int64_t>(),a.data_ptr<float>());
    C10_CUDA_KERNEL_LAUNCH_CHECK();auto rounds=std::get<0>(std::get<0>(c.select(1,0).reshape({H/8,8,W/8,8}).max(3)).max(1)).sum();return {c.sum(0),a,rgb,rounds};
}
PYBIND11_MODULE(TORCH_EXTENSION_NAME,m){m.def("validate",&validate);m.def("count",&count);}

#include <torch/extension.h>
#include <ATen/cuda/CUDAContext.h>
#include <c10/cuda/CUDAException.h>

// Replay the published gsplat forward equations for each real pixel.
// No timing or board-power claim is made about this instrumentation kernel.
__global__ void count_pixels(const float* xy,const float* q,const float* op,
    const int* offsets,const int* ids,int n,int W,int H,int TW,int TH,
    float stop,int64_t* counts,float* alpha) {
    int pix=blockIdx.x*blockDim.x+threadIdx.x;
    if(pix>=W*H)return;
    int x=pix%W,y=pix/W,tile=(y/16)*TW+x/16;
    int begin=offsets[tile],end=tile+1<TW*TH?offsets[tile+1]:n;
    long long tested=0,passed=0,contributed=0,stopped=0;
    float T=1.f;
    for(int j=begin;j<end;++j){
        int g=ids[j];float dx=xy[2*g]-(x+.5f),dy=xy[2*g+1]-(y+.5f);
        float sigma=.5f*(q[3*g]*dx*dx+q[3*g+2]*dy*dy)+q[3*g+1]*dx*dy;
        float a=fminf(.999f,op[g]*__expf(-sigma));++tested;
        if(sigma<0.f||a<1.f/255.f)continue;
        ++passed;float nt=T*(1.f-a);
        if(nt<=stop){stopped=1;break;}
        ++contributed;T=nt;
    }
    counts[pix*4]=tested;counts[pix*4+1]=passed;
    counts[pix*4+2]=contributed;counts[pix*4+3]=stopped;
    alpha[pix]=1.f-T;
}

std::vector<torch::Tensor> count_raster(torch::Tensor xy,torch::Tensor q,
    torch::Tensor op,torch::Tensor offsets,torch::Tensor ids,int64_t W,
    int64_t H,double stop){
    TORCH_CHECK(xy.is_cuda()&&xy.scalar_type()==torch::kFloat32,"CUDA FP32 required");
    TORCH_CHECK(offsets.scalar_type()==torch::kInt32&&ids.scalar_type()==torch::kInt32,"int32 indices required");
    auto counts=torch::empty({W*H,4},xy.options().dtype(torch::kInt64));
    auto alpha=torch::empty({H,W},xy.options());
    count_pixels<<<(W*H+255)/256,256,0,at::cuda::getCurrentCUDAStream()>>>(
        xy.data_ptr<float>(),q.data_ptr<float>(),op.data_ptr<float>(),
        offsets.data_ptr<int>(),ids.data_ptr<int>(),ids.numel(),W,H,
        (W+15)/16,(H+15)/16,stop,counts.data_ptr<int64_t>(),alpha.data_ptr<float>());
    C10_CUDA_KERNEL_LAUNCH_CHECK();
    return {counts.sum(0),alpha};
}
PYBIND11_MODULE(TORCH_EXTENSION_NAME,m){m.def("count_raster",&count_raster);}

from pathlib import Path
import ast,shutil
R=Path(__file__).resolve().parent
source=(R/'schsc_source.py').read_text(encoding='utf-8-sig');tree=ast.parse(source)
names={'normalize_weights','make_topk','quantize_simplex','fit_sparse_codebook'}
(R/'schsc_functions.py').write_text('import torch\n'+ast.unparse(ast.Module(body=[n for n in tree.body if isinstance(n,ast.FunctionDef) and n.name in names],type_ignores=[])))
s=(R/'rtl_raster_count.cu').read_text()
s=s.replace('const unsigned char*mask,','const unsigned char*mask,const float*colors,float*rgb,float stop,')
s=s.replace('gate_skips=0;float T=1.f;', 'gate_skips=0;float T=1.f;float C[3]={0.f,0.f,0.f};')
s=s.replace('nt<=__uint_as_float(0x3a83126f)', 'nt<=stop')
s=s.replace('++contrib;T=nt;', '++contrib;float w=rm(T,a,12);for(int k=0;k<3;++k)C[k]=__fadd_rn(C[k],rm(w,colors[ids[j]*3+k],12));T=nt;')
s=s.replace('alpha[pix]=__fadd_rn(1.f,-T);','alpha[pix]=__fadd_rn(1.f,-T);for(int k=0;k<3;++k)rgb[pix*3+k]=fminf(1.f,fmaxf(0.f,__fadd_rn(C[k],T)));')
s=s.replace('torch::Tensor masks,int64_t W,int64_t H)', 'torch::Tensor masks,torch::Tensor colors,int64_t W,int64_t H,double stop)')
s=s.replace('auto a=torch::empty({H,W},p.options());','auto a=torch::empty({H,W},p.options());auto rgb=torch::empty({H,W,3},p.options());')
s=s.replace('masks.data_ptr<unsigned char>(),ids.numel()', 'masks.data_ptr<unsigned char>(),colors.data_ptr<float>(),rgb.data_ptr<float>(),(float)stop,ids.numel()')
s=s.replace('return {c.sum(0),a};','auto rounds=std::get<0>(std::get<0>(c.select(1,0).reshape({H/8,8,W/8,8}).max(3)).max(1)).sum();return {c.sum(0),a,rgb,rounds};')
(R/'raster_three.cu').write_text(s)

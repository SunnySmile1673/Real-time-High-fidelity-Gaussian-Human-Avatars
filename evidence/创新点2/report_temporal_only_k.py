from pathlib import Path
import json,statistics,hashlib
R=Path(__file__).resolve().parents[1];O=R/'创新点2';V=Path(r'C:/Users/Administrator/.codex/visualizations/2026/11/01/01a194f1-ce84-7b81-951f-d4b9ebec3310')
KS=[1,2,4,6,8,10]
def F(s):return {'formula':s}
data={};detail=[];quality=[];stability=[];sources=[];summary=[];rowmap={}
for person in ['black_skirt','white_jacket']:
 for k in KS:
  path=O/f'仅创新点2_{person}_K{k}.json'
  if not path.exists():raise SystemExit('PENDING '+path.name)
  d=json.loads(path.read_text(encoding='utf-8'));data[(person,k)]=d
  assert d['network']=='original' and d['original_network_parameters']==91017000 and not d['innovation1_enabled'] and not d['student_loaded'] and not d['adapters_enabled'] and not d['gate_enabled']
  test=[x for x in d['quality'] if x['split']=='test'];validation=[x for x in d['quality'] if x['split']=='validation']
  assert [x['frame_id'] for x in test]==list(range(1800,1901)) and len(validation)==37
  r=dict(person=person,K=k,psnr=statistics.mean(x['psnr'] for x in test),flop=statistics.mean(x['flop_equivalents'] for x in test),mac=statistics.mean(x['matmul_mac'] for x in test),full_calls=sum(x['full_frontend_calls'] for x in test),bone_calls=sum(x['bone_calls'] for x in test),finite=all(x['finite'] for x in d['stability']),test_frames=101,validation_frames=37,stability_frames=len(d['stability']),lookahead=max(x['lookahead'] for x in d['stability']))
  row=len(detail)+5;rowmap[(person,k)]=row
  summary.append(r)
  baseline=next((x for x in summary if x['person']==person and x['K']==1),r)
  detail.append([person,k,101,r['flop'],F(f'=D{row}/1000000'),r['psnr'],baseline['psnr'],F(f'=G{row}-F{row}'),r['mac'],r['full_calls'],r['bone_calls'],1000//k+1,r['lookahead'],r['stability_frames'],r['finite'],91017000,False,False])
  for x in d['quality']:quality.append([person,k,x['split'],x['frame_id'],x['kind'],x['flop_equivalents'],x['matmul_mac'],x['psnr'],x['mse'],x['full_frontend_calls'],x['bone_calls'],x['finite'],x['lookahead'],x['xyz_sha256']])
  for x in d['stability']:stability.append([person,k,x['frame_id'],x['finite'],x['gaussians'],x['lookahead']])
  sources.append([person,k,str(path.relative_to(R)),hashlib.sha256(path.read_bytes()).hexdigest(),d['checkpoint_sha256'],d['bank_fit_K'] if k>1 else '不适用',d['bank_file_sha256'] if k>1 else '不适用'])
rows=[]
for k in KS:
 b=rowmap[('black_skirt',k)];w=rowmap[('white_jacket',k)]
 rows.append(['Baseline' if k==1 else '仅创新点2',k,F(f"='逐项结果'!E{b}"),F(f"='逐项结果'!F{b}"),F(f"='逐项结果'!E{w}"),F(f"='逐项结果'!F{w}")])
protocol=[['范围','仅创新点2','保留Baseline原始300个MLP，共91017000参数；禁止实例化Student，不加载a128/a40学生、重心化系数、Adapter或门控。a128不参与本次链路。'],['K扫描','1/2/4/6/8/10','K1为直接官方Baseline RGB质量与共同参考方程计数；K>1均仅时间更新；所有K提前固定，不按PSNR挑选。'],['计算量','MFLOP/帧','101帧测试段所有输出帧的总前端浮点方程等价量均值÷10^6，包含完整更新、未来锚点预计算、骨骼和预测，不含RGB光栅化、GT指标或离线拟合。不是仅网络算量，不代表GPU指令。'],['统一计数','两人物同一脚本','相同未融合方程Counter；Numba FK21668 FLOP/次，残差SO3每关节每锚点120 FLOP补计。避免历史两批计数版本混用。'],['质量','PSNR dB','对各自相机原分辨率渲染，与去畸变GT、mask>128白背景比较；每帧先算MSE→PSNR再取101帧算术平均。验证1400..1436单列。'],['拟合','每K单独bank','仅原始教师网络输出拟合；0..1399、ridge0.0005、INT8残差bank、FP32缓存。每个K使用独立bank，不把K4 bank复用于其他K。'],['稳定性','每配置1001帧','900..1900连续输出有限值、20000高斯、前视检查；每个配置完整网络更新次数应为floor(1000/K)+1。'],['开发范围','开发复测','原始教师已训练0..1900姿态，bank只用0..1399；不称独立未见姿态测试。'],['前视','保留V11融合调度','K2/4/6/8/10允许上限分别2/3/4/5/6帧，实际前视逐帧记录；K1无前视。吞吐与交互响应延迟不同。'],['精度','FP32','网络及缓存FP32 highest，TF32关闭，4线程/1interop；残差bank INT8、姿态差分10位、预测XYZ16位的原算法量化保持。'],['本次指标','PSNR和算量','本次未重新测FPS、LPIPS、SSIM或功耗；不将历史联合链路性能当成本次纯创新点2性能。硬件未测。']]
payload=dict(title='仅创新点2 K扫描 两人物对照',output=str(O/'仅创新点2_K扫描_两人物对照.xlsx'),sheets=[dict(name='K扫描对照',headers=['配置','K','黑裙女MFLOP每帧','黑裙女PSNR dB','白夹克男MFLOP每帧','白夹克男PSNR dB'],rows=rows,widths=[26,12,33,29,35,31],numberFormats=[None,'0','0.0000','0.0000','0.0000','0.0000'],context='原始300个MLP；创新点1关闭；K1为Baseline，其他行仅创新点2；101帧开发测试，算量不含RGB。'),dict(name='逐项结果',headers=['人物','K','测试帧数','前端FLOP每帧','MFLOP每帧','PSNR dB','Baseline PSNR dB','PSNR下降dB','MAC每帧','测试段完整更新次数','测试段骨骼次数','连续段完整更新次数','最大实际前视','连续段帧数','连续有限值','网络参数个数','创新点1开启','学生加载'],rows=detail,widths=[28,12,20,30,25,24,28,25,27,31,29,34,25,24,24,26,24,24],numberFormats=[None,'0','0','#,##0.0000','0.0000','0.0000','0.0000','0.0000']),dict(name='逐帧评测原始数据',headers=['人物','K','划分','帧号','帧类型','前端FLOP','前端MAC','PSNR dB','MSE','完整更新次数','骨骼次数','有限值','前视帧数','XYZ SHA256'],rows=quality,widths=[28,12,23,17,22,28,28,23,25,24,22,20,22,85],numberFormats=[None,None,None,None,None,None,None,'0.000000','0.0000000000']),dict(name='连续1001帧稳定性',headers=['人物','K','帧号','有限值','高斯数','前视帧数'],rows=stability,widths=[29,14,20,22,24,24]),dict(name='范围与协议',headers=['范围','项目','说明'],rows=protocol,widths=[28,38,125]),dict(name='源文件与模型校验',headers=['人物','K','原始JSON','JSON SHA256','原始检查点SHA256','bank拟合K','bank SHA256'],rows=sources,widths=[28,12,75,85,85,23,85])])
(V/'temporal_only_k_payload.json').write_text(json.dumps(payload,ensure_ascii=False),encoding='utf-8')
(O/'仅创新点2_K扫描_汇总.json').write_text(json.dumps(dict(summary=summary,protocol=protocol,sources=sources),ensure_ascii=False,indent=2),encoding='utf-8')
text=['# 仅创新点2 K扫描','','创新点1完全关闭：仅原始300个MLP＋时间更新。K1为Baseline。不是a128压缩网络链路。','','| K | 黑裙女MFLOP/帧 | PSNR dB | 白夹克男MFLOP/帧 | PSNR dB |','|---|---:|---:|---:|---:|']
for k in KS:
 b=next(x for x in summary if x['person']=='black_skirt' and x['K']==k);w=next(x for x in summary if x['person']=='white_jacket' and x['K']==k)
 text.append(f'| {k} | {b["flop"]/1e6:.4f} | {b["psnr"]:.4f} | {w["flop"]/1e6:.4f} | {w["psnr"]:.4f} |')
text+=['']+[a+'：'+b+'。'+c for a,b,c in protocol]
(O/'README_仅创新点2_K扫描.md').write_text('\n'.join(text)+'\n',encoding='utf-8');print('\n'.join(text[:12]))

from pathlib import Path
import json,csv,hashlib,math
P=Path(__file__).parent
records=[];allrows=[];subjects=[('black','AvatarReX-lbn','avat4r'),('white','THuman','avat4r'),('zzr','AvatarReX-zzr','avat3r')]
for key,name,server in subjects:
 r=json.loads((P/server/f'{key}.json').read_text());rows=r['rows']
 assert len(rows)==138 and len({x['frame'] for x in rows})==138
 assert {x['frame'] for x in rows}==set(range(1400,1437))|set(range(1800,1901))
 assert len(r['gt_sha256'])==138 and all(len(x)==2 for x in r['gt_sha256'].values())
 allrows.extend(dict(model=name,server=server,**x) for x in rows)
 assert not r.get('sparse_zzr_archived_GT_anchor_only',False)
 for split in ['development_test','validation','all_138']:
  rr=[x for x in rows if split=='all_138' or x['split']==split]
  b=sum(x['baseline_psnr'] for x in rr)/len(rr);o=sum(x['ours_psnr'] for x in rr)/len(rr)
  for x in rr:
   assert math.isclose(x['baseline_psnr'],-10*math.log10(x['baseline_mse']),abs_tol=1e-10)
   assert math.isclose(x['ours_psnr'],-10*math.log10(x['ours_mse']),abs_tol=1e-10)
   assert math.isclose(x['drop_db'],x['baseline_psnr']-x['ours_psnr'],abs_tol=1e-10)
  records.append(dict(model=name,server=server,split=split,frames=len(rr),baseline_psnr_db=b,ours_psnr_db=o,psnr_drop_db=b-o))
with (P/'PSNR汇总.csv').open('w',encoding='utf-8-sig',newline='') as f:
 w=csv.DictWriter(f,fieldnames=records[0]);w.writeheader();w.writerows(records)
(P/'PSNR汇总.json').write_text(json.dumps(records,ensure_ascii=False,indent=2),encoding='utf-8')
main=[r for r in records if r['split']=='development_test']
text=['三模型完整软件链路 PSNR 复测（2026-11-05）','', '主表：每模型1800–1900共101帧，1280×720。PSNR相对各自真实GT，逐帧RGB MSE换算dB后取算术平均；Drop=Baseline−Ours。', '']
for r in main:text.append(f"{r['model']} ({r['server']}): Baseline {r['baseline_psnr_db']:.6f} dB; Ours {r['ours_psnr_db']:.6f} dB; Drop {r['psnr_drop_db']:.6f} dB")
text+=['','Baseline：原生GaussianModel完整原始网络、Dense55骨骼蒙皮、完整各向异性协方差、SH0、FP32 gsplat渲染。', 'Ours：冻结a128压缩门控网络、K4双锚点时间预测、最多3帧前视、INT8残差银行、FP32缓存、shared384 Top4/UQ1.15蒙皮、P12核函数与T运算、T3_Q500子瓦片门控、Tstop=0.001、COMMIT_STOP=0，实际输出完整RGB。', 'GT：原始RGB与mask使用相同原始内参去畸变，mask>128，背景置白后AREA缩小到720p；相机内参按原始宽高缩放。预测图像clamp到[0,1]，在RGB8截断前计算PSNR。黑裙/zzr相机22010710，THuman相机cam00。', '每个模型额外评测1400–1436的37帧验证段，138帧合计与逐帧结果一并保留；每段重置时间状态，测试段完整锚点与预测帧均计入。', '三个模型均20000高斯、120000步原始检查点。使用已有冻结学生、已有绑定shared384的K4银行和共享原型，没有重新训练、拟合或挑选检查点。黑裙与THuman在avat4r重测，zzr在上传完整数据后于avat3r重测。', '这些姿态曾参与教师/学生监督，结果属于开发复测，不代表独立未见动作泛化。P12渲染沿用现有软件RGB累加实现；本次是完整软件链路图像质量，不是全RTL逐位验证。', '','复核：三个模型共414帧配对结果；逐行从MSE复算PSNR、逐行及均值复算Drop，检查帧数、唯一性与覆盖。环境、源文件哈希、模型/学生/银行/共享原型哈希及GT图像和mask哈希保存在原始JSON。']
(P/'测试说明与结果.txt').write_text('\n'.join(text)+'\n',encoding='utf-8')
with (P/'逐帧PSNR.csv').open('w',encoding='utf-8-sig',newline='') as f:
 w=csv.DictWriter(f,fieldnames=allrows[0]);w.writeheader();w.writerows(allrows)
(P/'复核结果.json').write_text(json.dumps(dict(passed=True,models=3,paired_frames=414,main_test_frames_per_model=101,validation_frames_per_model=37,checks=['exact frame coverage and unique IDs','138 GT and mask hashes per model','no archived sparse-GT fallback','all per-frame PSNR recomputed from MSE within 1e-10 dB','all per-frame and aggregate drops recomputed']),ensure_ascii=False,indent=2),encoding='utf-8')
import zipfile
with zipfile.ZipFile(P/'PSNR结果与复核资料.zip','w',zipfile.ZIP_DEFLATED) as z:
 for name in ['PSNR汇总.csv','PSNR汇总.json','逐帧PSNR.csv','测试说明与结果.txt','复核结果.json','evaluate_full.py','assemble_results.py','preflight_zzr.py','prepare_avat4r.py','capture_metadata.py','run_avat4r.sh']:
  z.write(P/name,name)
 for server in ['avat4r','avat3r']:
  for p in (P/server).rglob('*'):
   if p.is_file():z.write(p,str(p.relative_to(P)))
print(json.dumps(main,ensure_ascii=False,indent=2))

from pathlib import Path
import json,hashlib,shutil,zipfile,sys
import numpy as np
R=Path(__file__).resolve().parent;summary=json.loads((R/'summary.json').read_text());prov=json.loads((R/'provenance.json').read_text())
assert (R/'shared_rgb_quality.json').exists() and (R/'new_validation.json').exists()
def sha(p):
    h=hashlib.sha256()
    with p.open('rb') as f:
        for block in iter(lambda:f.read(1<<20),b''):h.update(block)
    return h.hexdigest()
assets=R/'frozen_students';assets.mkdir(exist_ok=True)
traces=R/'input_traces';traces.mkdir(exist_ok=True)
models={'black':'avrex_lbn1_full','white':'white_jacket_man_20k','zzr':'avatarrex_22010710_20k'}
for subject,model in models.items():
    modeldir=Path('/root/autodl-tmp/experiment_data/models')/model
    student=modeldir/'frozen_v11_a128.pt' if subject!='zzr' else R/'zzr_training/wide128_fullrange/final_student.pt'
    assert sha(student)==next(p['student_sha256'] for p in prov if p['subject']==subject)
    shutil.copy2(student,assets/f'{subject}_a128.pt')
    if subject=='white':
        data=Path('/root/autodl-tmp/experiment_data/datasets/thuman/subject02/subject02')
        rows=sorted(json.loads((modeldir/'poses.json').read_text()),key=lambda r:r['frame_id'])
        raw={k:np.asarray([r[k] for r in rows[:1901]],dtype='float32') for k in ['pose','Rh','Th']}
        calibration=data/'calibration.json'
    else:
        data=Path('/root/autodl-tmp/experiment_data/datasets')/('avatarrex_lbn1' if subject=='black' else 'avatarrex_22010710')
        sm=np.load(data/'smpl_params.npz');pose=np.concatenate([sm['global_orient'],sm['body_pose'],np.zeros((len(sm['body_pose']),9)),sm['left_hand_pose'],sm['right_hand_pose']],1).astype('float32')
        raw=dict(pose=pose[:1901],Rh=np.repeat(np.eye(3,dtype='float32')[None],1901,0),Th=sm['transl'][:1901].astype('float32'));calibration=data/'calibration_full.json'
    rawhash=hashlib.sha256(b''.join(raw[k].tobytes() for k in ['pose','Rh','Th'])).hexdigest()
    assert rawhash==next(p['pose_trace_sha256'] for p in prov if p['subject']==subject)
    np.savez_compressed(traces/f'{subject}_poses_0_1900.npz',**raw);shutil.copy2(calibration,traces/f'{subject}_calibration.json')
formal=R/'formal_v11_sources';formal.mkdir(exist_ok=True)
for p in Path('/root/autodl-tmp/code/v11').glob('*.py'):shutil.copy2(p,formal/p.name)
readme='''复核资料说明
正式结果：summary.json；三模型平均，不把旧a40结果混入。
逐帧：per_frame_model.csv；逐模型：per_model_summary.csv；控制：controls.json。
完整两次计数在results；每人物六配置，每次1001帧。前20输出只在周期统计中排除。
provenance.json登记36次运行的文件/源文件/模型/输入哈希。
cycle_model_*.json为固定虚拟模型，projected，非RTL逐拍模型；不含排序等阶段，不能称端到端芯片FPS。
新生成zzr资产是固定流程的跨人物初始化后独立训练结果，教师监督覆盖0..1900；不是独立泛化测试。
input_traces为实际姿态与标定快照；原始1.1GB检查点未重复打包，按asset_audit.json的服务器路径与哈希取用。
frozen_students是三人物冻结a128。残差银行和shared384在results下，均与人物绑定。
共享蒙皮图像对照在shared_rgb_quality.json，原图数组在quality_frames；无GT或完整RTL画质主张。
重跑条件：原服务器Python/Torch/CUDA/gsplat环境及原检查点；runtime/measure_three.py含固定输入路径。
命令：cd /tmp/avat3r_three_20261105/runtime && /root/miniconda3/envs/mmlphuman/bin/python run_all.py
重新汇总：/root/miniconda3/envs/mmlphuman/bin/python /tmp/avat3r_three_20261105/assemble_three.py
run_all.py发现正式完整文件会跳过；需独立复测时请复制到新的实验目录并更换输出目录，保留原始资产。
历史CUDA负结果保留在方法说明中，没有计入本轮平均。数值/公式自洽不代表电路功耗或周期已验证。
'''
(R/'README_复核资料.txt').write_text(readme)
files=[]
for p in R.iterdir():
    if p.is_file() and p.suffix in ('.py','.mjs','.json','.csv','.log','.txt') and p.name not in ('archive_manifest.json','archive_check.json','pack.log'):files.append(p)
for folder in ['runtime','results','frozen_students','input_traces','formal_v11_sources','quality_frames','research']:
    root=R/folder
    if not root.exists():continue
    for p in root.rglob('*'):
        if not p.is_file() or '__pycache__' in p.parts:continue
        if 'superseded' in p.name or 'preflight' in p.name or '_r0.' in p.name:continue
        if p.suffix in ('.py','.cu','.cuh','.json','.gz','.pt','.npz','.log','.txt'):files.append(p)
for p in (R/'zzr_training/wide128_fullrange').glob('protocol.json'):files.append(p)
files=sorted(set(files))
entries=[dict(path=str(p.relative_to(R)),bytes=p.stat().st_size,sha256=sha(p)) for p in files]
(R/'archive_manifest.json').write_text(json.dumps(entries,indent=2));files.append(R/'archive_manifest.json')
out=R/'outputs/01a1a96e-c838-7ec0-8b29-fa4bc93358da';out.mkdir(parents=True,exist_ok=True)
target=out/'三模型_逐帧记录与复现资料.zip'
with zipfile.ZipFile(target,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=6) as z:
    for p in files:z.write(p,str(p.relative_to(R)))
with zipfile.ZipFile(target) as z:assert z.testzip() is None
result=dict(archive_bytes=target.stat().st_size,archive_sha256=sha(target),source_file_count=len(entries),repeat_record_count=36036,model_sha256=summary['model_sha256'])
(R/'archive_check.json').write_text(json.dumps(result,indent=2));print(result,flush=True)

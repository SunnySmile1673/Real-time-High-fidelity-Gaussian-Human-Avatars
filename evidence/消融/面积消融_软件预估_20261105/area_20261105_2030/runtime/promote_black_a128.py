from pathlib import Path
import gzip,hashlib,json,shutil,tarfile
import torch
root=Path(__file__).resolve().parent;code=Path('/root/autodl-tmp/code/v11');model=Path('/root/autodl-tmp/experiment_data/models/avrex_lbn1_full')
assert 'BLACK_A128_ALL_SOFTWARE_COMPLETE' in (model/'a128_training_20261103/evaluation_pipeline.log').read_text()
record=json.loads((root/'results/Full_K4.json').read_text());bank=model/'v11_K4_a128_bank8.pt.gz'
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
assert sha(bank)==record['bank_file_sha256'] and sha(model/'frozen_v11_a128.pt')==record['student_sha256']
with gzip.open(bank,'rb') as f:b=torch.load(f,map_location='cpu',weights_only=True)
assert b['fit_frames']==1400 and b['fit_anchor_interval']==4 and b['cache_precision']=='FP32' and b['residual_bits']==8
with tarfile.open(root/'v11_before_black_a128.tar.gz','w:gz') as t:
 for p in code.iterdir():
  if p.is_file():t.add(p,arcname='v11/'+p.name)
shutil.copy2(root/'run_fps_r4.py',code/'run_fps.py')
shutil.copy2(root/'protocol_r4.json',code/'V11_固定测速协议.json')
assets=json.loads((code/'frozen_assets.json').read_text())
for entry in assets:
 if entry['subject']=='black_skirt':entry['subject']='black_skirt_a40';entry['recommended_default']=False
assets.insert(0,dict(subject='black_skirt',aliases=['black_skirt_a128'],model='avrex_lbn1_full',width=128,profile='medium_a128',recommended_default=True,student_file='frozen_v11_a128.pt',bank_file='v11_K4_a128_bank8.pt.gz',student_sha256=sha(model/'frozen_v11_a128.pt'),bank_file_sha256=sha(bank),bank_sha256=hashlib.sha256(gzip.decompress(bank.read_bytes())).hexdigest(),deployed_student=str(model/'frozen_v11_a128.pt'),deployed_bank=str(bank)))
(code/'frozen_assets.json').write_text(json.dumps(assets,indent=2),encoding='utf-8')
text=(code/'README.md').read_text(encoding='utf-8')
prefix='# 当前默认：黑裙女 a128（2026-11-03）\n\n用户已指定以后以黑裙女a128汇报。默认black_skirt及显式black_skirt_a128均选择frozen_v11_a128.pt及v11_K4_a128_bank8.pt.gz；black_skirt_a40仅为历史对照。白夹克a128仍可用white_jacket显式选择。正式协议为V11-FPS-20261103-r4，默认RGB8，在线输入/骨骼和3帧前视K4流程保留。当前模型由同人物a40按白夹克固定20000场蒸馏+2000门控+3000渲染蒸馏流程训练，末步冻结，教师监督覆盖0..1900，属于开发复测。\n\n以下为非创新部分对齐及接口说明：\n\n'
(code/'README.md').write_text(prefix+text,encoding='utf-8')
with tarfile.open(root/'v11_after_black_a128.tar.gz','w:gz') as t:
 for p in code.iterdir():
  if p.is_file():t.add(p,arcname='v11/'+p.name)
(root/'deployment_manifest.json').write_text(json.dumps(assets[0],indent=2),encoding='utf-8')
print('BLACK_A128_DEFAULT_DEPLOYED',assets[0]['student_sha256'],flush=True)

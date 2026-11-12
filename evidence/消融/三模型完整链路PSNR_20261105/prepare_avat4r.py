from pathlib import Path
import tarfile,sys,hashlib
P=Path('/root/autodl-tmp/avatar_frontend')
# Extract only into previously absent temporary/project evaluation paths.
with tarfile.open('/tmp/psnr_runtime_transfer.tar.gz') as t:t.extractall('/')
dep=Path('/root/miniconda3/envs/mmlphuman/lib/python3.10/site-packages')
with tarfile.open('/tmp/psnr_numba_transfer.tar.gz') as t:t.extractall(dep)
extra=Path('/tmp/psnr_extra');extra.mkdir(exist_ok=True)
with tarfile.open('/tmp/psnr_extra_transfer.tar.gz') as t:t.extractall(extra)
RT=Path('/tmp/avat3r_three_20261105/runtime')
for name in ['v2_reference.py','evaluate_black_a128.py']:
 p=RT/name;s=p.read_text();s='\n'.join(line for line in s.splitlines() if not line.startswith('from torchmetrics'))+'\n';p.write_text(s)
p=RT/'raster_three.py';s=p.read_text()
s=s.replace("ext=load(name='avatar_three_p12_policy_v2',sources=[str(R/'raster_three.cu')],extra_cuda_cflags=['-O3'],verbose=False)", "import importlib.util\n_spec=importlib.util.spec_from_file_location('avatar_three_p12_policy_v2','/tmp/psnr_extra/avatar_three_p12_policy_v2.so')\next=importlib.util.module_from_spec(_spec);_spec.loader.exec_module(ext)")
p.write_text(s)
data=Path('/root/autodl-tmp/experiment_data')
sources={'avrex_lbn1_full':P/'assets/real/black_skirt_woman_chkpnt120000.pth','white_jacket_man_20k':P/'experiments/single_innovations_20261025/inputs/white_jacket/chkpnt120000.pth'}
for name,source in sources.items():
 dest=data/'models'/name/'chkpnt120000.pth'
 if not dest.exists():dest.symlink_to(source)
 print('MODEL',name,hashlib.sha256(source.read_bytes()).hexdigest(),flush=True)
dest=data/'datasets/thuman/subject02/subject02';dest.parent.mkdir(parents=True,exist_ok=True)
if not dest.exists():dest.symlink_to(P/'experiments/single_innovations_20261025/inputs/white_jacket')
dest=Path('/root/autodl-tmp/golden_gate30_20261103/original/source_release/inputs/real/gt/22010710');dest.parent.mkdir(parents=True,exist_ok=True)
if not dest.exists():dest.symlink_to(P/'assets/real/gt/22010710')
print('PREPARED',flush=True)

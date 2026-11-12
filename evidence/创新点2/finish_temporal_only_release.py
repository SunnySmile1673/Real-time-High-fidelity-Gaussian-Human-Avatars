from pathlib import Path
import hashlib,io,json,tarfile,zipfile
R=Path(__file__).resolve().parents[1];O=R/'创新点2';V=Path(r'C:/Users/Administrator/.codex/visualizations/2026/11/01/01a194f1-ce84-7b81-951f-d4b9ebec3310')
receipt=json.loads((O/'仅创新点2_K扫描_归档校验.json').read_text(encoding='utf-8-sig'));archive=O/'仅创新点2_K扫描_服务器证据.tar.gz'
assert hashlib.sha256(archive.read_bytes()).hexdigest()==receipt['sha256']
with tarfile.open(archive) as tf:
 assert len(tf.getmembers())==receipt['members']
 for person in ['black_skirt','white_jacket']:
  for k in [1,2,4,6,8,10]:
   name=f'{person}_K{k}.json';p=O/('仅创新点2_'+name);d=json.loads(p.read_text(encoding='utf-8'))
   assert d==json.loads(tf.extractfile('results/'+name).read())
   for source,digest in d['source_sha256'].items():
    if source!='run_temporal_only_sweep.py':assert hashlib.sha256(tf.extractfile(source).read()).hexdigest()==digest
   if k>1:assert hashlib.sha256(tf.extractfile('results/'+f'{person}_K{k}_bank8.pt.gz').read()).hexdigest()==d['bank_file_sha256']
receipt['verified_local_archive']=True
(O/'仅创新点2_K扫描_归档校验.json').write_text(json.dumps(receipt,ensure_ascii=False,indent=2),encoding='utf-8')
tools=O/'仅创新点2_K扫描_本地整理工具.zip'
with zipfile.ZipFile(tools,'w',zipfile.ZIP_DEFLATED) as z:
 for p in O.glob('*temporal_only*.py'):z.write(p,p.name)
 for name in ['temporal_only_k_payload.json','v2_workbooks.mjs']:z.write(V/name,name)
print(json.dumps(dict(archive_verified=True,banks_verified=10,results_verified=12,local_tools=tools.name),ensure_ascii=False))

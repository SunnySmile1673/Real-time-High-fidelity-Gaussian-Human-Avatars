from pathlib import Path
import json,hashlib,zipfile
R=Path(__file__).resolve().parents[1];O=R/'创新点2'
cleanup=json.loads((O/'仅创新点2_K扫描_服务器清理回执.json').read_text(encoding='utf-8-sig'));assert cleanup['removed']
p=O/'仅创新点2_K扫描_核验.json';d=json.loads(p.read_text(encoding='utf-8'));assert d['status']=='PASS';d.update(server_temporary_cleanup='complete',archive_verified=True,workbook_visual_QA='6 sheets reviewed');p.write_text(json.dumps(d,ensure_ascii=False,indent=2),encoding='utf-8')
tools=O/'仅创新点2_K扫描_本地整理工具.zip'
with zipfile.ZipFile(tools,'a',zipfile.ZIP_DEFLATED) as z:
 z.writestr('cleanup_temporal_only_remote_final.py',(O/'cleanup_temporal_only_remote.py').read_bytes())
 z.writestr('seal_temporal_only_release.py',Path(__file__).read_bytes())
files=[]
for p in sorted(O.glob('仅创新点2_*')):
 if p.is_file() and not p.name.endswith('.inspect.ndjson') and p.name!='仅创新点2_K扫描_交付清单.json':files.append(dict(file=p.name,bytes=p.stat().st_size,sha256=hashlib.sha256(p.read_bytes()).hexdigest()))
(O/'仅创新点2_K扫描_交付清单.json').write_text(json.dumps(dict(status='complete',innovation1_enabled=False,ks=[1,2,4,6,8,10],files=files),ensure_ascii=False,indent=2),encoding='utf-8')
print(json.dumps(dict(status='complete',files=len(files),configurations=d['configurations'],quality_frames=d['quality_frames'],stability_frames=d['continuous_stability_frames'])))

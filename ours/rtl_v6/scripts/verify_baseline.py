from pathlib import Path
import hashlib,json
R=Path(__file__).resolve().parents[1]
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
h=json.loads((R/'baseline_sha256.json').read_text(encoding='utf-8'))
for n,v in h.items():assert sha(R/'verification/baseline_v3'/n)==v,n
original=R.parents[1]/'SkeGS_RTL_final_v3'
if original.exists():
 for n,v in h.items():assert sha(original/n)==v,n
print('PASS baseline-v3 SHA256',len(h),'files')

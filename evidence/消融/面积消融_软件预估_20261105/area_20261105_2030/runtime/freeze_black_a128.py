from pathlib import Path
import gzip,hashlib,json,shutil,sys
import torch
root=Path('/root/autodl-tmp/experiment_data/models/avrex_lbn1_full');path=root/'a128_training_20261103/wide128_fullrange/final_student.pt'
saved=torch.load(path,map_location='cpu',weights_only=True)
assert saved['profile']=='medium_a128' and saved['state']['w1'].shape==(300,128,128)
assert saved['training']['protocol']['field_steps']==20000 and saved['training']['protocol']['render_steps']==3000
saved['training']['thresholds']={'deployed':saved['training']['thresholds']['deployed'],'0.25':saved['training']['thresholds']['deployed']}
saved['training']['protocol']['subject']='black_skirt_a128'
saved['training']['protocol']['initialization_note']='Same-subject frozen a40 expanded to a128 using white fixed-recipe width-transfer rule; added output weights zero initialized'
out=root/'frozen_v11_a128.pt'
if out.exists():
 existing=torch.load(out,map_location='cpu',weights_only=True)
 assert existing['asset_sha256']==saved['asset_sha256'] and all(torch.equal(existing['state'][k],v) for k,v in saved['state'].items()),'Existing frozen a128 differs'
 print('VERIFIED_EXISTING_FROZEN',hashlib.sha256(out.read_bytes()).hexdigest(),flush=True);sys.exit(0)
torch.save(saved,out)
record=dict(subject='black_skirt_a128',student_path=str(out),student_sha256=hashlib.sha256(out.read_bytes()).hexdigest(),checkpoint_sha256=saved['asset_sha256'],protocol=saved['training']['protocol'],threshold=saved['training']['thresholds']['deployed'],parameter_count=sum(v.numel() for k,v in saved['state'].items() if k!='part_ids'),selection='fixed final step, frozen before quality evaluation')
(root/'a128_training_20261103/frozen_manifest.json').write_text(json.dumps(record,indent=2),encoding='utf-8')
print('FROZEN',record['student_sha256'],flush=True)

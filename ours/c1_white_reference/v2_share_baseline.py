from pathlib import Path
import json,shutil,subprocess
r=Path('/tmp/v2_eval_20261101')
source=r/'white_jacket_a40/Original.json';dest=r/'white_jacket/Original.json'
data=json.loads(source.read_text());data['subject']='white_jacket'
for row in data['quality']:row['subject']='white_jacket'
data['shared_baseline_record']='One Original measurement for the same white20k checkpoint/input/camera/backend is shared by a40 and a128; no independent replication claimed'
dest.write_text(json.dumps(data,ensure_ascii=False,indent=2))
shutil.copy2(r/'white_jacket_a40/Original_power.csv',r/'white_jacket/Original_power.csv')
print('SHARED_WHITE_ORIGINAL_UPDATED')
subprocess.run(['/root/miniconda3/envs/mmlphuman/bin/python',str(r/'v2_test_diagnostics.py'),'--section','b1'],check=True)

from pathlib import Path
import json,subprocess
R=Path(__file__).resolve().parents[1];O=R/'创新点2';remote='/tmp/temporal_only_k_20261103'
files=subprocess.check_output(['ssh','avat3r',f"find {remote}/results -maxdepth 1 -name '*.json' -printf '%f\\n'"],text=True).replace('\\n','\n').splitlines()
for name in sorted(files):
 dest=O/('仅创新点2_'+name)
 if dest.exists():continue
 subprocess.run(['scp',f'avat3r:{remote}/results/{name}',str(dest)],check=True)
print('DOWNLOADED',len(files))

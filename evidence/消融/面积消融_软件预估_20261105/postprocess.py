from pathlib import Path
import time,subprocess,sys
R=Path(__file__).resolve().parent
while not (R/'formal_passed.json').exists():time.sleep(5)
for script in ['resource_model.py','assemble_results.py']:
 subprocess.run([sys.executable,'-u',str(R/script),'--out',str(R/'formal')],check=True)
print('ALL_RESULTS_COMPLETE',flush=True)

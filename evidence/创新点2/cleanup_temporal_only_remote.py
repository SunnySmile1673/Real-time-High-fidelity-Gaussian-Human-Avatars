from pathlib import Path
import hashlib,json,shutil,subprocess,os
root=Path('/tmp/temporal_only_k_20261103')
assert root.resolve()==Path('/tmp/temporal_only_k_20261103') and not root.is_symlink()
receipt=json.loads((root/'archive_receipt.json').read_text());assert hashlib.sha256((root/'temporal_only_evidence.tar.gz').read_bytes()).hexdigest()==receipt['sha256']
assert (root/'complete.json').is_file() and (root/'results/white_jacket_K10.json').is_file()
for name in ['core.py','network.py','temporal.py','dual_precision_v11.py','packed_temporal.py','baseline_alignment.py','flop_accounting.py']:
 assert (root/name).read_bytes()==(Path('/root/autodl-tmp/code/v11')/name).read_bytes(),name
gpu_pids=subprocess.check_output(['nvidia-smi','--query-compute-apps=pid','--format=csv,noheader'],text=True).strip().splitlines()
for proc in Path('/proc').iterdir():
 if not proc.name.isdigit() or int(proc.name)==os.getpid():continue
 try:command=(proc/'cmdline').read_bytes().replace(b'\0',b' ').decode(errors='replace')
 except OSError:continue
 assert not (str(root) in command and any(n in command for n in ['evaluate_temporal_only_k.py','run_temporal_only_sweep.py'])),'Own measurement process still running'
shutil.rmtree(root)
print(json.dumps(dict(temporary_directory=str(root),removed=not root.exists(),archive_sha256=receipt['sha256'],permanent_models_and_code_unchanged=True,other_gpu_processes_preserved=gpu_pids)))

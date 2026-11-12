from pathlib import Path
import os,time,json,platform,subprocess,importlib.metadata as meta
r=Path('/tmp/v2_eval_20261101')
packages={}
for name in ['torch','numpy','scipy','gsplat','torchmetrics','opencv-python','Pillow']:
 try:packages[name]=meta.version(name)
 except meta.PackageNotFoundError:packages[name]=None
cpuinfo=Path('/proc/cpuinfo').read_text();model=next(x.split(':',1)[1].strip() for x in cpuinfo.splitlines() if x.startswith('model name'))
status=Path('/proc/self/status').read_text();cap=next(x.split(':',1)[1].strip() for x in status.splitlines() if x.startswith('CapEff:'))
params=Path('/proc/driver/nvidia/params').read_text();restriction=next((x for x in params.splitlines() if 'ProfilingAdminOnly' in x),'unavailable')
result=dict(recorded_unix=time.time(),timezone_names=time.tzname,timezone_offset_seconds=time.localtime().tm_gmtoff,platform=platform.platform(),cpu_model=model,logical_cpu_count=os.cpu_count(),packages=packages,gpu=subprocess.check_output(['nvidia-smi','--query-gpu=name,driver_version,pci.bus_id,power.limit,memory.total','--format=csv,noheader,nounits'],text=True).strip(),driver_profiling_restriction=restriction,cap_eff_hex=cap,cap_sys_admin=bool(int(cap,16)&(1<<21)),actual_dram_bytes_status='not collected; restricted profiling counters',benchmark_threads=8,benchmark_interop_threads=1)
(r/'environment_current.json').write_text(json.dumps(result,indent=2))
print(json.dumps(result,indent=2))

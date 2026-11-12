from pathlib import Path
r=Path(__file__).resolve().parents[1]
for p in [r/'scripts/compile_local.py',r/'verification/scripts/run_case.py']:
 s=p.read_text(encoding='utf-8');s=s.replace('buf=ctypes.create_unicode_buffer(32768)', '''import os
 if os.environ.get('SKEGS_ASCII_ROOT'):
  root=Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]
  return str(Path(os.environ['SKEGS_ASCII_ROOT'])/Path(p).relative_to(root))
 buf=ctypes.create_unicode_buffer(32768)''');p.write_text(s,encoding='utf-8',newline='\n')

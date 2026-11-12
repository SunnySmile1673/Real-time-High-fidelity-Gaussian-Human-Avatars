from pathlib import Path
import ctypes
r=Path(__file__).resolve().parents[1]
# Legacy Windows simulators require an ASCII working-directory spelling.
for p in [r/'scripts/compile_local.py',r/'verification/scripts/run_case.py']:
 s=p.read_text();pos=s.index('\n')
 helper='''
import ctypes
def simulator_cwd(p):
 buf=ctypes.create_unicode_buffer(32768)
 if not ctypes.windll.kernel32.GetShortPathNameW(str(p),buf,len(buf)):raise OSError('GetShortPathNameW failed')
 return buf.value
'''
 s=s[:pos]+helper+s[pos:];s=s.replace('cwd=cwd,','cwd=simulator_cwd(cwd),').replace('cwd=t,','cwd=simulator_cwd(t),');p.write_text(s,newline='\n')

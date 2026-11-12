from pathlib import Path
import ctypes
def simulator_cwd(p):
 import os
 if os.environ.get('SKEGS_ASCII_ROOT'):
  root=Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]
  return str(Path(os.environ['SKEGS_ASCII_ROOT'])/Path(p).relative_to(root))
 buf=ctypes.create_unicode_buffer(32768)
 if not ctypes.windll.kernel32.GetShortPathNameW(str(p),buf,len(buf)):raise OSError('GetShortPathNameW failed')
 return buf.value

import argparse,subprocess,json,shutil,os,tempfile
R=Path(__file__).resolve().parents[1]
def tool(n):
 p=shutil.which(os.environ.get(n.upper(),n));assert p,('Missing tool',n);return p
def run(cmd,cwd,log):
 p=subprocess.run(cmd,cwd=simulator_cwd(cwd),stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
 s=p.stdout.decode(errors='replace');log.write_text(s,encoding='utf-8')
 assert p.returncode==0 and '** Error:' not in s and '** Fatal:' not in s,(cmd,log)
 return {'command':cmd,'log':str(log),'passed':True}
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--mode',choices=['behavioral','asic-interface'],required=True);a=ap.parse_args()
 out=R/'build/compile'/a.mode;out.mkdir(parents=True,exist_ok=True)
 stage=Path(tempfile.mkdtemp(dir=str(Path(__file__).resolve().parents[2 if 'verification' in str(Path(__file__).parent) else 1]/'build'),prefix='skegs_v4_compile_'))
 for sub in [f'M{i:02d}' for i in range(1,11)]+['top','SRAM']:shutil.copytree(R/sub,stage/sub)
 src=(R/'profiles/rtl_design.f').read_text(encoding='utf-8').splitlines()
 src+=['SRAM/verification/'+('skegs_sram_model.v' if a.mode=='behavioral' else 'vendor_interface_stubs.v')]
 inc=sum([['-I',f'M{i:02d}'] for i in range(1,11)],[])
 defs=['-DSKEGS_SRAM_BEHAVIORAL'] if a.mode=='behavioral' else []
 results=[run([tool('iverilog'),'-g2001','-s','skegs_top','-o','top.vvp']+defs+inc+src,stage,out/'iverilog.log')]
 shutil.copy2(stage/'top.vvp',out/'top.vvp')
 run([tool('vlib'),'work'],stage,out/'vlib.log')
 results+=[run([tool('vlog'),'-vlog01compat']+(['+define+SKEGS_SRAM_BEHAVIORAL'] if defs else [])+[f'+incdir+M{i:02d}' for i in range(1,11)]+src,stage,out/'vlog.log')]
 (out/'result.json').write_text(json.dumps({'mode':a.mode,'scope':'接口编译检查' if not defs else 'local behavioral compile','results':results},ensure_ascii=False,indent=2),encoding='utf-8')
 print(a.mode,'PASS')
if __name__=='__main__':main()

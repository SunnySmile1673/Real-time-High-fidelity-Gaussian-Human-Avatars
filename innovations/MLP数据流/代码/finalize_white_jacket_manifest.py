#!/usr/bin/env python3
import argparse, hashlib, json, sys
from datetime import datetime, timezone
from pathlib import Path

def sha(p):
    h=hashlib.sha256()
    with p.open("rb") as f:
        for b in iter(lambda:f.read(1<<20),b""): h.update(b)
    return h.hexdigest()

def save(p,x): p.write_text(json.dumps(x,ensure_ascii=False,indent=2,allow_nan=True)+"\n",encoding="utf-8")

def main():
    ap=argparse.ArgumentParser(); ap.add_argument("experiment_dir"); a=ap.parse_args(); root=Path(a.experiment_dir).resolve(); res=root/"results"; me=Path(__file__).resolve(); dst=root/"代码"/me.name
    if me!=dst.resolve(): dst.write_bytes(me.read_bytes())
    cmd=" ".join([sys.executable,str(me),str(root)]); commands=res/"run_commands.txt"
    with commands.open("a",encoding="utf-8") as f: f.write(cmd+"\n")
    provp=res/"provenance.json"; prov=json.loads(provp.read_text(encoding="utf-8")); prov["manifest_finalized_utc"]=datetime.now(timezone.utc).isoformat(); prov["manifest_finalizer"]={"path":str(me),"sha256":sha(me),"command":cmd}; save(provp,prov)
    mp=res/"output_manifest.json"; entries=[]
    for p in sorted(root.rglob("*")):
        if p.is_file(): entries.append({"relative_path":p.relative_to(root).as_posix(),"size_bytes":p.stat().st_size,"sha256":None if p==mp else sha(p)})
    if not any(x["relative_path"]=="results/output_manifest.json" for x in entries): entries.append({"relative_path":"results/output_manifest.json","size_bytes":0,"sha256":None}); entries.sort(key=lambda x:x["relative_path"])
    obj={"root":str(root),"generated_utc":datetime.now(timezone.utc).isoformat(),"file_count":len(entries),"self_hash_policy":"manifest self hash is null; all other hashes are final","files":entries}; selfrow=next(x for x in entries if x["relative_path"]=="results/output_manifest.json")
    for _ in range(8):
        save(mp,obj); n=mp.stat().st_size
        if selfrow["size_bytes"]==n: break
        selfrow["size_bytes"]=n
    save(mp,obj); print(json.dumps({"manifest":str(mp),"file_count":len(entries),"size_bytes":mp.stat().st_size},ensure_ascii=False))

if __name__=="__main__": main()

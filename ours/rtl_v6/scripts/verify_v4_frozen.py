from pathlib import Path
import hashlib,json,sys
R=Path(__file__).resolve().parents[1];B=R.parent/'SkeGS_RTL_final_v4_sram_r01'
old=json.loads((R/'reports/v4_frozen_sha256.json').read_text());now={p.relative_to(B).as_posix():hashlib.sha256(p.read_bytes()).hexdigest() for p in B.rglob('*') if p.is_file()}
bad=[n for n in set(old)|set(now) if old.get(n)!=now.get(n)]
report={'passed':not bad,'files':len(old),'changed_added_or_missing':bad}
(R/'reports/v4_baseline_recheck.json').write_text(json.dumps(report,indent=2));print(report);sys.exit(bool(bad))

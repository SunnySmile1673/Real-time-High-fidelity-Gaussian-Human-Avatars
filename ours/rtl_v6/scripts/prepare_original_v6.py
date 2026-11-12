from pathlib import Path
r=Path(__file__).resolve().parents[1]
s=(r/'scripts/compare_original_v5.py').read_text();s=s.replace("R/'reports/v4_frozen_sha256.json'","R/'reports_v6/v5_before.json'").replace('candidate-v5','candidate-v6').replace('original_golden_summary_v5','original_golden_summary_v6');(r/'scripts/compare_original_v6.py').write_text(s,newline='\n')

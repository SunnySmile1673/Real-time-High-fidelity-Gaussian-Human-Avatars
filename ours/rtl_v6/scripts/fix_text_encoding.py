from pathlib import Path
for p in Path(__file__).parent.glob('*.py'):
 if p.name==Path(__file__).name:continue
 s=p.read_text(encoding='utf-8');p.write_text(s.replace('.read_text()', ".read_text(encoding='utf-8')"),encoding='utf-8')

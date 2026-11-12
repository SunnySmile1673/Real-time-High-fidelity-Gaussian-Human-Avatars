"""Verify the public handoff snapshot without importing research code."""
from pathlib import Path
import hashlib
import json
import sys

root = Path(__file__).resolve().parents[1]
manifest = json.loads((root / 'provenance/仓库文件清单.json').read_text('utf-8'))
errors = []
for row in manifest:
    p = root / row['path']
    if not p.is_file():
        errors.append({'path': row['path'], 'error': 'missing'})
        continue
    h = hashlib.sha256()
    with p.open('rb') as stream:
        for chunk in iter(lambda: stream.read(4 * 1024 * 1024), b''):
            h.update(chunk)
    if h.hexdigest() != row['sha256']:
        errors.append({'path': row['path'], 'error': 'hash mismatch; run git lfs pull if this is an LFS pointer'})
print(json.dumps({'files': len(manifest), 'passed': not errors, 'errors': errors}, ensure_ascii=False, indent=2))
sys.exit(bool(errors))

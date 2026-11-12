"""Download official original capture to local D: workspace; never trains."""
from pathlib import Path
import hashlib
import json
import shutil
import sys
import zipfile

FOLDER = Path(__file__).resolve().parent
DEST = FOLDER.parents[1] / '数据集' / 'avatarrex_zzr_original.7z'
URL = 'https://drive.google.com/uc?id=1sCQJ3YU-F3lY9p_HYNIQbT7QyfVKy0HT'


def main():
    import gdown
    DEST.parent.mkdir(exist_ok=True)
    if not DEST.exists() and shutil.disk_usage(DEST.parent).free < 25 * 1024**3:
        raise RuntimeError('Need at least 25 GiB free for archive download.')
    if not DEST.exists():
        try:
            result = gdown.download(URL, str(DEST), quiet=False, resume=True, use_cookies=False)
        except Exception as exc:
            (FOLDER / 'download_status.json').write_text(json.dumps(dict(
                status='download_failed', url=URL, target=str(DEST), error=str(exc)), indent=2))
            raise
        if result is None: raise RuntimeError('Google Drive download failed; retry later.')
    with DEST.open('rb') as handle:
        if handle.read(6) != b'7z\xbc\xaf\x27\x1c':
            raise RuntimeError('Not a 7z archive; do not extract.')
    digest = hashlib.sha256()
    with DEST.open('rb') as handle:
        for chunk in iter(lambda: handle.read(8 * 1024**2), b''): digest.update(chunk)
    report = dict(status='downloaded', path=str(DEST), bytes=DEST.stat().st_size,
                  sha256=digest.hexdigest(), url=URL,
                  note='Locally computed hash, not an author-published checksum; run 7z t to verify archive CRC.')
    (FOLDER / 'download_status.json').write_text(json.dumps(report, indent=2))
    print(json.dumps(report, indent=2))


if __name__ == '__main__':
    main()

from pathlib import Path
import hashlib
import json
import zipfile

ROOT = Path(__file__).resolve().parents[1]
REPORTS = ROOT / 'reports'
status = json.loads((REPORTS / 'v5_status.json').read_text(encoding='utf-8'))
assert status['release'] == 'NOT_ACCEPTED'
rtl = json.loads((REPORTS / 'final_candidate_RTL_sha256.json').read_text())

def digest(path):
    with path.open('rb') as source:
        return hashlib.file_digest(source, 'sha256').hexdigest()

for name, expected in rtl.items():
    assert digest(ROOT / name) == expected, ('RTL changed after test freeze', name)

def files_in(directory):
    excluded = {'.vvp', '.wlf', '.pyc', '.lock', '.tmp'}
    return (path for path in directory.rglob('*')
            if path.is_file() and '__pycache__' not in path.parts and path.suffix.lower() not in excluded)

def include_full(path):
    rel = path.relative_to(ROOT)
    if rel.parts[0] != 'build':
        return True
    if len(rel.parts) < 3 or rel.parts[1] in {'job_leases', 'compile_slots'}:
        return False
    if rel.parts[1] != 'candidate-v5':
        return True
    if rel.parts[2] != 'cases':
        return path.name == 'suite.json'
    return any(path.is_relative_to(run) for run in current_runs)

current_runs = []
for path in (ROOT / 'build/candidate-v5/cases').rglob('run.json'):
    try:
        row = json.loads(path.read_text(encoding='utf-8'))
    except json.JSONDecodeError:
        continue
    if row['selected_design_sha256'] == rtl and len(row['results']) == 4:
        current_runs.append(path.parent)

full = ROOT.parent / (ROOT.name + '_CANDIDATE_NOT_ACCEPTED.zip')
dc = ROOT.parent / (ROOT.name + '_DC_CANDIDATE.zip')
allfiles = [path for path in files_in(ROOT) if include_full(path)]
dcfiles = [ROOT / name for name in rtl] + [
    ROOT / name for name in ['profiles/asic_design.f', 'profiles/rtl_design.f', 'DC_README.md',
                             'README.md', 'CHANGELOG.md', 'sram_mapping.json',
                             'reports/asic_manifest_check.json', 'reports/v5_status.json',
                             'reports/final_candidate_RTL_sha256.json',
                             'reports/final_storage_audit.json', 'reports/存储与验收边界.md',
                             'reports/v4_baseline_recheck.json']]
dcfiles += list(files_in(ROOT / 'IP')) + list(files_in(ROOT / 'scripts/dc'))

for target, files in [(dc, dcfiles), (full, allfiles)]:
    temporary = target.with_suffix('.zip.tmp')
    files = sorted(set(files))
    with zipfile.ZipFile(temporary, 'w', zipfile.ZIP_DEFLATED, compresslevel=5) as archive:
        archive.writestr(ROOT.name + '/CANDIDATE_NOT_ACCEPTED.txt',
                         'Independent v5 SRAM r02 candidate. See reports/v5_status.json for release gates and DC status.\n')
        checksums = []
        for path in files:
            relative = path.relative_to(ROOT).as_posix()
            archive.write(path, ROOT.name + '/' + relative)
            checksums.append(digest(path) + '  ' + relative + '\n')
        archive.writestr(ROOT.name + '/PACKAGE_SHA256SUMS', ''.join(checksums))
    with zipfile.ZipFile(temporary) as archive:
        assert archive.testzip() is None
        for name, expected in rtl.items():
            assert hashlib.sha256(archive.read(ROOT.name + '/' + name)).hexdigest() == expected, name
    temporary.replace(target)
    target.with_suffix(target.suffix + '.sha256').write_text(digest(target) + '  ' + target.name + '\n')
    print(target.name, target.stat().st_size, flush=True)

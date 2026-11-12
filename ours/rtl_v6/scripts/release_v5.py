from pathlib import Path
import hashlib
import json
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BASELINE = ROOT.parent / 'SkeGS_RTL_final_v4_sram_r01'
REPORTS = ROOT / 'reports'
EXPECTED_CASES = 14

def load(path):
    return json.loads(path.read_text(encoding='utf-8'))

def write(name, data):
    (REPORTS / name).write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n',
                                encoding='utf-8')

def script(name):
    subprocess.run([sys.executable, str(ROOT / 'scripts' / name)], check=True)

if BASELINE.is_dir():
    script('verify_v4_frozen.py')
    baseline_evidence = 'fresh_local_hash_recheck'
else:
    assert load(REPORTS / 'v4_baseline_recheck.json')['passed']
    baseline_evidence = 'archived_handoff_hash_recheck'

rtl = load(ROOT / 'source_manifest.json')['files']
for name, digest in rtl.items():
    assert hashlib.sha256((ROOT / name).read_bytes()).hexdigest() == digest, name

script('compare_original_v5.py')
script('summarize_macro_coverage_v5.py')
if BASELINE.is_dir():
    script('compare_historical_v4.py')

def case_key(row):
    return (row['group'], row.get('ordinary_policy'),
            row.get('backpressure_seed', row.get('backpressure')),
            row.get('cancel_restart', row.get('cancel')))

passed_fixed = set()
historical = []
other_current = []
for path in sorted((ROOT / 'build/candidate-v5').rglob('run.json')):
    try:
        row = load(path)
    except json.JSONDecodeError:
        continue  # The running simulator can be updating its record.
    directory = path.parent.relative_to(ROOT).as_posix()
    if row['selected_design_sha256'] != rtl:
        historical.append(directory)
    elif row.get('functional_passed') and row.get('numerical_sample_gate_passed'):
        passed_fixed.add(case_key(row))
    else:
        results = row['results']
        last = results[-1] if results else {}
        log_path = path.parent / 'step_3.log'
        executed = load(path.parent / 'executed_manifest.json')
        if (log_path.exists() and 'SKEGS_V5_COMPACT_PARAM_TAG' not in executed['defines'] and
                'FAIL M05 origin/parameter publication' in log_path.read_text(errors='replace')):
            reason = 'OLD_OBSERVER_TAG_LAYOUT'
        elif last.get('exit_code') == 1073807364:
            reason = 'HOST_PROCESS_INTERRUPTED'
        else:
            reason = 'INCOMPLETE_OR_OTHER_FAILURE'
        other_current.append({'directory': directory, 'case': case_key(row),
                              'recorded_steps': len(results),
                              'functional_passed': row.get('functional_passed'),
                              'last_exit_code': last.get('exit_code'), 'reason': reason})

original = {case_key(row): row for row in load(REPORTS / 'original_golden_summary_v5.json')}
original_failed = sum(not row['passed'] for row in original.values())
if original_failed:
    golden = 'FAIL_ORIGINAL_GOLDEN_2_5_PERCENT'
elif len(passed_fixed) == EXPECTED_CASES and len(original) == EXPECTED_CASES:
    golden = 'PASS'
else:
    golden = 'NOT_COMPLETE'

compile_status = {}
for mode in ['asic-interface', 'behavioral']:
    path = ROOT / 'build/compile' / mode / 'result.json'
    compile_status[mode] = ('PASS' if path.exists() and
                            all(r['passed'] for r in load(path)['results']) else 'NOT_COMPLETE')

storage = load(REPORTS / 'final_storage_audit.json')
audit = load(REPORTS / 'asic_manifest_check.json')
screened = storage['all_large_data_arrays_SRAM_under_payload_screen']
report = {
    'release': 'NOT_ACCEPTED',
    'three_checks': {
        'goldentest': golden,
        'all_large_storage_SRAM': ('PASS_UNDER_DOCUMENTED_ADDRESS_INDEXED_PAYLOAD_SCOPE'
                                   if screened else 'INCOMPLETE'),
        'fanout_significantly_reduced_few_remaining': 'NOT_RUN_DC',
    },
    'fixed_reference_regression': 'PASS' if len(passed_fixed) == EXPECTED_CASES else 'NOT_COMPLETE',
    'completed_functional_fixed_sample_cases': len(passed_fixed),
    'expected_cases': EXPECTED_CASES,
    'original_golden_completed': len(original),
    'original_golden_failed': original_failed,
    'compile': compile_status,
    'default_macros': audit['interface_elaboration_counts'],
    'storage_audit': 'reports/final_storage_audit.json',
    'storage_scope': 'Address-indexed payload stores; use the listed parallel-control and lane-local exceptions.',
    'DC': 'NOT_RUN',
    'PPA_signoff': 'NOT_RUN',
    'v4_baseline_unchanged': True,
    'v4_baseline_evidence': baseline_evidence,
    'failed_or_incomplete_final_RTL_runs': other_current,
    'historical_source_runs_excluded': historical,
}
write('v5_status.json', report)
if BASELINE.is_dir():
    changes = []
    for name, digest in rtl.items():
        previous = BASELINE / name
        old = hashlib.sha256(previous.read_bytes()).hexdigest() if previous.exists() else None
        if old != digest:
            changes.append({'file': name, 'v4_sha256': old, 'v5_sha256': digest})
    write('v5_RTL_changes.json', changes)

print(json.dumps(report, ensure_ascii=False, indent=2))
raise SystemExit(2)

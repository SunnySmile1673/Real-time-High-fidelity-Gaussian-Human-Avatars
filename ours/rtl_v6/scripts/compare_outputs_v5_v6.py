from pathlib import Path
import json,hashlib
r=Path(__file__).resolve().parents[1];v5=r.parent/'SkeGS_RTL_final_v5';source=json.loads((r/'source_manifest.json').read_text())['files'];frozen=json.loads((r/'reports_v6/v5_before.json').read_text());refs=json.loads((r/'reports_v6/v5_latency_reference.json').read_text());history=json.loads((r/'reports_v6/historical_v5_original_golden.json').read_text())['cases']
def label(d):return 'cancel' if d['cancel_restart'] else 'backpressure' if d['backpressure_seed'] else 'holdout' if d.get('ordinary_policy') else 'development'
def capture(p):
 return {int(a):b.lower() for a,b,_ in (line.split() for line in p.read_text().splitlines())}
rows=[];current={}
for p in sorted((r/'build/candidate-v6').rglob('run.json')):
 d=json.loads(p.read_text())
 if d.get('selected_design_sha256')!=source or not d.get('functional_passed'):continue
 current[d['group']+'/'+label(d)]=(p,d)
for key,(p,d) in sorted(current.items()):
 if key not in refs:continue
 old=v5/refs[key]['source'].replace(chr(92),'/');od=json.loads(old.read_text());assert all(frozen[n]==h for n,h in od['selected_design_sha256'].items())
 old_case=json.loads((old.parent/'executed_case.json').read_text());new_case=json.loads((p.parent/'executed_case.json').read_text())
 assert all(old_case.get(k)==new_case.get(k) for k in ['vectors_sha256','reference_sha256','ordinary_policy_sha256','samples'])
 assert all(od.get(k)==d.get(k) for k in ['v5_config','v7_config','v6_gate','profile','backpressure_seed','ddr_latency'])
 old_capture=old.parent/'actual_samples.txt';new_capture=p.parent/'actual_samples.txt'
 assert hashlib.sha256(old_capture.read_bytes()).hexdigest()==frozen[old_capture.relative_to(v5).as_posix()]
 before=capture(old_capture);after=capture(new_capture);same=before==after
 new_errors=json.loads((p.parent/'original_golden_errors.json').read_text())
 assert hashlib.sha256(new_capture.read_bytes()).hexdigest()==new_errors['capture_sha256']
 old_error_file=old.parent/'original_golden_errors.json';assert hashlib.sha256(old_error_file.read_bytes()).hexdigest()==frozen[old_error_file.relative_to(v5).as_posix()]
 old_errors=json.loads(old_error_file.read_text())
 assert old_errors['reference_sha256']==new_errors['reference_sha256']
 stages={}
 for n in ['actual_world.hex','actual_kernel.hex','actual_screen.hex']:
  a=old.parent/n;b=p.parent/n
  stages[n]={'available':a.exists() and b.exists()}
  if a.exists() and b.exists():
   assert hashlib.sha256(a.read_bytes()).hexdigest()==frozen[a.relative_to(v5).as_posix()]
   stages[n].update(v5_sha256=hashlib.sha256(a.read_bytes()).hexdigest(),v6_sha256=hashlib.sha256(b.read_bytes()).hexdigest(),equal=a.read_bytes()==b.read_bytes())
 rows.append({'case':key,'DUT_samples_bit_exact_to_v5':same,'original_golden_passed':new_errors['passed'],'classification':'NUMERICAL_PASS' if new_errors['passed'] else 'INHERITED_NUMERICAL_FAILURE' if same and not old_errors['passed'] else 'NEW_OR_UNEXPLAINED_NUMERICAL_FAILURE','stage_captures':stages,'samples':[{'pixel_index':i,'v5_DUT_bits':before.get(i),'v6_DUT_bits':after.get(i)} for i in sorted(set(before)|set(after))]})
if 'G0/cancel' in current and 'G0/development' in current:
 cp=current['G0/cancel'][0].parent;normal=current['G0/development'][0].parent
 cancel={'post_restart_matches_normal_DUT':capture(cp/'actual_samples.txt')==capture(normal/'actual_samples.txt'),'original_golden_passed':json.loads((cp/'original_golden_errors.json').read_text())['passed']}
else:cancel=None
result={'current_source_sha256':source,'scope':'Supplemental v5/v6 bit comparison, DOES NOT replace original Golden error acceptance','cases':rows,'cancel':cancel}
(r/'reports_v6/baseline_output_comparison.json').write_text(json.dumps(result,indent=2));print('Compared',len(rows),'baseline cases; bit-exact',sum(x['DUT_samples_bit_exact_to_v5'] for x in rows),'inherited numerical failures',sum(x['classification']=='INHERITED_NUMERICAL_FAILURE' for x in rows));print('Cancel:',cancel)

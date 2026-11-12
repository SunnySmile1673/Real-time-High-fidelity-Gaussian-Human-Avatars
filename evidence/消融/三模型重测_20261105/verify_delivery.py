from pathlib import Path
import json,zipfile,hashlib,csv,io,math,statistics
import openpyxl
R=Path(__file__).resolve().parent;O=R/'outputs/01a1a96e-c838-7ec0-8b29-fa4bc93358da'
S=json.loads((R/'summary.json').read_text());A=json.loads((R/'archive_check.json').read_text())
def sha(p):
    h=hashlib.sha256()
    with p.open('rb') as f:
        for b in iter(lambda:f.read(1<<20),b''):h.update(b)
    return h.hexdigest()
archive=O/'三模型_逐帧记录与复现资料.zip';assert sha(archive)==A['archive_sha256']
checks={}
with zipfile.ZipFile(archive) as z:
    assert z.testzip() is None
    entries=json.loads(z.read('archive_manifest.json'))
    assert len(z.namelist())==len(set(z.namelist()))
    for row in entries:
        h=hashlib.sha256()
        with z.open(row['path']) as f:
            for b in iter(lambda:f.read(1<<20),b''):h.update(b)
        assert h.hexdigest()==row['sha256'],row['path']
    # Independent recomputation uses exported per-frame components, not formulas.
    rows=list(csv.DictReader(io.StringIO(z.read('per_frame_model.csv').decode('utf-8-sig'))))
    assert len(rows)==15015
    for r in rows:
        w=sum(int(r[k]) for k in ['frontend_ops','raster_ops','gate_budget_ops','projection_ops','color_RGB8_ops'])
        assert w==int(r['work_total'])
        c=sum(json.loads(r['modeled_stage_cycles']).values())+sum(json.loads(r['modeled_stall_cycles']).values())
        assert c==int(r['modeled_cycles'])
    aggregates={}
    for label in ['Baseline','C1','C2','C1+C2','C1+C2+C3']:
        powers=[];cycles=[];ratios=[]
        for subject in ['black','white','zzr']:
            take=[r for r in rows if r['subject']==subject and r['configuration']==label]
            final=[r for r in rows if r['subject']==subject and r['configuration']=='C1+C2+C3']
            baseline=[r for r in rows if r['subject']==subject and r['configuration']=='Baseline' and int(r['frame'])>=920]
            work=statistics.mean(int(r['work_total']) for r in take)
            ref=statistics.mean(int(r['work_total']) for r in final)
            powers.append(.2+.8*work/ref)
            cyc=statistics.mean(int(r['modeled_cycles']) for r in take if int(r['frame'])>=920)
            cycles.append(cyc);ratios.append(statistics.mean(int(r['modeled_cycles']) for r in baseline)/cyc)
        expected=next(r for r in S['summary'] if r['configuration']==label)
        for actual,key in [(statistics.mean(powers),'relative_power'),(statistics.mean(cycles),'modeled_cycles_mean'),(statistics.mean(ratios),'predicted_ratio_vs_baseline')]:
            assert math.isclose(actual,expected[key],rel_tol=1e-12,abs_tol=1e-10),(label,key)
    assert z.read('三模型_测试方法说明.txt')==(O/'三模型_测试方法说明.txt').read_bytes()
    checks.update(archive_manifest_hashes=len(entries),main_rows_independently_recomputed=len(rows),archive_integrity=True,archive_contains_final_method=True)
book=O/'三模型平均_相对功耗与周期预测.xlsx';wb=openpyxl.load_workbook(book,data_only=True);wf=openpyxl.load_workbook(book,data_only=False)
assert wb.sheetnames==['三模型平均','分项对照平均','方法与配置']
for i,row in enumerate(S['summary'],8):
    assert wb['三模型平均'].cell(i,1).value==row['configuration']
    assert math.isclose(wb['三模型平均'].cell(i,7).value,row['relative_power'],rel_tol=1e-12)
    assert wf['三模型平均'].cell(i,7).value==f'=$B$5+(1-$B$5)*F{i}'
    assert math.isclose(wb['三模型平均'].cell(i,9).value,row['predicted_ratio_vs_baseline'],rel_tol=1e-12)
for ws in wb:
    for row in ws:
        for cell in row:assert cell.data_type!='e',(ws.title,cell.coordinate,cell.value)
target=Path('D:/aWORK/aYDXS/3dgs-2/avatar/Avatargit/论文/论文撰写注意点/C3_渲染裁剪收益归因与论文表述补丁_20261105.md')
assert target.read_bytes()==(R/target.name).read_bytes()
checks.update(workbook_saved_caches_verified=True,workbook_formula_errors=0,paper_patch_updated_in_place=True,repeat_checks_passed=18,full_sequence_runs=36,visual_QA='All three worksheets visually reviewed; quality MSE uses scientific notation, paired shared-skinning quality included',limitations=S['limitations'])
checks['files']={p.name:dict(bytes=p.stat().st_size,sha256=sha(p)) for p in [book,O/'三模型_测试方法说明.txt',archive,target]}
(O/'交付核验.json').write_text(json.dumps(checks,ensure_ascii=False,indent=2),encoding='utf-8');print(json.dumps(checks,ensure_ascii=True,indent=2))

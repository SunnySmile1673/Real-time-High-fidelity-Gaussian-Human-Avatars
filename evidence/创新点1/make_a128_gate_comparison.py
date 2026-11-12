from pathlib import Path
import json,hashlib,statistics
R=Path(__file__).resolve().parents[1];O=R/'创新点1';V=Path(r'C:/Users/Administrator/.codex/visualizations/2026/11/01/01a194f1-ce84-7b81-951f-d4b9ebec3310')
NAMES=['Original','Compact','Gate_q0','Gate_q25','Compact_Gate','Gate_q475','Gate_q70']
labels={'Compact':'不启用门控','Gate_q0':'门控全开','Gate_q25':'25%分位校准','Compact_Gate':'冻结部署阈值','Gate_q475':'47.5%分位校准','Gate_q70':'70%分位校准'}
def F(x):return {'formula':x}
sources=[];raw=[];detail=[];summary=[];sheetrow={};records={}
for person,prefix in [('黑裙女a128','黑裙女a128_'),('白夹克男a128','v2_white_jacket_')]:
 data={n:json.loads((O/(prefix+n+'.json')).read_text(encoding='utf-8')) for n in NAMES}
 base={q['frame_id']:q for q in data['Original']['quality'] if q['split']=='test'}
 assert list(base)==list(range(1800,1901))
 for name in NAMES:
  d=data[name];p=O/(prefix+name+'.json');rows=[q for q in d['quality'] if q['split']=='test']
  assert [q['frame_id'] for q in rows]==list(base) and d['parameter_count']==(91017000 if name=='Original' else 6363213)
  source_id=len(sources)+1
  sources.append([source_id,person,name,str(p.relative_to(R)),hashlib.sha256(p.read_bytes()).hexdigest(),d.get('threshold','—'),'冻结部署阈值（训练q=.25）' if name=='Compact_Gate' else d.get('quantile_scan',d.get('quantile','—'))])
  for q in rows:raw.append([person,name,q['frame_id'],q['psnr'],q['flop_equivalents'],q['matmul_mac'],q['active_adapters'],source_id])
  avg=lambda k:statistics.mean(q[k] for q in rows)
  bpsnr=statistics.mean(q['psnr'] for q in base.values());bflop=statistics.mean(q['flop_equivalents'] for q in base.values());gflop=statistics.mean(q['flop_equivalents'] for q in data['Gate_q0']['quality'] if q['split']=='test')
  skip=0 if name=='Original' else 1-avg('active_adapters')/300
  common=6*(63*192+192*128)+6*128*30
  netmac=90624000 if name=='Original' else common+avg('active_adapters')*(128*128+128*30)+(62688 if name not in ['Compact','Original'] else 0)
  record=dict(person=person,configuration=name,frames=101,actual_skip=skip,baseline_psnr=bpsnr,ours_psnr=avg('psnr'),psnr_drop=bpsnr-avg('psnr'),baseline_frontend_flop=bflop,frontend_flop=avg('flop_equivalents'),frontend_flop_reduction=1-avg('flop_equivalents')/bflop,gate_extra_frontend_reduction=(1-avg('flop_equivalents')/gflop) if name.startswith('Gate_') or name=='Compact_Gate' else None,network_mac=netmac,network_mac_reduction=1-netmac/90624000)
  record.update(adapter_full_mac=None if name=='Original' else 6067200,adapter_actual_mac=None if name=='Original' else avg('active_adapters')*20224,adapter_mac_saved=None if name=='Original' else (300-avg('active_adapters'))*20224,adapter_mac_reduction=None if name=='Original' else skip)
  records[(person,name)]=record;summary.append(record)
  row=len(detail)+5;sheetrow[(person,name)]=row
  detail.append([person,name,101,bpsnr,avg('psnr'),F(f'=D{row}-E{row}'),avg('active_adapters'),F(f'=1-G{row}/300') if name!='Original' else '—',bflop,avg('flop_equivalents'),F(f'=1-J{row}/I{row}'),gflop,F(f'=1-J{row}/L{row}') if record['gate_extra_frontend_reduction'] is not None else '—',90624000,netmac,F(f'=1-O{row}/N{row}'),avg('matmul_mac'),source_id])
  detail[-1].extend(['—']*4 if name=='Original' else [6067200,F(f'=G{row}*20224'),F(f'=1-T{row}/S{row}'),F(f'=S{row}-T{row}')])
comparison=[]
for name in NAMES[1:]:
 b=sheetrow[('黑裙女a128',name)];w=sheetrow[('白夹克男a128',name)]
 comparison.append([labels[name],F(f"='逐项结果'!H{b}"),F(f"='逐项结果'!K{b}"),F(f"='逐项结果'!F{b}"),F(f"='逐项结果'!H{w}"),F(f"='逐项结果'!K{w}"),F(f"='逐项结果'!F{w}")])
protocol=[['范围','a128、20K高斯、K1','仅创新点1；各人物测试帧1800..1900共101帧；PSNR为逐帧dB算术平均，Drop=本人物同批Original均值−当前均值。'],['主比较计算量','完整前端方程FLOP','含网络、骨骼和高斯属性等前端处理；不含RGB光栅化、质量指标或创新点2时间更新。节省率=1−当前配置FLOP/本人物同批Original FLOP。'],['数据来源','两批已完成扫描','黑裙女为2026-11-03 a128重测；白夹克为此前冻结a128扫描。使用各自同批Baseline归一化，不合并为同一次测速；本表未重新训练或测量。'],['计数版本','分别保留原始记录','白夹克历史计数与黑裙女重测计数的CPU骨骼等记账存在小差异；完整前端FLOP按各自Baseline计算降幅，不能视为统一版本下绝对FLOP逐项横比；逐项结果另列统一网络MAC解析模型。'],['统一网络MAC','同结构解析模型','Baseline=90624000 MAC；共享主干=6×(63×192+192×128)，共享头=6×128×30，每个活跃Adapter=128×128+128×30；启用门控另加6×128×16+300×(20×8+8)=62688 MAC。不含偏置、ReLU、比较、压缩索引及非网络操作。'],['实际跳过率','1−平均活跃Adapter数/300','门控校准分位不等于评测段实际跳过率；固定阈值不保证每帧固定预算。冻结部署阈值与重新校准的25%分位单列。'],['额外门控收益','相对Gate_q0','在相同压缩架构且门控模块已开启的前提下，比较少执行Adapter带来的前端额外节省；不门控与Original不填该指标。'],['质量性质','开发复测','冻结学生的教师监督包含开发评测姿态，不称独立未见动作测试；阈值扫描不作为未见测试选型。'],['默认展示','黑裙女冻结配置约30%','概览可标~30%，本表保留26.36%实测；白夹克冻结配置为19.79%，分别标注。'],['精度与单位','FP32','全部浮点权重比较为FP32；MAC为一次乘加，FLOP含相应标量算术等价计数；节省逻辑运算量不等于同幅度FPS提升。']]
payload=dict(title='a128 Adapter门控计算量与PSNR对照',output=str(O/'a128_门控比例_计算量与精度对照.xlsx'),sheets=[dict(name='门控对照',headers=['门控设置','黑裙女实际跳过率','黑裙女前端FLOP节省比例','黑裙女PSNR下降dB','白夹克男实际跳过率','白夹克男前端FLOP节省比例','白夹克男PSNR下降dB'],rows=comparison,widths=[30,29,36,31,31,38,33],context='a128，K1，101帧开发测试；FLOP相对各人物同批Baseline，不含RGB；校准分位与实测跳过率分别标注。'),dict(name='逐项结果',headers=['人物','配置','帧数','Baseline PSNR dB','Ours PSNR dB','PSNR下降dB','平均活跃Adapter数','实际跳过率','Baseline前端FLOP','当前前端FLOP','前端FLOP节省比例','Gate_q0前端FLOP','门控额外节省比例','Baseline网络MAC','当前网络MAC','网络MAC节省比例','原记录全前端MAC','来源ID'],rows=detail,widths=[25,28,14,27,25,24,28,24,30,30,30,30,30,30,30,30,30,16],context='网络MAC使用同一结构解析模型；总前端FLOP保留各批原记录；两种边界不混用。'),dict(name='逐帧原始数据',headers=['人物','配置','帧号','PSNR dB','前端FLOP','前端MAC','活跃Adapter数','来源ID'],rows=raw,widths=[26,29,16,23,29,29,26,16],context='每配置101帧；从已完成原始JSON读取，不修改观测值。'),dict(name='范围与协议',headers=['范围','项目','说明'],rows=protocol,widths=[28,40,125]),dict(name='源文件',headers=['来源ID','人物','配置','原始JSON','SHA256','部署或扫描阈值','校准分位或性质'],rows=sources,widths=[15,26,28,75,85,30,32])])
protocol.insert(1,['Adapter单独计算','分母为a128的300个Adapter全部执行','每个Adapter为128→128→30，矩阵MAC=128×128+128×30=20224；全执行=6067200 MAC/帧。当前量=平均活跃数×20224，节省率=1−平均活跃数/300。排除共享主干、共享头、门控网络/阈值判断/索引压缩、骨骼、高斯更新、RGB与创新点2。偏置/ReLU不计入MAC；各Adapter同宽同结构，单独加入这些逐Adapter算术也不会改变节省比例。'])
adapter_rows=[]
for name in NAMES[1:]:
 b=sheetrow[('黑裙女a128',name)];w=sheetrow[('白夹克男a128',name)]
 adapter_rows.append([labels[name],F(f"='逐项结果'!U{b}"),F(f"='逐项结果'!T{b}/1000000"),F(f"='逐项结果'!F{b}"),F(f"='逐项结果'!U{w}"),F(f"='逐项结果'!T{w}/1000000"),F(f"='逐项结果'!F{w}")])
payload['sheets'][1]['headers']+=['全执行Adapter MAC每帧','实际Adapter MAC每帧','Adapter计算节省比例','节省Adapter MAC每帧']
payload['sheets'][1]['widths']+=[34,34,32,34]
payload['sheets'][0]['numberFormats']=[None,'0.00%','0.00%','0.0000','0.00%','0.00%','0.0000']
payload['sheets'][1]['numberFormats']=[None,None,None,'0.0000','0.0000','0.0000','0.0000','0.00%',None,None,'0.00%',None,'0.00%',None,None,'0.00%',None,None]
payload['sheets'][1]['numberFormats'] += ['#,##0','#,##0.0000','0.00%','#,##0.0000']
payload['sheets'].insert(0,dict(name='Adapter阶段对照',headers=['门控设置','黑裙女Adapter节省比例','黑裙女剩余MMAC每帧','黑裙女PSNR下降dB','白夹克男Adapter节省比例','白夹克男剩余MMAC每帧','白夹克男PSNR下降dB'],rows=adapter_rows,widths=[30,36,34,31,38,36,33],numberFormats=[None,'0.00%','0.0000','0.0000','0.00%','0.0000','0.0000'],context='仅Adapter矩阵乘加；分母为同一a128模型300个Adapter全执行的6.0672 MMAC/帧；不计共享主干、门控与其他处理。PSNR Drop仍相对各自原始Baseline。'))
(V/'a128_gate_comparison_payload.json').write_text(json.dumps(payload,ensure_ascii=False),encoding='utf-8')
(O/'a128_门控比例_计算量与精度对照.json').write_text(json.dumps(dict(summary=summary,protocol=protocol,sources=sources),ensure_ascii=False,indent=2),encoding='utf-8')
lines=['# a128门控比例、计算量与PSNR对照','','现有冻结a128扫描数据汇总，未新增训练或测试。黑裙女为2026-11-03批次，白夹克男为此前已冻结a128扫描；各自相对同批Baseline计算，不当作同批测速。','','| 门控设置 | 黑裙女跳过率 | 前端FLOP节省 | PSNR Drop dB | 白夹克男跳过率 | 前端FLOP节省 | PSNR Drop dB |','|---|---:|---:|---:|---:|---:|---:|']
for name in NAMES[1:]:
 b=records[('黑裙女a128',name)];w=records[('白夹克男a128',name)]
 lines.append(f'| {labels[name]} | {b["actual_skip"]:.2%} | {b["frontend_flop_reduction"]:.2%} | {b["psnr_drop"]:.4f} | {w["actual_skip"]:.2%} | {w["frontend_flop_reduction"]:.2%} | {w["psnr_drop"]:.4f} |')
adapter_lines=['','## 仅Adapter阶段','','分母为同一a128模型的全部300个Adapter：6.0672 MMAC/帧。节省比例等于实际跳过比例；不计门控开销、主干、共享头或高斯处理。PSNR Drop仍相对各自原始Baseline。','','| 门控设置 | 黑裙女Adapter节省 | 剩余MMAC每帧 | PSNR Drop dB | 白夹克男Adapter节省 | 剩余MMAC每帧 | PSNR Drop dB |','|---|---:|---:|---:|---:|---:|---:|']
for name in NAMES[1:]:
 b=records[('黑裙女a128',name)];w=records[('白夹克男a128',name)]
 adapter_lines.append(f'| {labels[name]} | {b["adapter_mac_reduction"]:.2%} | {b["adapter_actual_mac"]/1e6:.4f} | {b["psnr_drop"]:.4f} | {w["adapter_mac_reduction"]:.2%} | {w["adapter_actual_mac"]/1e6:.4f} | {w["psnr_drop"]:.4f} |')
lines+=adapter_lines+['']+[a+'：'+b+'。'+c for a,b,c in protocol]
(O/'README_a128_门控比例_计算量与精度对照.md').write_text('\n'.join(lines)+'\n',encoding='utf-8')
print('\n'.join(lines[:12]))

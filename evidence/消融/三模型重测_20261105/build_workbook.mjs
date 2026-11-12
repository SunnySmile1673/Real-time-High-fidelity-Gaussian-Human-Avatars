import fs from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {Workbook,SpreadsheetFile} from '@oai/artifact-tool';
const R=path.dirname(fileURLToPath(import.meta.url));
const d=JSON.parse(await fs.readFile(path.join(R,'summary.json'),'utf8'));
const sharedQuality=JSON.parse(await fs.readFile(path.join(R,'shared_rgb_quality.json'),'utf8')).average;
const out=path.join(R,'outputs/01a1a96e-c838-7ec0-8b29-fa4bc93358da');await fs.mkdir(out,{recursive:true});
const wb=Workbook.create();const main=wb.worksheets.add('三模型平均');const pairs=wb.worksheets.add('分项对照平均');const cfg=wb.worksheets.add('方法与配置');
const navy='#253B57',light='#EAF0F8';
for(const s of [main,pairs,cfg]){s.showGridLines=false;s.getRange('A1:J45').format.font.name='Microsoft YaHei';s.getRange('A1:J45').format.font.size=11;s.getRange('A1:J45').format.verticalAlignment='center';s.getRange('A1:J45').format.rowHeightPx=28;}
function title(s,text){s.getRange('A2').values=[[text]];s.getRange('A2').format.font.size=16;s.getRange('A2').format.font.bold=true;s.getRange('A2:J2').format.rowHeightPx=38;}
function header(s,range){let r=s.getRange(range);r.format.fill=navy;r.format.font.color='#FFFFFF';r.format.font.bold=true;r.format.wrapText=true;r.format.horizontalAlignment='center';r.format.rowHeightPx=48;}
title(main,'720p 相对功耗与周期预测：三模型平均');main.tabColor=navy;
main.getRange('A4').values=[['黑裙女、白衣男、指定目录 zzr；各 120000 步、20000 高斯。']];
main.getRange('A5').values=[['固定项占比']];main.getRange('B5').values=[[.2]];main.getRange('B5').setNumberFormat('0%');main.getRange('B5').format.fill='#FFF0C2';
main.getRange('C5').values=[['用户指定的后备假设，可修改；不是文献通用比例。']];
main.getRange('A7:I7').values=[['配置','总活动 M/帧','前端 M/帧','光栅 M/帧','门控预算 M/帧','归一化活动均值','相对功耗估算','预测周期 M/帧','预测阶段加速比']];header(main,'A7:I7');
main.getRange('A8:I12').values=d.summary.map(r=>[r.configuration,r.work_M,r.frontend_M,r.raster_M,r.gate_M,r.work_ratio,null,r.modeled_cycles_mean/1e6,r.predicted_ratio_vs_baseline]);
main.getRange('G8:G12').formulas=d.summary.map((_,i)=>[`=$B$5+(1-$B$5)*F${i+8}`]);
main.getRange('B8:E12').setNumberFormat('0.00');main.getRange('F8:G12').setNumberFormat('0.0%');main.getRange('H8:I12').setNumberFormat('0.00');main.getRange('A12:I12').format.fill=light;main.getRange('G8:G12').format.font.bold=true;
main.getRange('A14').values=[['先在每个人物内归一化，再等权平均；加速比也先按人物计算。']];
main.getRange('A15').values=[['功耗：每模型 1001 帧；周期：排除开头 20 帧，保留 981 帧。']];
main.getRange('A16').values=[['周期仅覆盖所建模阶段，不含排序、前缀和、列表生成；不是端到端芯片 FPS。']];
main.getRange('A17').values=[['a128 与前端精度在联合配置间固定；C2 已包含 K4 增量更新与 shared384。']];
main.getRange('A18').values=[['最后一行增加当前子瓦片门控及提前终止；纯硬件共享的面积/漏电收益未单独估计。']];
main.getRange('A20:F20').values=[['固定项敏感性',0,.1,.2,.3,.5]];header(main,'A20:F20');main.getRange('B20:F20').setNumberFormat('0%');
for(let i=0;i<5;i++){let row=21+i;main.getRange(`A${row}`).values=[[d.summary[i].configuration]];main.getRange(`B${row}:F${row}`).formulas=[['B','C','D','E','F'].map(c=>`=${c}$20+(1-${c}$20)*$F${8+i}`)];}main.getRange('B21:F25').setNumberFormat('0.0%');
main.getRange('A1:A26').format.columnWidthPx=158;main.getRange('B1:E26').format.columnWidthPx=140;main.getRange('F1:G26').format.columnWidthPx=150;main.getRange('H1:I26').format.columnWidthPx=155;
title(pairs,'分项对照：三模型等权平均');
const exps=['C1_gate','C2_time','C2_space','C3_gate','C3_stop'];const labels=['C1 真实跳过','C2 时间复用','C2 共享蒙皮','C3 子瓦片门控','C3 提前终止'];
pairs.getRange('A5:E5').values=[['实验','ref 预测周期 M','ours 预测周期 M','预测比值均值','测量范围']];header(pairs,'A5:E5');
pairs.getRange('A6:E10').values=exps.map((exp,i)=>{const r=d.diagnostic_average.find(v=>v.experiment===exp);return [labels[i],r.ref_cycles/1e6,r.ours_cycles/1e6,r.ratio,i===0?'网络算子流，其余行范围不同':'所建模阶段，含统一渲染参考'];});pairs.getRange('B6:D10').setNumberFormat('0.00');
pairs.getRange('A12').values=[['C1 的 ref 包含全算后的置零开销；各比值均为分析模型预测。']];
pairs.getRange('A14:E14').values=[['裁剪质量配对','软件相对 PSNR dB','MSE','最大绝对差均值','变化像素均值']];header(pairs,'A14:E14');
const qnames=['gate_only','stop_only','combined'];pairs.getRange('A15:E17').values=qnames.map((q,i)=>{const r=d.diagnostic_average.find(v=>v.experiment==='C3_quality_'+q);return [['仅子瓦片门控','仅提前终止','两者同时开启'][i],r.psnr,r.mse,r.max_abs,r.changed_pixels];});
pairs.getRange('B15:B17').setNumberFormat('0.00');pairs.getRange('C15:C17').setNumberFormat('0.00E+00');pairs.getRange('D15:D17').setNumberFormat('0.0000');pairs.getRange('E15:E17').setNumberFormat('#,##0');
pairs.getRange('A19').values=[['PSNR由三模型平均MSE换算；每模型12帧配对软件RGB，不是GT或整链RTL。']];
const geom=d.diagnostic_average.find(v=>v.experiment==='C2_space_geometry');pairs.getRange('A21:E21').values=[['共享蒙皮几何差异','平均距离','RMSE','P95 均值','最大距离均值']];header(pairs,'A21:E21');pairs.getRange('A22:E22').values=[['模型坐标单位',geom.mean,geom.rmse,geom.p95,geom.max]];pairs.getRange('B22:E22').setNumberFormat('0.000000');
const tr=d.diagnostic_average.find(v=>v.experiment==='C2_weight_trace');pairs.getRange('A24:E24').values=[['K4 执行轨迹','复用帧占比','复用帧周期 M','完整调用帧周期 M','权重需求均值 MB']];header(pairs,'A24:E24');pairs.getRange('A25:E25').values=[['按真实执行时刻归属',tr.hit_rate,tr.hit_frame_cycles/1e6,tr.miss_frame_cycles/1e6,tr.weight_bytes_mean/1e6]];pairs.getRange('B25').setNumberFormat('0.0%');pairs.getRange('C25:E25').setNumberFormat('0.00');
pairs.getRange('A27').values=[['“复用帧”指该时刻没有完整网络调用；前视会把未来锚点的计算提前计入当前帧。']];
pairs.getRange('A29:E29').values=[['共享蒙皮软件RGB','PSNR（均值MSE换算）','三模型平均MSE','最大绝对差均值','变化像素均值']];header(pairs,'A29:E29');pairs.getRange('A30:E30').values=[['Dense55与shared384配对',sharedQuality.psnr_from_mean_mse,sharedQuality.mse,sharedQuality.max_abs_mean,sharedQuality.changed_pixels_mean]];pairs.getRange('B30').setNumberFormat('0.00');pairs.getRange('C30').setNumberFormat('0.00E+00');pairs.getRange('D30').setNumberFormat('0.0000');pairs.getRange('E30').setNumberFormat('#,##0');
pairs.getRange('A32').values=[['同一a128/K1，使用FP32 gsplat比较；不是GT PSNR下降，也不能据此宣称无损。']];
pairs.getRange('A33').values=[['几何存在离群值，图像也有局部差异；完整逐帧指标保留在复核资料。']];
pairs.getRange('A1:A34').format.columnWidthPx=205;pairs.getRange('B1:D34').format.columnWidthPx=175;pairs.getRange('E1:E34').format.columnWidthPx=410;
title(cfg,'方法与配置');
const records=[
['输入','三个不同检查点；900–1900 共1001连续帧；1280×720','asset_audit.json；每次运行 JSON'],
['模型','a128；冻结阈值；黑/白已有资产，zzr固定流程新拟合','冻结学生、银行与源文件哈希见 provenance.json'],
['C2','时间 K4 + 空间 shared384 Top4；骨骼求解每帧执行','各人物独立构建原型与拟合银行，不跨人物套用'],
['精度','前端 FP32；所有行使用相同 P12 核函数与 T 运算','FP32几何与软件 RGB，不等同整链 RTL'],
['C3 配套控制','8×8 子瓦片；Q=5；Tstop 0.0001→0.001','门控、终止分别对照；触发终止项不提交'],
['功耗模型','固定项 + 动态项 × 各人物工作量比例','固定20%为用户假设，动态项80%；统一帧率解释'],
['虚拟计算资源','64 乘法槽、64 加法槽；32bit；8×8点积块','资源数量参考现有结构；a128不是现有a40 RTL'],
['虚拟供数','16 字节/周期；8KiB缓冲；传输与计算串行','逻辑操作数流；不是测得的 DRAM/SRAM 访问'],
['虚拟流水','普通3拍；特殊函数16拍；点积尾部27拍','明确的模型参数；特殊函数延迟未经硬件校准'],
['频率','500MHz 目标值；用于同模型换算','没有声称达到该频率或完成28nm签核'],
['周期范围','前端、FK补计、投影、颜色、光栅、门控及供数','排序、前缀和、列表生成等未计入'],
['聚合','每人物先算比值，再对三个人物等权平均','不会用合并工作量比值代替各人物比值均值'],
['重复检查','36次完整序列；18组配置各重复两次','汇总脚本验证36036条完整计数记录'],
['数值核验','24771条核函数向量；65536项编码查表','局部验证，非整芯片/周期逐拍验证'],
['面积与能耗','面积中性未证明；不输出mm²、W或frames/J','纯资源共享收益未独立标定'],
['来源分类','全部正式结论标为 projected（模型预测）','原始计数、控制参数、命令和冻结资产见复核资料'],
['周期参数文件',d.model_file,d.model_sha256],
];
cfg.getRange('A5:C5').values=[['项目','本轮口径','依据或限制']];header(cfg,'A5:C5');cfg.getRange(`A6:C${5+records.length}`).values=records;cfg.getRange('A1:A24').format.columnWidthPx=145;cfg.getRange('B1:B24').format.columnWidthPx=510;cfg.getRange('C1:C24').format.columnWidthPx=600;
wb.recalculate();const initial=main.getRange('G8:G12').values.map(r=>r[0]);for(let i=0;i<5;i++)if(Math.abs(initial[i]-d.summary[i].relative_power)>1e-10)throw Error('Mean power mismatch');
main.getRange('B5').values=[[.5]];wb.recalculate();for(let i=0;i<5;i++)if(Math.abs(main.getRange(`G${i+8}`).values[0][0]-(.5+.5*d.summary[i].work_ratio))>1e-10)throw Error('Recalculation mismatch');main.getRange('B5').values=[[.2]];wb.recalculate();
const errors=await wb.inspect({kind:'match',searchTerm:'#REF!|#DIV/0!|#VALUE!|#NAME\\?|#N/A|#NUM!|#NULL!',options:{useRegex:true,maxResults:20},summary:'formula error scan'});await fs.writeFile(path.join(out,'formula_check.json'),JSON.stringify(errors));
console.log((await wb.inspect({kind:'table',range:'三模型平均!A7:I12',include:'values,formulas',tableMaxRows:6,tableMaxCols:9,maxChars:2500})).ndjson);
for(const [sheet,range,file] of [['三模型平均','A1:I26','average_preview.png'],['分项对照平均','A1:E34','pairs_preview.png'],['方法与配置','A1:C23','method_preview.png']]){const blob=await wb.render({sheetName:sheet,range,scale:1.3,format:'png'});await fs.writeFile(path.join(out,file),new Uint8Array(await blob.arrayBuffer()));}
const file=await SpreadsheetFile.exportXlsx(wb);await file.save(path.join(out,'三模型平均_相对功耗与周期预测.xlsx'));
await fs.writeFile(path.join(out,'workbook_check.json'),JSON.stringify({mean_power_verified:initial,recalculation_50pct_then_restore_20pct:true,summary_rows:5},null,2));

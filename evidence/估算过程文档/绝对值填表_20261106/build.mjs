import fs from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {FileBlob,SpreadsheetFile} from '@oai/artifact-tool';
const dir=path.dirname(fileURLToPath(import.meta.url));
const root=path.resolve(dir,'../..');
const data=JSON.parse(await fs.readFile(path.join(dir,'计算输入与结果.json'),'utf8'));
const i=data.inputs;
const wb=await SpreadsheetFile.importXlsx(await FileBlob.load(path.join(root,'sota表/sota表表头.xlsx')));
const main=wb.worksheets.getItem('Sheet1'), calc=wb.worksheets.getItem('Sheet2'), notes=wb.worksheets.getItem('Sheet3');
const navy='#263B54',light='#EDF2F7',amber='#FFF2D5';
for(const s of [main,calc,notes]){s.showGridLines=false;s.getRange('A1:H55').format.font.name='Microsoft YaHei';s.getRange('A1:H55').format.font.size=11;s.getRange('A1:H55').format.verticalAlignment='center';s.getRange('A1:H55').format.rowHeightPx=32;}
calc.getRange('A1:D1').values=[['绝对值计算：单一工作点',null,null,null]];
calc.getRange('A2:D2').values=[['28nm / 500MHz / 60FPS；条件性架构预算，不是ASIC实测',null,null,null]];
calc.getRange('A4:D4').values=[['输入／计算步骤','数值','单位','依据或假设']];
const inputRows=[
['目标输出帧率',i.fps,'frame/s','已有面积定容目标；非实测FPS'],
['目标时钟',i.frequency_MHz,'MHz','已有面积模型；未完成STA'],
['假设供电',i.voltage_V,'V','本轮假设，与能耗参考电压一致'],
['目标工艺',i.process_nm,'nm','原表设定；未映射本设计PDK'],
['SRAM有效位',i.SRAM_bits,'bit','面积summary.cases.C1+C2+C3.bom.SRAM_BIT'],
['去除SRAM后的逻辑',i.logic_GE,'GE','10,877,168 - 4,293,304 × 2'],
['NAND2单元面积',i.nand2_um2,'µm²','ARM §8，28nm 9-track，pre-shrink [1]'],
['逻辑放置利用率',i.logic_utilization,'ratio','本轮工程假设65%'],
['物理修复面积增加',i.physical_logic_overhead,'ratio','本轮工程预算10%'],
['SRAM位单元面积',i.SRAM_bit_um2,'µm²/bit','ISSCC 2011 Program 14.4 [3]'],
['SRAM外围面积系数',i.SRAM_macro_overhead,'×','本轮工程假设，非论文宏利用率'],
['普通能量等效活动',i.energy_equivalent_ops,'op/frame','1001帧事件重读；特殊函数按16次等效'],
['整数活动',i.sort_integer_ops+i.compare_convert,'op/frame','排序预算 + 比较/转换计数'],
['逻辑读写量',i.logical_bytes,'B/frame','事件+几何/排序/光栅/RGB预算；非物理流量'],
['普通操作参考能量',i.ordinary_pJ,'pJ/op','FP32乘法历史参考；未领取28nm缩放优惠 [2]'],
['整数操作参考能量',i.integer_pJ,'pJ/op','32bit整数加法参考 [2]'],
['64bit SRAM参考能量',i.SRAM_pJ_per_64bit,'pJ/access','32KiB bank参考，读写同价是假设 [2]'],
['动态时钟/互连附加',i.clock_interconnect_dynamic_overhead,'ratio','本轮预算；不是上一版固定项20%'],
['SRAM漏电密度',i.SRAM_leak_W_per_MiB,'W/MiB','历史100mW/MB量级，按MiB预算 [2]'],
['逻辑漏电密度',i.logic_leak_W_per_mm2,'W/mm²','本轮工程假设20mW/mm²'],
];
calc.getRange('A5:D24').values=inputRows;
calc.getRange('A26:D26').values=[['推导结果','结果','单位','公式含义']];
const builds=[
['逻辑单元面积','=B10*B11/1000000','mm²','GE × 每GE面积'],
['逻辑布局面积','=B27*(1+B13)/B12','mm²','含修复余量和放置空隙'],
['SRAM宏面积','=B9*B14*B15/1000000','mm²','位数 × 位面积 × 外围系数'],
['加速器核心面积','=B28+B29','mm²','非Die；不含pad/PHY'],
['片上SRAM有效容量','=B9/8192','KiB','不含宏取整/ECC/冗余'],
['算术能量','=B16*B19/1000000000+B17*B20/1000000000','mJ/frame','计数 × 单次能量'],
['SRAM访问能量','=B18/8*B21/1000000000','mJ/frame','逻辑字节映射至bank访问的预算'],
['含时钟互连动态能量','=(B32+B33)*(1+B22)','mJ/frame','额外动态开销预算'],
['漏电功耗','=B31/1024*B23+B28*B24','W','SRAM与逻辑分别估算'],
['核心平均功耗','=B34/1000*B5+B35','W','同一个60FPS工作点'],
['单帧能耗','=1000*B36/B5','mJ/frame','平均功耗/目标帧率'],
['帧能效','=B5/B36','frame/J','目标帧率/平均功耗'],
['面积归一吞吐','=B5/B30','frame/s/mm²','目标帧率/核心面积'],
];
calc.getRange('A27:D39').values=builds.map(r=>[r[0],null,r[2],r[3]]);
calc.getRange('B27:B39').formulas=builds.map(r=>[r[1]]);
calc.getRange('B5:B24').format.fill=amber;
calc.getRange('B5:B39').setNumberFormat('#,##0.000');
for(const row of [12,13,22])calc.getRange(`B${row}`).setNumberFormat('0%');
calc.getRange('A41').values=[['[1] ARM Cortex-R PPA Implementation Analysis, 2014, Section 8 (NAND2).']];
calc.getRange('A42').values=[['[2] Horowitz, ISSCC 2014, Fig.1.1.9 / Section 5 (能量与漏电参考).']];
calc.getRange('A43').values=[['[3] ISSCC 2011 Advance Program, Session 14.4 (28nm SRAM bitcell).']];
calc.getRange('A45').values=[['外部锚点URL、逐帧统计和完整假设：同目录《绝对值估算说明.txt》。']];
calc.getRange('A1:A45').format.columnWidthPx=230;calc.getRange('B1:B45').format.columnWidthPx=150;calc.getRange('C1:C45').format.columnWidthPx=135;calc.getRange('D1:D45').format.columnWidthPx=500;
main.getRange('F1').values=[['Ours (EST)']];
main.getRange('A2:A14').values=[['model'],['PSNR (dB)'],['Platform'],['Process (nm)'],['Area (core; mm²)'],['Datatype'],['On-chip SRAM (KiB)'],['Frequency (MHz)'],['Supply Voltage (V)'],['Power (W)'],['Energy Efficiency (frame/J)'],['Area-normalized Throughput\n(frame/s/mm²)'],['Energy per Frame (mJ)']];
main.getRange('F2:F14').values=[['3DGS Avatar'],['—'],['ASIC (analytic)'],[null],[null],['Mixed*'],[null],[null],[null],[null],[null],[null],[null]];
for(const [r,src,fmt] of [[5,8,'0" (target)"'],[6,30,'0.00"†"'],[8,31,'0.0"†"'],[9,6,'0" (target)"'],[10,7,'0.0" (assumed)"'],[11,36,'0.000"†"'],[12,38,'0.0"†"'],[13,39,'0.00"†"'],[14,37,'0.00"†"']]){main.getRange(`F${r}`).formulas=[[`=Sheet2!B${src}`]];main.getRange(`F${r}`).setNumberFormat(fmt);}
main.getRange('A1:A14').format.columnWidthPx=285;main.getRange('B1:E14').format.columnWidthPx=110;main.getRange('F1:F14').format.columnWidthPx=210;
main.getRange('A1:F14').format.rowHeightPx=36;main.getRange('A13:F13').format.rowHeightPx=54;main.getRange('A13').format.wrapText=true;
main.getRange('F2:F14').format.fill=light;main.getRange('F2:F14').format.horizontalAlignment='center';
const footnotes=[
 '† 条件性架构预算估算；60 FPS目标工作点；不是ASIC实测或综合结果。',
 '核心范围含逻辑与SRAM；不含pad/PHY、片外DRAM、主机；面积不称Die。',
 '黑裙女 / 20K高斯 / 1280×720 / a128 / K4；无渲染裁剪，C3仅硬件复用。',
 '* 16b乘法服务 / FP32参考 / P12渲染；INT8银行、UQ1.15权重。质量尚未验证。',
 '500MHz及供数能力未做物理验证；60FPS为条件目标，非已达吞吐。',
 '能效单位frame/J；不可与TOPS/W直接比较。PSNR保留缺失，不套用GPU结果。',
 '假设敏感性：核心面积2.30–4.34mm²；功耗0.145–0.527W；非置信区间。',
 '计算与可编辑假设见Sheet2；配置边界见Sheet3；原始表头文件保留。',
];
for(let k=0;k<footnotes.length;k++){const r=16+k;main.mergeCells(`A${r}:F${r}`);main.getRange(`A${r}`).values=[[footnotes[k]]];main.getRange(`A${r}:F${r}`).format.font.size=10;main.getRange(`A${r}:F${r}`).format.wrapText=true;main.getRange(`A${r}:F${r}`).format.rowHeightPx=32;}
notes.getRange('A1:C1').values=[['工作点与证据边界',null,null]];
const noteRows=[
 ['项目','本轮采用','边界'],
 ['版本','五组面积定容C1+C2+C3','独立于三人物3.858倍的周期模型'],
 ['输入','黑裙女20K，720p，1001帧','既有事件，不读取GPU计时/功率'],
 ['容量','历史最小模型容量75.4058FPS','本次使用60FPS目标；供数/时序需验证'],
 ['前视/播放','K4最多3帧前视；播放偏移78.78ms','60FPS倒数不是端到端响应延迟'],
 ['面积资源','16共享槽，36预处理槽，12物理核等','来自同一份资源清单'],
 ['供数','256逻辑B/cycle','不是已测DRAM带宽/真实bank映射'],
 ['活动','无子瓦片门控，Tstop=1e-4','未叠加3.858倍、55.02%或1.68%优惠'],
 ['SRAM','512KiB + 300×330bit','有效容量，FIFO寄存器另计'],
 ['PSNR','—','最终数值路径未验证，不由PPA推导'],
 ['精度','16b物理乘法服务假设；FP32工作量参考','不能称整个ASIC已通过FP16质量验证'],
 ['面积范围','核心逻辑布局+SRAM宏','不是die，不含外部DRAM/PHY/pad'],
 ['能量系数','45nm 0.9V参考，不做28nm优惠缩放','预算锚点，非本设计工艺库标定'],
 ['新增假设','65%利用率、1.5倍SRAM外围等','Sheet2黄色输入可编辑'],
 ['数值身份','EST：条件性架构预算','不等于Synthesized、Measured或sign-off'],
 ['比较条件','统一分辨率、质量、系统边界和能效单位','不支持当前直接宣称优于外部芯片'],
 ['敏感性','能量81组；面积36组参数组合','参数扫描，非实际范围保证'],
];
notes.getRange('A3:C19').values=noteRows;
notes.getRange('A1:A20').format.columnWidthPx=150;notes.getRange('B1:B20').format.columnWidthPx=440;notes.getRange('C1:C20').format.columnWidthPx=420;
for(const [s,r] of [[main,'A1:F1'],[calc,'A4:D4'],[calc,'A26:D26'],[notes,'A3:C3']]){s.getRange(r).format.fill=navy;s.getRange(r).format.font.color='#FFFFFF';s.getRange(r).format.font.bold=true;}
main.freezePanes.freezeRows(1);calc.freezePanes.freezeRows(4);notes.freezePanes.freezeRows(3);
wb.recalculate();
const expected={30:data.results.core_area_mm2,31:i.SRAM_KiB,36:data.results.power_W,37:data.results.energy_mJ_per_frame,38:data.results.efficiency_frames_per_J,39:data.results.area_eff_fps_per_mm2};
for(const [row,val] of Object.entries(expected)){const actual=calc.getRange(`B${row}`).values[0][0];if(Math.abs(actual-val)>1e-8)throw new Error(`Mismatch B${row}: ${actual} != ${val}`);}
// Recalculation response to an edited input; restore before final export.
calc.getRange('B5').values=[[30]];wb.recalculate();const p30=calc.getRange('B36').values[0][0];if(!(p30<data.results.power_W))throw new Error('FPS sensitivity did not recalculate');calc.getRange('B5').values=[[60]];wb.recalculate();
await fs.writeFile(path.join(dir,'表格核验.json'),JSON.stringify({formulaCrosscheck:'PASS',fpsInputRecalculation:'PASS',powerAt30fps:p30,main:main.getRange('A1:F14').values},null,2));
console.log((await wb.inspect({kind:'match',searchTerm:'#REF!|#DIV/0!|#VALUE!|#NAME\\?|#NUM!',options:{useRegex:true,maxResults:20},maxChars:1000})).ndjson);
for(const [s,r] of [[main,'A1:F23'],[calc,'A1:D45'],[notes,'A1:C19']]){const img=await wb.render({sheetName:s.name,range:r,scale:1,format:'png'});await fs.writeFile(path.join(dir,`${s.name}_preview.png`),new Uint8Array(await img.arrayBuffer()));}
const output=await SpreadsheetFile.exportXlsx(wb);await output.save(path.join(dir,'sota表_Ours绝对值估算.xlsx'));
console.log('EXPORTED');

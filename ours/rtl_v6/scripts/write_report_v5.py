from pathlib import Path
import json
root=Path(__file__).resolve().parents[1]
reports=root/'reports'
status=json.loads((reports/'v5_status.json').read_text(encoding='utf8'))
storage=json.loads((reports/'final_storage_audit.json').read_text(encoding='utf8'))
checks=status['three_checks']
total=status['expected_cases']
lines=[
    '# SkeGS RTL v5 SRAM r02 验收与 DC 入口', '',
    '当前状态为 ' + status['release'] + '。', '',
    '| 项目 | 当前结果 |',
    '| --- | --- |',
    f"| 固定编码系统回归 | {status['completed_functional_fixed_sample_cases']}/{total} |",
    f"| 原始 Golden | {checks['goldentest']}，已对比 {status['original_golden_completed']}/{total}，其中 {status['original_golden_failed']} 个超限 |",
    f"| 大地址型数据存储 | {checks['all_large_storage_SRAM']} |",
    f"| 扇出、DC 和 PPA | {checks['fanout_significantly_reduced_few_remaining']} |", '',
    f"默认 ASIC 顶层有 {storage['macro_count']} 个真实 SRAM 宏。显式 SRAM 占统计数组位的 {storage['SRAM_fraction_of_these_array_bits']:.2%}。筛查范围和保留数组见 [存储审计](存储与验收边界.md)。", '',
    'DC 源码清单为 `profiles/asic_design.f`，顶层为 `skegs_top`。服务器环境和启动入口见 [DC_README.md](../DC_README.md)。', '',
    '仿真直接捕获 DUT 输出。原始 Golden、固定编码结果以及历史版本位级比较分别记录。', '',
]
(reports/'验收与DC入口.md').write_text('\n'.join(lines),encoding='utf8')

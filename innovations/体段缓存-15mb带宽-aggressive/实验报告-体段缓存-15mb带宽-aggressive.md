# 体段缓存 15MB 带宽整形 aggressive 实验报告

## 实验设置

- checkpoint: `/root/autodl-tmp/models/avrex_lbn1_full/chkpnt120000.pth`
- dataset: `/root/autodl-tmp/avatarrex_lbn1`
- 实验目录: `/root/autodl-tmp/mmlphuman/runtime_part_pose_cache_15mb_experiment`
- 源码策略: 不修改原始项目和上一轮体段缓存代码，只新增本轮实验脚本。
- baseline: L1/L2 全局共享、L3 按体段共享后，L4/L5 权重读取 `88.2024 MB/frame`。

## 关键设计

- `head_neck` 每帧精确更新，固定读取 `7.938216 MB/frame`。
- 其它体段 miss 后不整段立即更新，而是拆成 chunk 进入队列。
- 每帧最多调度 1 个非头颈 chunk，使 `head_neck + chunk <= 15 MB`。
- 软件渲染版为了保持画面连续，冷启动无缓存时使用 exact coeff 作为视觉 fallback；实时带宽只统计调度器实际执行的 chunk。

## 汇总结果

| method | PSNR | SSIM | avg MB/frame | peak MB/frame | p95 MB/frame | avg reduction | peak reduction | FPS | SRAM KB |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| baseline | 29.554220 | 0.980039 | 88.202400 | 88.202400 | 88.202400 | 1.000000 | 1.000000 | 2.425340 | 0.000000 |
| cache_aggressive | 26.734030 | 0.975994 | 5.284794 | 88.202400 | 19.404528 | 16.689847 | 1.000000 | 2.526720 | 417.703125 |
| cache_aggressive_15mb_scheduled | 27.590599 | 0.977738 | 13.004954 | 14.847404 | 14.847404 | 6.782216 | 5.940594 | 0.747808 | 395.718750 |

## 结论

- 本轮最大实时 L4/L5 权重读取为 `14.847404 MB/frame`，预算满足状态: `True`。
- 相比 `88.2024 MB/frame` baseline，峰值带宽降低 `5.940594x`。
- 平均带宽为 `13.004954 MB/frame`，平均降低 `6.782216x`。
- 相比 baseline，PSNR 变化 `-1.963621`，SSIM 变化 `-0.002301`。

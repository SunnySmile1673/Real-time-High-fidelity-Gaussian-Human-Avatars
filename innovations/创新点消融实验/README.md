# 创新点消融实验

生成时间：2026-08-01 19:59:31

本目录汇总服务器 `/root/autodl-tmp/mmlphuman` 下已有 12w checkpoint 单点实验真实结果，并新增可变 K 调度器 cycle simulation。

## 真实性声明

- `existing_result`：读取已有 CSV/JSON/log/PNG 产物。
- `simulation`：新增 Python cycle simulator 结果，不是 RTL 或实测硬件。
- 未真实组合运行的 pipeline 不填伪造数值。
- LPIPS/FID 若源实验未计算，保留为 `N/A`。

## 关键产物

- `results/master_summary.csv`
- `results/provenance.json`
- `reports/实验报告-硬件创新点主线.md`
- `figures/`
- `代码/`

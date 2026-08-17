# 大小 MLP 稀疏性检验报告

## 实验对象
- experiment_dir: `/root/autodl-tmp/mmlphuman/small_mlp_sparsity_white_jacket_20260806`
- model: `white_jacket_man_full/chkpnt120000.pth`
- small MLP setting: `first2000_stride2`, 500 epochs, safe/medium/aggressive
- activation frames: `1000` distillation frames

## Medium 档权重稀疏性摘要
| group | numel | exact zero | <=1e-3 | <=1e-2 | INT8 zero per tensor | INT8 zero per anchor |
|---|---:|---:|---:|---:|---:|---:|
| adapter | 1535400 | 0.0002% | 1.1775% | 11.2888% | 7.6915% | 3.6777% |
| part_head | 23220 | 0.0000% | 2.1662% | 20.6245% | 1.0121% | 1.0121% |
| trunk | 221952 | 0.0000% | 0.5109% | 4.9614% | 2.4708% | 2.4708% |

## Medium 档激活稀疏性摘要
| activation | exact zero | <=1e-3 | <=1e-2 | mean abs |
|---|---:|---:|---:|---:|
| trunk_output_feature | 0.0000% | 0.0690% | 0.6882% | 1.07088 |
| adapter_hidden_pre_relu | 0.0000% | 0.0144% | 0.1462% | 4.54652 |
| adapter_hidden_post_relu | 52.0304% | 52.0375% | 52.1034% | 2.17756 |
| adapter_delta | 0.0000% | 0.2180% | 2.1967% | 1.01418 |
| output_coeff | 0.0000% | 0.2298% | 2.2787% | 1.04551 |

## 判断
ZeroBlade 风格稀疏跳过是否值得做，主要看 adapter 权重 INT8 后零值率、adapter 行级近零比例、以及 adapter hidden ReLU 后零率。
如果只有 ReLU 激活具有明显稀疏，而权重/行级稀疏很弱，更适合先做 Booth/定点 MAC 原型，再把激活零跳过作为轻量增强；不宜把复杂 HiSparse row-skipping 作为主设计。

完整 CSV/JSON 位于 `results_generalization_v2/sparsity/`。

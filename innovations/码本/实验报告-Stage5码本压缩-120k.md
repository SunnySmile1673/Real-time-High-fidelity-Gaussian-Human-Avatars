# Stage 5 Basis 码本压缩实验报告（120k checkpoint）

## 1. 实验设置

- 服务器：`ssh avat2r`
- 仓库目录：`/root/autodl-tmp/mmlphuman`
- 实验目录：`/root/autodl-tmp/mmlphuman/codebook_experiment`
- 使用 checkpoint：`/root/autodl-tmp/models/avrex_lbn1_full/chkpnt120000.pth`
- 本地代码留档目录：`D:\aWORK\aYDXS\3dgs-2\avatar\创新点实验\码本\代码`
- 约束：没有修改、重命名、删除现有项目代码；实验脚本、私有依赖、结果、报告均为新增文件。

## 2. Stage 5 basis 原始空间

120k checkpoint 中 6 个 Stage 5 basis 总大小为 **24.60 MiB**。

| basis | shape | 原始大小 |
| --- | --- | ---: |
| `dxyz_bs` | `[10000, 15, 3]` | 1.717 MiB |
| `sh0_bs` | `[20000, 15, 1, 3]` | 3.433 MiB |
| `shN_bs` | `[20000, 15, 3, 3]` | 10.300 MiB |
| `scaling_bs` | `[20000, 15, 3]` | 3.433 MiB |
| `rotation_bs` | `[20000, 15, 4]` | 4.578 MiB |
| `opacity_bs` | `[20000, 15]` | 1.144 MiB |

## 3. 码本压缩结果

本轮渲染评估使用 `K=128`，每个属性独立码本。码本大小按 `codebook + index` 统计，index 对每个向量存一个编号。

| 配置 | 被压缩 basis | 原始大小 | 码本表示大小 | 压缩倍率 |
| --- | --- | ---: | ---: | ---: |
| `sh_only` | `sh0_bs + shN_bs` | 13.733 MiB | 0.578 MiB | 23.76x |
| `sh_opacity` | `sh0_bs + shN_bs + opacity_bs` | 14.877 MiB | 0.865 MiB | 17.21x |
| `sh_opacity_scaling` | `sh0_bs + shN_bs + opacity_bs + scaling_bs` | 18.311 MiB | 1.152 MiB | 15.89x |

单属性观察：

- `sh0_bs` 在 K=128 下约 **11.94x** 压缩，MSE 为 `3.42e-05`。
- `shN_bs` 在 K=128 下约 **35.46x** 压缩，MSE 为 `0`。这说明 120k checkpoint 中高阶 SH basis 当前基本为零或未被有效启用，压缩它不会带来画质损失，但这也意味着它对“真正高阶颜色细节”的代表性有限。
- `opacity_bs` 在 K=128 下约 **3.99x** 压缩，MSE 为 `5.75e-05`。
- `scaling_bs` 在 K=128 下约 **11.94x** 压缩，MSE 为 `2.97e-04`，比 SH/opacity 更敏感。

## 4. 渲染指标

渲染评估使用 80 帧。PSNR 使用全图计算；SSIM 为加速实验流程，对大图做等步长采样后计算。服务器环境没有 `lpips` 包，因此 LPIPS 记为 `NaN`，未作为结论依据。

| 方法 | 帧数 | PSNR | 相对 baseline | SSIM | 相对 baseline |
| --- | ---: | ---: | ---: | ---: | ---: |
| `baseline` | 80 | 28.7367 | 0.0000 | 0.977485 | 0.000000 |
| `sh_only` | 80 | 28.7364 | -0.0003 | 0.977395 | -0.000090 |
| `sh_opacity` | 80 | 28.7364 | -0.0003 | 0.977394 | -0.000091 |
| `sh_opacity_scaling` | 80 | 28.7631 | +0.0264 | 0.977221 | -0.000264 |

指标结论：

- 只压 `sh0_bs + shN_bs` 时，PSNR 几乎不变，SSIM 只下降约 `0.00009`，首轮结果非常稳。
- 继续加入 `opacity_bs` 后，指标几乎没有额外恶化，说明 opacity 在本 checkpoint 上也适合优先尝试码本化。
- 加入 `scaling_bs` 后 SSIM 下降略多，但仍很小；PSNR 小幅上升可能来自近似重构带来的轻微平滑，不应过度解读，需要更多帧和 LPIPS 复验。

## 5. 可视化结果

服务器已生成 4 张横向对比图：

- `/root/autodl-tmp/mmlphuman/codebook_experiment/figures/comparison_00000000.png`
- `/root/autodl-tmp/mmlphuman/codebook_experiment/figures/comparison_00000020.png`
- `/root/autodl-tmp/mmlphuman/codebook_experiment/figures/comparison_00000040.png`
- `/root/autodl-tmp/mmlphuman/codebook_experiment/figures/comparison_00000060.png`

每张图从左到右是：GT、baseline、SH only、SH + opacity、SH + opacity + scaling。

## 6. 结论

在 120k checkpoint 上，Stage 5 basis 的后训练码本化方向是成立的。最稳妥的第一优先级是：

1. 先压 `sh0_bs + shN_bs`。
2. 再加入 `opacity_bs`。
3. `scaling_bs` 可以作为第二阶段尝试，但要配合更多帧、LPIPS 和局部纹理观察。

本轮最关键证据是：`sh_only` 把 13.733 MiB 的 SH basis 变成约 0.578 MiB，压缩 **23.76x**，80 帧 PSNR 只下降 **0.0003 dB**，SSIM 只下降 **0.00009**。这足以支持后续把 codebook 解释成硬件友好的“片上共享模板库 + index 流式读取”方向。

## 7. 局限与下一步

- 120k checkpoint 里 `shN_bs` 量化误差为 0，说明高阶 SH basis 当前未充分体现高频颜色细节。若要验证高阶 SH 的真实压缩风险，建议再用更晚 checkpoint 复验。
- 本轮没有安装全局依赖；`ninja` 被安装在实验目录私有 `deps` 下，只服务本实验。`pytorch3d` 和 `torch_pca` 通过新增启动壳提供最小兼容，不改原仓库。
- LPIPS 未计算，因为服务器环境缺少 `lpips` 包。下一轮若允许新增私有依赖，可把 `lpips` 也装到实验目录下补齐。
- 建议下一轮增加：更多帧、局部 crop 指标、`rotation_bs`/`dxyz_bs` 敏感性渲染、以及 K=64/256 的渲染对比。

## 8. 交付物位置

服务器：

- 报告：`/root/autodl-tmp/mmlphuman/codebook_experiment/实验报告-Stage5码本压缩-120k.md`
- 英文自动报告：`/root/autodl-tmp/mmlphuman/codebook_experiment/Stage5_Basis_Codebook_Experiment_Report.md`
- 结果表：`/root/autodl-tmp/mmlphuman/codebook_experiment/results`
- 渲染图：`/root/autodl-tmp/mmlphuman/codebook_experiment/renders`
- 对比图：`/root/autodl-tmp/mmlphuman/codebook_experiment/figures`
- 实验代码：`/root/autodl-tmp/mmlphuman/codebook_experiment/*.py`

本地：

- 报告：`D:\aWORK\aYDXS\3dgs-2\avatar\创新点实验\码本\实验报告-Stage5码本压缩-120k.md`
- 实验代码：`D:\aWORK\aYDXS\3dgs-2\avatar\创新点实验\码本\代码`

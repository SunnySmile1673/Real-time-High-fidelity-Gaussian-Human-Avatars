# Codex 执行方案：Stage 5 Basis 码本压缩软件验证

## 1. 任务目标

基于当前仓库已有训练好的 checkpoint，完成一版**后训练码本化实验**，重点验证：

1. `Stage 5` basis 经过 codebook 压缩后能节省多少空间。
2. 替换 basis 后，渲染指标 `PSNR / SSIM / LPIPS` 会下降多少。
3. 哪些 basis 属性最适合优先做码本。

本任务默认**不修改主训练流程**，优先做：

- checkpoint 后处理
- basis 替换
- 直接评估

如果结果合理，再规划后续微调。

---

## 2. 工作边界

### 允许做的事

1. 读取已有 checkpoint
2. 提取 `Stage 5` basis 张量
3. 编写单独实验脚本
4. 生成压缩后 checkpoint 或运行时替换逻辑
5. 运行已有评估/渲染脚本
6. 生成表格、日志、图像结果

### 暂不做的事

1. 不改主训练 `train.py` 流程
2. 不做 end-to-end 联合码本训练
3. 不先动 `Stage 3` MLP
4. 不先压 `encoder_feat_params`

---

## 3. 重点代码位置

### checkpoint 读取与恢复

- [train.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/train.py:62)
- [net_vis.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/net_vis.py:43)
- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:103)
- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:160)

### Stage 5 basis 定义

- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:485)
- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:486)
- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:487)
- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:488)
- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:489)
- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:490)

对应张量：

1. `dxyz_bs`
2. `sh0_bs`
3. `shN_bs`
4. `scaling_bs`
5. `rotation_bs`
6. `opacity_bs`

### Stage 5 basis 使用位置

- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:212)
- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:266)
- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:348)
- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:387)
- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:406)
- [gaussian_model.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/scene/gaussian_model.py:410)

---

## 4. 推荐的实验分阶段执行

## Phase A：checkpoint 解析与空间统计

### 目标

确认 basis 张量真实形状与存储大小，并输出基线统计。

### 任务

1. 选择一个代表性 checkpoint
   - 优先 `_full_avrex_lbn1/chkpnt24000.pth` 或当前最完整模型
2. 编写脚本读取 checkpoint
3. 提取以下张量并统计：
   - shape
   - dtype
   - numel
   - bytes
   - MB
4. 输出一张 baseline 表

### 产物

建议文件：

- `analyze_basis_checkpoint.py`
- `basis_size_baseline.json`
- `basis_size_baseline.md`

---

## Phase B：仅做后训练码本化，不做渲染

### 目标

先验证空间压缩率，不引入渲染复杂度。

### 任务

1. 优先只处理：
   - `sh0_bs`
   - `shN_bs`
2. 后续再加入：
   - `opacity_bs`
   - `scaling_bs`
   - `rotation_bs`

### 推荐压缩配置

对每个张量测试：

- `K = 16`
- `K = 32`
- `K = 64`
- `K = 128`
- `K = 256`

### 推荐形式

先做最简单版本：

1. 展平成向量块
2. 做 `k-means` 或向量量化
3. 生成：
   - `codebook`
   - `index`
4. 计算总大小：
   - codebook bytes
   - index bytes
   - optional metadata bytes

### 建议实现顺序

1. 先做单属性单码本
2. 再做分属性码本
3. 不急着上 residual

### 产物

- `fit_codebook_basis.py`
- `codebook_stats.json`
- `codebook_stats.md`

---

## Phase C：basis 替换后做渲染评估

### 目标

验证码本近似带来的画质损失。

### 实施方式

两种都可以，优先选实现更稳的一种：

#### 方式 1：生成“压缩版 checkpoint”

把原 basis 用码本重构后的近似值替换掉，再保存成新 checkpoint。

优点：

- 和现有测试脚本兼容性最好
- 不需要侵入 `GaussianModel`

#### 方式 2：运行时 monkey patch basis

在脚本里加载原 checkpoint 后，直接把 basis 参数替换成重构值。

优点：

- 实验迭代快

### 评估脚本

优先复用：

- [test.py](/D:/aWORK/aYDXS/3dgs-2/avatar/mmlphuman-master/test.py:173)

如果仓库里已有现成 metric 脚本，可优先复用 `experiments` 目录下工具。

### 需要测的指标

1. `PSNR`
2. `SSIM`
3. `LPIPS`
4. 可选：渲染耗时变化

### 建议评估配置

至少保留：

1. 原始 checkpoint
2. `SH` only codebook
3. `SH + opacity`
4. `SH + opacity + scaling`

### 产物

- `eval_codebook_render.py`
- `render_metrics_codebook.json`
- `render_metrics_codebook.md`
- 若干对比图输出目录

---

## Phase D：可选短程微调

### 仅在下列条件满足时进入

1. 空间收益明显
2. 指标掉点中等
3. 肉眼上还能接受，但有恢复空间

### 微调建议

优先不改主训练逻辑，只做最小变更：

1. 用码本重构值初始化压缩模型
2. 固定或半固定 codebook
3. 微调少量 iteration

### 当前不是第一优先级

本轮任务先把 Phase A/B/C 做完。

---

## 5. 推荐先压哪些 basis

### 优先级 1

- `sh0_bs`
- `shN_bs`

原因：

1. 体积最大
2. 对总带宽影响最大
3. 最能体现码本是否值得做

### 优先级 2

- `opacity_bs`

原因：

- 往往更容易压

### 优先级 3

- `scaling_bs`
- `rotation_bs`

原因：

- 更敏感，建议第二阶段再上

### 优先级 4

- `dxyz_bs`

原因：

- 位置相关失真更容易破坏几何稳定性

---

## 6. 结果判定标准

## 成功

若出现以下情况，可判定码本方向值得继续：

1. `Stage 5` basis 总空间下降明显
2. `SH` basis 压缩后画质只小幅下降
3. novel pose 下高频细节仍可接受
4. codebook + index 总体明显优于 dense basis

## 暂不推荐推进

若出现以下情况，需要谨慎：

1. `K` 很大时才勉强不掉点
2. 压缩后胸口文字/袜子/褶皱明显糊掉
3. index + codebook 后总收益不大
4. 各属性都对码本过于敏感

---

## 7. 交付物清单

本轮建议至少交付：

1. 一份 baseline 空间统计
2. 一份 codebook 压缩统计
3. 一份渲染指标对比表
4. 一组局部图像对比
5. 一段结论摘要

建议最终目录结构：

`D:\aWORK\aYDXS\3dgs-2\avatar\创新点实验\码本\`

包含：

1. `实验方案-给我看的.md`
2. `实验方案-给Codex看的.md`
3. `scripts/`
4. `results/`
5. `figures/`

---

## 8. Codex 执行顺序建议

1. 先做 Phase A，拿真实 basis 大小
2. 再做 Phase B，只压 `sh0_bs / shN_bs`
3. 再做 Phase C，直接渲染评估
4. 最后根据结果决定是否扩到其他属性

不要一开始就：

- 压所有 basis
- 做 residual
- 改主训练
- 做联合优化

先把最小可行证据链跑通。


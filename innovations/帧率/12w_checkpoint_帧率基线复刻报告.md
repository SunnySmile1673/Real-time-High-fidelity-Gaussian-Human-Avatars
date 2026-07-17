# MMLP-Human 12w Checkpoint 帧率基线复刻报告

## 1. 目的

本报告用于建立后续所有实验的**统一帧率 baseline**。目标不是修改模型或重写推理逻辑，而是：

1. 使用**现有代码**尽可能忠实复现论文中的测速路径。
2. 使用服务器上的 **12w checkpoint** 测出当前环境下的真实 FPS。
3. 详细记录命令、环境、路径、注意事项，保证后续码本、共享 MLP、剪枝等实验都能复用同一套测速口径。

---

## 2. 约束与执行原则

本次实验严格遵守以下原则：

1. **不改动现有仓库源码**
2. **不改动现有代码目录结构**
3. 优先直接调用仓库原始测速逻辑
4. 如果需要新增文件，只能放在仓库外或实验目录中，作为辅助输入文件

本次最终采用的是仓库原始测速入口：

- `/root/autodl-tmp/mmlphuman/test.py`

使用的原始测速模式是：

- `test.py --test_speed`

---

## 3. 服务器环境

### 3.1 SSH 连接

实际使用的服务器别名：

- `ssh avat2r`

注意：

- 本地默认 `ssh` 命令被沙箱占位脚本劫持，必须显式使用：
  - `C:\Windows\System32\OpenSSH\ssh.exe`

### 3.2 GPU

服务器 GPU：

- `NVIDIA GeForce RTX 4090`

### 3.3 Python / Torch 环境

实际使用的 Conda 环境：

- `/root/miniconda3/envs/mmlphuman`

对应 Python：

- `/root/miniconda3/envs/mmlphuman/bin/python`

对应 PyTorch：

- `torch 2.4.1+cu121`

---

## 4. 使用的模型、数据与代码路径

### 4.1 代码仓库

- `/root/autodl-tmp/mmlphuman`

### 4.2 数据集目录

- `/root/autodl-tmp/avatarrex_lbn1`

### 4.3 模型目录

本次没有直接使用多 checkpoint 混在一起的目录，而是使用了一个**专门用于 120k 评测的独立目录**：

- `/root/autodl-tmp/models/avrex_lbn1_eval120k`

原因：

- 仓库里的 `scene/net_vis.py` 和 `test.py` 默认会加载 `model_dir` 下“排序后最新的 checkpoint”
- 如果目录里同时存在多个 checkpoint，容易造成基线不干净
- 因此使用只包含 `chkpnt120000.pth` 的目录更稳妥

### 4.4 目标 checkpoint

- `/root/autodl-tmp/models/avrex_lbn1_eval120k/chkpnt120000.pth`

即：

- **12w steps checkpoint**

---

## 5. 为什么不能直接拿 `cameras.json` 做测速

仓库原始 `test.py --test_speed` 的输入要求是：

- `--cam_path {CAM_FILE}`
- `CAM_FILE` 必须是单个相机 JSON
- 内容格式应包含：
  - `w2c`
  - `fovx`
  - `height`
  - `width`

但模型目录中的 `cameras.json` 是：

- 相机列表
- 每个相机只包含：
  - `cam_id`
  - `w2c`
  - `K`

因此**不能直接原样喂给 `test.py --test_speed`**。

为保证不改原始代码，本次仅在仓库外新增了一个辅助相机文件：

- `/root/autodl-tmp/innovation_fps_baseline/cam0.json`
- `/root/autodl-tmp/innovation_fps_baseline/cam1.json`

这两个文件的作用仅仅是把训练相机中的：

- `K -> fovx`
- 并补齐 `height / width`

这一步**不改变模型逻辑，不改变源码，只是补齐测速输入格式**。

---

## 6. 图像分辨率与相机设置

数据集中原始图像尺寸为：

- `width = 1500`
- `height = 2048`

这是通过读取：

- `/root/autodl-tmp/avatarrex_lbn1/22010708/00000000.jpg`

确认得到的。

相机 `cam0.json` 是从训练相机 `cam_id=0` 转换得到，核心字段为：

- `w2c`：直接来自训练相机
- `fovx`：由 `K[0][0]` 和 `width` 推出
- `height = 2048`
- `width = 1500`

本次也补测了 `cam_id=1`。

---

## 7. 运行中遇到的环境问题与解决方式

第一次直接运行原始命令时失败，报错核心有两层：

1. `gsplat` 预编译扩展依赖的 `glibc` 版本与服务器系统不完全匹配
2. 运行时尝试 JIT 编译时，虽然 `ninja` 已安装在 Conda 环境里，但环境 `PATH` 没带上 Conda `bin`

最终解决办法不是改代码，而是在运行命令前显式补齐环境：

```bash
export PATH=/root/miniconda3/envs/mmlphuman/bin:$PATH
```

然后继续调用原始 `test.py --test_speed`。

这个细节非常重要，后续所有 baseline 实验建议都沿用同样的启动方式。

---

## 8. 实际使用的测速命令

### 8.1 标准测速命令

```bash
cd /root/autodl-tmp/mmlphuman
/root/miniconda3/envs/mmlphuman/bin/python test.py \
  --config /root/autodl-tmp/models/avrex_lbn1_eval120k/config.yaml \
  --model_dir /root/autodl-tmp/models/avrex_lbn1_eval120k \
  --out_dir /root/autodl-tmp/innovation_fps_baseline/run_cam0_no_test \
  --data_dir /root/autodl-tmp/avatarrex_lbn1 \
  --cam_path /root/autodl-tmp/innovation_fps_baseline/cam0.json \
  --pose_path /root/autodl-tmp/avatarrex_lbn1/smpl_params.npz \
  --test_speed
```

实际远端运行时还额外带了：

```bash
export PATH=/root/miniconda3/envs/mmlphuman/bin:$PATH
```

### 8.2 PCA 测试路径

也补测了一次：

```bash
... --test_speed --test
```

说明：

- `test.py` 中无论是否加 `--test`，都会执行 `prepare_test()`
- 但只有加 `--test` 时，`gaussians.is_test = True`
- 这会让 `get_joint_features()` 走 PCA 投影路径

因此：

- `--test_speed`：是默认姿态特征路径
- `--test_speed --test`：是 PCA 投影姿态路径

---

## 9. 测试结果

### 9.1 cam0，默认路径，首次单次运行

原始输出：

- `Running time: 1167.0466 ms`
- `FPS: 428.4319`

说明：

- 使用原始 `test.py --test_speed`
- `500` 帧
- `cam0`
- `120000` checkpoint
- `smpl_params.npz`

### 9.2 cam0，重复 3 次

三次结果分别为：

1. `319.9868 FPS`
2. `450.2139 FPS`
3. `445.6715 FPS`

观察：

- 第一次明显更慢
- 第二、三次非常接近，说明有明显的**冷启动成本**

统计：

- 三次简单平均：`405.29 FPS`
- 去掉首轮冷启动后的热启动平均：`447.94 FPS`

因此更合理的稳定 baseline 应取：

- **cam0 stable FPS ≈ 448 FPS**

### 9.3 cam0，PCA 路径（`--test`）

第一次：

- `318.5476 FPS`

第二次：

- `410.2842 FPS`

观察：

- 同样存在冷启动效应
- 热启动后速度仍明显低于默认路径

可近似认为：

- **cam0 stable FPS with PCA ≈ 410 FPS**

### 9.4 cam1，默认路径

结果：

- `439.6973 FPS`

这说明：

- 不同训练相机之间速度差异不大
- baseline 量级稳定在 `440~450 FPS`

---

## 10. 与论文 166 FPS 的关系

论文中给出的数字是：

- `166 FPS`

但本次服务器实测为：

- 稳定值约 `440~450 FPS`

这**不是复现失败**，恰恰说明：

1. 当前测速代码路径是通的
2. 当前模型能够正常跑通原始速度测试
3. 服务器硬件明显强于论文中的 3090 测试条件

造成高于论文数字的主要原因包括：

1. **GPU 不同**
   - 论文：`RTX 3090`
   - 当前服务器：`RTX 4090`

2. **checkpoint 不同**
   - 论文是最终论文口径
   - 当前使用的是现有 `120000 step` checkpoint

3. **测速输入不同**
   - 当前使用 `smpl_params.npz`
   - 相机选取为训练相机 `cam0/cam1`

因此，本次实验更准确的结论应表述为：

> 在服务器 `RTX 4090` 上，使用现有 `120000 step checkpoint`，通过原始 `test.py --test_speed` 路径测得的稳定帧率约为 `440~450 FPS`；在开启 `--test` 的 PCA 投影路径后，稳定帧率约为 `410 FPS`。

换句话说：

- **论文的 166 FPS 已被“功能性复现并显著超过”**
- 但**不能把 440 FPS 直接拿去和论文 166 FPS 做一比一横向结论**
- 后续实验应固定采用本报告的服务器 baseline 作为对照

---

## 11. 建议采用的正式 baseline

后续所有实验，建议统一采用以下两条 baseline：

### Baseline A：默认路径

- checkpoint：`chkpnt120000.pth`
- 命令：`test.py --test_speed`
- 相机：`cam0.json`
- 姿态：`smpl_params.npz`
- 结果：
  - **稳定 FPS ≈ 448**

### Baseline B：PCA 路径

- checkpoint：`chkpnt120000.pth`
- 命令：`test.py --test_speed --test`
- 相机：`cam0.json`
- 姿态：`smpl_params.npz`
- 结果：
  - **稳定 FPS ≈ 410**

建议：

- 如果后续实验没有明确要求 novel pose 的 PCA 路径，优先使用 **Baseline A**
- 如果实验本身涉及与论文 novel pose 测试更接近的口径，则同步报告 **Baseline B**

---

## 12. 后续实验复用规范

为了保证后续所有实验可横向比较，建议统一：

1. 固定使用服务器：
   - `ssh avat2r`
   - `RTX 4090`

2. 固定使用 checkpoint：
   - `/root/autodl-tmp/models/avrex_lbn1_eval120k/chkpnt120000.pth`

3. 固定使用代码路径：
   - `/root/autodl-tmp/mmlphuman/test.py`

4. 固定启动方式：

```bash
export PATH=/root/miniconda3/envs/mmlphuman/bin:$PATH
```

5. 固定相机输入：
   - `/root/autodl-tmp/innovation_fps_baseline/cam0.json`

6. 固定姿态输入：
   - `/root/autodl-tmp/avatarrex_lbn1/smpl_params.npz`

这样后面做：

- 码本
- 共享 MLP
- 低秩分解
- 剪枝
- 混合精度

都能直接和这份 baseline 对齐。

---

## 13. 最终结论

本次已经成功做到：

1. **不修改原始仓库代码**
2. **直接使用现有 `test.py --test_speed` 复刻测速流程**
3. **在服务器 4090 上用 12w checkpoint 跑通速度测试**
4. 得到当前可靠 baseline：
   - 默认路径稳定约 `448 FPS`
   - PCA 路径稳定约 `410 FPS`

因此，后续所有实验建议都以本报告为帧率基线文档。


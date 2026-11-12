# SkeGS DAC 论文交接仓库

本分支按 [DAC 论文草稿](paper/DAC论文草稿.docx) 组织源码和实验数据，供协作者接续论文撰写。草稿 SHA256 为 `cd30d7781385a0a34200819acf2651e66914a3a79266699ce62430858e88971b`。本分支为独立交接快照，不改变 main。

## 建议阅读顺序

1. [交接说明](交接说明.md)：论文主线、冻结数字和各部分入口。
2. [方法细节与源码对应](docs/方法细节与源码对应.md)：S_i、阈值 t、训练分位数、共享头、残差 bank、K4 状态关系。
3. [实验与代码导航](docs/实验与代码导航.md)：Baseline、最终软件、C1/C2/C3、联合消融和 RTL。
4. [论文冻结数据](final_data/草稿最终数据.csv)、[FP16容量换算](final_data/草稿FP16网络容量换算.csv)、[图表数据](final_data/README.md)。
5. [运行与资产说明](运行与资产说明.md)、[公开分支资产说明](docs/公开分支资产说明.md)。

## 获取与核验

```bash
git lfs install
git clone --branch codex/dac-paper-handoff-20261112 --single-branch https://github.com/SunnySmile1673/Real-time-High-fidelity-Gaussian-Human-Avatars.git
git lfs pull
python tools/verify_handoff.py
```

大型原始实验归档及 RTL 输入使用 Git LFS，需完整拉取后校验。源码是原实验快照，Linux/CUDA/依赖和数据资产恢复步骤见运行说明；不是已在新机器验证的一键安装包。不要直接执行历史 cleanup/archive/promote 管理脚本。

数据分层：`final_data` 保存草稿选定值；`evidence` 保存原始实验及计算过程；`provenance` 保存来源、校验和历史说明。原始文件不改值，软件实测、模型估算和草稿表述按各自范围引用。

现有基线保留其 MIT LICENSE；第三方材料仍遵守各自许可，不为整包另行授予统一许可证。SMPL-X、厂商工艺 IP 与大型模型资产不发布到本公开分支，详见资产说明。

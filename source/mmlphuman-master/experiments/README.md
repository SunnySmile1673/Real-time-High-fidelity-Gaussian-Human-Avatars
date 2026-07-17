# Experiments 实验代码目录

本目录用于保存和主项目源码直接关联的实验代码。

如果某个实验只是独立分析脚本，优先放在仓库根目录的 `innovations/` 中；如果实验需要直接调用主工程内部模块、配置或训练/渲染入口，则可以放在本目录下。

## 推荐约定

```text
experiments/
├── README.md
└── innovation/
    ├── README.md
    ├── small_mlp/
    ├── sparse/
    ├── codebook/
    ├── part_cache/
    └── part_async/
```

`innovation/` 下的内容应视为研究实验代码，不属于原始项目主线实现。提交前应确认其中没有 checkpoint、缓存或大体积中间文件。


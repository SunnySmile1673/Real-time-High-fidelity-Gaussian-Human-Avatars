#!/usr/bin/env bash
set -euo pipefail

ROOT=/root/autodl-tmp/mmlphuman
EXP="$ROOT/experiment"

mkdir -p "$EXP"

copy_if_exists() {
  local src="$1"
  local dst="$2"
  if [ -e "$src" ]; then
    mkdir -p "$(dirname "$dst")"
    cp -a "$src" "$dst"
  fi
}

copy_glob_if_exists() {
  local pattern="$1"
  local dst_dir="$2"
  mkdir -p "$dst_dir"
  shopt -s nullglob
  for src in $pattern; do
    cp -a "$src" "$dst_dir/"
  done
  shopt -u nullglob
}

copy_glob_if_exists "$ROOT/codebook_experiment/*.py" "$EXP/码本/code"
copy_if_exists "$ROOT/codebook_experiment/deps" "$EXP/码本/deps"

copy_glob_if_exists "$ROOT/sparse_experiment/*.py" "$EXP/稀疏/code"
copy_if_exists "$ROOT/sparse_experiment/code" "$EXP/稀疏/code_extra"

copy_if_exists "$ROOT/representative_selection_experiment/code" "$EXP/代表点选择/code"

copy_glob_if_exists "$ROOT/part_async_experiment/*.py" "$EXP/体段异步/code"

copy_glob_if_exists "$ROOT/runtime_part_pose_cache_experiment/*.py" "$EXP/体段缓存/code"
copy_glob_if_exists "$ROOT/runtime_part_pose_cache_15mb_experiment/*.py" "$EXP/体段缓存-15mb/code"
copy_if_exists "$ROOT/runtime_part_pose_cache_15mb_experiment/代码" "$EXP/体段缓存-15mb/code_backup"

copy_if_exists "$ROOT/small_mlp_experiment.py" "$EXP/大小MLP/早期单段实验/small_mlp_experiment.py"
copy_if_exists "$ROOT/small_mlp_experiment/代码" "$EXP/大小MLP/早期单段实验/code_backup"
copy_if_exists "$ROOT/small_mlp_generalization_v2/代码" "$EXP/大小MLP/泛化验证-v2/code"
copy_if_exists "$ROOT/small_mlp_generalization_v2_fullgt/代码" "$EXP/大小MLP/fullgt旧模型/code"
copy_if_exists "$ROOT/small_mlp_generalization_v2_white_jacket_fullgt/代码" "$EXP/大小MLP/white_jacket严格0-899/code"
copy_if_exists "$ROOT/small_mlp_stride3_white_jacket_fullgt/代码" "$EXP/大小MLP/white_jacket全序列每3帧/code"
copy_if_exists "$ROOT/small_mlp_first2000_stride2_white_jacket_fullgt/代码" "$EXP/大小MLP/white_jacket前2000每2帧外推/code"
copy_if_exists "$ROOT/small_mlp_generalization_v2_first2000_stride2.py" "$EXP/大小MLP/white_jacket前2000每2帧外推/small_mlp_generalization_v2_first2000_stride2.py"

copy_if_exists "$ROOT/script/gen_weight_volume_python_fallback.py" "$EXP/数据预处理/gen_weight_volume_python_fallback.py"

cat > "$EXP/README.md" <<'README'
# mmlphuman 创新点实验代码索引

这个文件夹是服务器端实验代码的集中归档位置。这里采用复制归档方式整理，不移动、不删除原始实验目录，因此旧路径仍然可用。

## 码本

位置：`experiment/码本/`

对应创新点：把原来需要频繁读取的大量参数用码本/索引的形式压缩表示，目标是降低权重读取量和片外带宽。这个目录保存码本实验的运行脚本、对比图生成脚本以及私有依赖。

## 稀疏

位置：`experiment/稀疏/`

对应创新点：利用参数或 anchor 贡献的稀疏性，只保留更重要的部分参与计算或读取，减少无效计算和无效带宽。

## 代表点选择

位置：`experiment/代表点选择/`

对应创新点：从大量 anchor 或姿态响应中挑选代表性样本，用更少的点近似整体行为，主要服务于参数压缩、采样和评估加速。

## 体段异步

位置：`experiment/体段异步/`

对应创新点：按人体部位拆分计算/读取过程，让不同体段的参数加载、预取和推理可以错峰执行，降低同一时刻的峰值带宽压力。

## 体段缓存

位置：`experiment/体段缓存/`

对应创新点：把部位级 pose 或中间结果缓存起来，复用相邻帧/相邻 anchor 的公共计算，减少重复读取和重复计算。

## 体段缓存-15mb

位置：`experiment/体段缓存-15mb/`

对应创新点：在片上缓存容量受限为约 15 MB 的硬件约束下，模拟和评估体段缓存调度策略，重点观察平均带宽、峰值带宽和缓存命中收益。

## 大小MLP

位置：`experiment/大小MLP/`

对应创新点：用少量部位级大 MLP 生成公共特征，再用每个 anchor 的小 adapter 输出对应的 30 维高斯参数系数，替代原始 300 个独立大 MLP 的逐帧权重读取。

子目录说明：

- `早期单段实验/`：最早的小/大 MLP 可行性实验代码。
- `泛化验证-v2/`：泛化验证脚本版本，包含系数误差、时间连续性和渲染质量评估。
- `fullgt旧模型/`：使用旧 teacher checkpoint 的 full-GT 版本代码。
- `white_jacket严格0-899/`：使用 white jacket man 新模型，蒸馏只用 0-899 帧，测试后续动作泛化。
- `white_jacket全序列每3帧/`：使用全序列每 3 帧取 1 帧进行片外蒸馏，用于验证连续序列采样带来的质量收益。
- `white_jacket前2000每2帧外推/`：本轮实验代码。训练只使用前 2000 帧中的偶数帧，共 1000 帧；测试选择 2000 帧之后的连续片段，用于观察外推质量。

## 数据预处理

位置：`experiment/数据预处理/`

保存与实验相关的辅助预处理脚本，例如纯 Python 的 LBS weight volume 生成 fallback。它用于在缺少 `PointInterpolant` 可执行文件时生成训练所需的 `lbs_weights_grid.npz`。
README

find "$EXP" -maxdepth 3 -type f | sort > "$EXP/manifest.txt"
echo "$EXP"

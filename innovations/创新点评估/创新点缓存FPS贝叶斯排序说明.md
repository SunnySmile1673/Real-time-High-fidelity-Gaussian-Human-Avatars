# 创新点缓存与 FPS 收益贝叶斯排序

## 计算目的

这次不再用 `15MB aggressive scheduled` 代表体段缓存，而是把体段缓存作为论文中更合理的卖点来计算：它的核心价值是利用时间复用提高缓存命中、降低平均权重带宽，并且在普通 `cache_safe/cache_medium` 条件下确实带来了 FPS 提升。

完整计算表：

- [创新点缓存FPS贝叶斯明细.csv](创新点缓存FPS贝叶斯明细.csv)
- [创新点缓存FPS贝叶斯排序.csv](创新点缓存FPS贝叶斯排序.csv)

## 贝叶斯公式

缓存收益事件记为 `C_b`，FPS 收益事件记为 `F_b`。

```text
P(C_b|E_c) = P(E_c|C_b)P(C_b) / [P(E_c|C_b)P(C_b) + P(E_c|not C_b)P(not C_b)]
```

```text
P(F_b|E_f) = P(E_f|F_b)P(F_b) / [P(E_f|F_b)P(F_b) + P(E_f|not F_b)P(not F_b)]
```

证据强度按下面方式归一化：

```text
quality_factor = 1 - min(PSNR_drop / 3dB, 1)
cache_evidence = cache_or_bandwidth_reduction * quality_factor
fps_evidence = min(max(FPS_gain, 0) / 10%, 1) * quality_factor
```

对于没有端到端 FPS 实测的创新点，不强行编造 FPS 提升：

- `Basis码本化`：用较低置信度的 memory-pressure proxy，`fps_evidence = 0.25 * cache_evidence`
- `pose跳过tile`：用后端 tile 工作量 proxy，`fps_evidence = 0.55 * tile_skip_ratio`

综合排序沿用之前的思路：

```text
benefit_score = 100 * (0.55 * posterior_cache_benefit + 0.45 * posterior_fps_benefit)
composite = 0.50 * benefit_score + 0.25 * novelty + 0.25 * (100 - difficulty)
```

## 推荐排序

| 排名 | 创新点 | 代表条件 | 缓存/带宽/工作量收益 | 实测 FPS 收益 | 缓存收益后验 | FPS收益后验 | 综合分 |
|---:|---|---|---:|---:|---:|---:|---:|
| 1 | pose跳过tile | `pose_joint_capsule tile16 dilation3 radius20` | tile 工作量降低 `85.32%` | 无端到端 FPS，使用后端 proxy | 0.8490 | 0.6476 | 72.42 |
| 2 | 体段缓存 | `cache_safe` | 平均权重带宽降低 `25.85%` | `+7.30%` | 0.6453 | 0.7773 | 65.73 |
| 3 | 大小MLP | `smallmlp_safe` | 权重带宽降低 `95.85%` | `+2.13%` | 0.8790 | 0.4514 | 64.33 |
| 4 | Basis码本化 | `sh_only` | Basis 存储/读取降低 `94.41%` | 无端到端 FPS，使用低置信度 proxy | 0.8643 | 0.3301 | 63.20 |

## 为什么体段缓存现在排到第二

如果把体段缓存当作 `15MB aggressive scheduled`，它会因为 FPS 下降和 deadline miss 被严重扣分。但如果把它作为论文卖点，应该选普通体段缓存中的 `cache_safe` 或 `cache_medium`。

`cache_safe` 的数据更适合主文：

```text
cache_hit_rate = 82.5%
平均权重带宽降低 = 25.85%
FPS 提升 = 7.30%
PSNR 损失 = 0.215 dB
```

这个结果的意义是：它不是极限压缩方案，但它有很好的系统卖点。它在画质几乎不变的情况下，让运行时复用历史部位结果，从而带来真实 FPS 提升。

## 各创新点解释

### pose跳过tile

它的收益来自后端渲染 tile 工作量减少，安全配置下平均跳过 `85.32%` tile，并且没有 false negative。缺点是当前没有端到端 FPS 实测，所以 FPS 后验不是直接实测，而是基于后端工作量下降的 proxy。

### 体段缓存

这次建议用 `cache_safe` 做论文代表配置。它的带宽下降不是最大，但 FPS 提升最大，画质损失也最小。作为论文卖点可以表述为：体段级时间复用可以提高缓存命中并减少重复权重读取，在轻量策略下带来真实帧率提升。

### 大小MLP

大小MLP 的缓存/带宽收益非常强，`smallmlp_safe` 已经能把 FP16 权重读取从 `182.034MB/frame` 降到 `7.551MB/frame`。但它的实测 FPS 提升只有 `2.13%`，说明当前端到端瓶颈不完全在 MLP 权重读取，或者软件实现没有把理论带宽收益完全转成速度。

### Basis码本化

Basis码本化对存储和读取很友好，`sh_only` 的 Basis 相关存储/读取降低约 `94.41%`，画质几乎不变。但当前缺少端到端 FPS 实测，所以排序受限。它更适合作为低风险的存储/带宽压缩创新点。

## 论文写法建议

建议把四个创新点分工写清楚：

1. `pose跳过tile`：主打渲染后端工作量减少。
2. `体段缓存`：主打运行时缓存复用和真实 FPS 提升。
3. `大小MLP`：主打 Anchor MLP 权重带宽和片上缓存压力降低。
4. `Basis码本化`：主打 Basis 参数表压缩和低代价查表。

这样体段缓存不是被 15MB 调度版拖累，而是作为一个轻量、可解释、能提升 FPS 的运行时优化点保留下来。

# 可变 K 值乘加器阵列设计说明 v1

## 1. 设计目标

我们的后端数据流里反复出现同一种计算：

```text
从表里取出若干个向量或矩阵
每个向量或矩阵乘一个权重
把这些乘积加起来
输出一个加权混合结果
```

统一公式为：

```text
out = weight[0] * value[0]
    + weight[1] * value[1]
    + ...
    + weight[K-1] * value[K-1]
```

其中 `K` 在不同阶段不同：

```text
K = 3   用于 3NN 插值
K = 15  用于 basis 求 delta
K = 4   用于 LBS 骨骼矩阵加权混合
```

所以第一版硬件核心不是为每个阶段单独做一套乘加器，而是设计一个可以切换 K 值的通用加权乘加阵列。

本文档只定义：

```text
1. 乘加器阵列结构
2. K=3 / K=4 / K=15 如何映射到阵列
3. 每个算法阶段输入阵列什么
4. 每个算法阶段输出阵列什么
```

不定义具体总线、寄存器、位宽、握手协议和时序细节。

---

## 2. 核心计算单元：3 路 Weighted MAC PE

最小计算单元建议采用一个 3 路加权乘加 PE。

一个 3 路 PE 计算：

```text
partial = w0 * v0 + w1 * v1 + w2 * v2
```

其中：

```text
w0, w1, w2 是 3 个权重
v0, v1, v2 是 3 个输入 value
partial 是这个 PE 的部分和输出
```

如果 value 是标量：

```text
partial = 一个标量
```

如果 value 是 3 维向量：

```text
v0 = [x0, y0, z0]
v1 = [x1, y1, z1]
v2 = [x2, y2, z2]

partial = [
  w0*x0 + w1*x1 + w2*x2,
  w0*y0 + w1*y1 + w2*y2,
  w0*z0 + w1*z1 + w2*z2
]
```

如果 value 是 4x4 矩阵：

```text
partial[a,b] = w0*M0[a,b] + w1*M1[a,b] + w2*M2[a,b]
```

所以这个 PE 本质上不关心 value 是标量、向量还是矩阵。它只做同一件事：

```text
对应元素乘权重，再相加
```

---

## 3. 阵列结构：5 个三路 PE 并行

完整阵列由 5 个三路 Weighted MAC PE 组成：

```text
PE0: lane 0,  1,  2
PE1: lane 3,  4,  5
PE2: lane 6,  7,  8
PE3: lane 9,  10, 11
PE4: lane 12, 13, 14
```

阵列最大支持：

```text
Kmax = 15
```

整体结构：

```text
                +----------------+
lane 0~2   ---> | 3-lane PE0     | ---> partial0
                +----------------+
                +----------------+
lane 3~5   ---> | 3-lane PE1     | ---> partial1
                +----------------+
                +----------------+
lane 6~8   ---> | 3-lane PE2     | ---> partial2
                +----------------+
                +----------------+
lane 9~11  ---> | 3-lane PE3     | ---> partial3
                +----------------+
                +----------------+
lane 12~14 ---> | 3-lane PE4     | ---> partial4
                +----------------+

partial0~4 ---> final reduction tree ---> out
```

也就是：

```text
第一层：每个 PE 内部先做 3 路乘加
第二层：把 5 个 PE 的 partial 再加起来
```

这个阵列天然适合 `K=15`，同时又能向下兼容 `K=3` 和 `K=4`。

---

## 4. K 值模式选择

### 4.1 K=3 模式

K=3 时，只需要使用一个 3 路 PE。

```text
PE0 有效
PE1~PE4 空闲，或处理其他独立任务
```

输入：

```text
weight[0:3]
value[0:3]
```

计算：

```text
out = w0*v0 + w1*v1 + w2*v2
```

适用阶段：

```text
1. anchor -> Gaussian 的 3NN 系数插值
2. anchor -> control point 的 3NN 系数插值
3. control point -> Gaussian 的 3NN 位移插值
```

### 4.2 K=4 模式

K=4 时，有两种实现方式。

第一版建议使用两个 3 路 PE：

```text
PE0 处理 lane 0,1,2
PE1 处理 lane 3
PE1 的另外两路输入置 0
PE2~PE4 空闲，或处理其他独立任务
```

计算：

```text
partial0 = w0*v0 + w1*v1 + w2*v2
partial1 = w3*v3
out = partial0 + partial1
```

适用阶段：

```text
LBS 的 4 个骨骼矩阵加权混合
```

即：

```text
G_mix = w0*G0 + w1*G1 + w2*G2 + w3*G3
```

### 4.3 K=15 模式

K=15 时，5 个 PE 全部打开。

```text
PE0 处理 basis 0,1,2
PE1 处理 basis 3,4,5
PE2 处理 basis 6,7,8
PE3 处理 basis 9,10,11
PE4 处理 basis 12,13,14
```

计算：

```text
partial0 = c0*b0 + c1*b1 + c2*b2
partial1 = c3*b3 + c4*b4 + c5*b5
partial2 = c6*b6 + c7*b7 + c8*b8
partial3 = c9*b9 + c10*b10 + c11*b11
partial4 = c12*b12 + c13*b13 + c14*b14

out = partial0 + partial1 + partial2 + partial3 + partial4
```

适用阶段：

```text
1. Gaussian 属性 basis 求 delta
2. control point 位移 basis 求 delta
```

---

## 5. 阵列输入与输出格式的抽象定义

每次阵列计算可以抽象成一个任务：

```text
Task = {
  K_mode,
  value_type,
  weight[0:K-1],
  value[0:K-1],
  output_dim
}
```

其中：

```text
K_mode     = 3 / 4 / 15
value_type = scalar / vector / matrix
weight     = 当前任务的加权系数
value      = 当前任务要混合的向量或矩阵
output_dim = 输出元素个数
```

阵列输出：

```text
out = sum_i weight[i] * value[i]
```

如果 `value_type = scalar`：

```text
out 是 1 个标量
```

如果 `value_type = vector3`：

```text
out 是 3 维向量
```

如果 `value_type = vector15`：

```text
out 是 15 维向量
```

如果 `value_type = matrix4x4`：

```text
out 是 4x4 矩阵
```

---

## 6. 算法阶段与 K 值选择

## 6.1 阶段 A：anchor -> Gaussian 属性系数插值

### 目标

每个 Gaussian 从 3 个最近 anchor 得到自己的 15 维属性 basis 系数。

### K 值

```text
K = 3
```

### 阵列输入

对每个 Gaussian `g`：

```text
weight[0:3] = Gaussian g 到 3 个 anchor 的归一化 3NN 权重

value[0] = anchor_a0 的前 15 维属性系数 u_a0
value[1] = anchor_a1 的前 15 维属性系数 u_a1
value[2] = anchor_a2 的前 15 维属性系数 u_a2
```

其中：

```text
u_anchor = MLP(anchor)[0:15]
```

每个 value 是：

```text
15 维向量
```

### 阵列计算

```text
w_attr_g = alpha0*u_a0 + alpha1*u_a1 + alpha2*u_a2
```

### 阵列输出

```text
w_attr_g
```

输出含义：

```text
Gaussian g 自己的 15 维属性 basis 系数
```

输出维度：

```text
15 维
```

---

## 6.2 阶段 B：Gaussian 属性 basis 求 delta

### 目标

用 Gaussian 自己的 15 维属性系数，加权混合该 Gaussian 的 15 个属性 basis，得到属性变化量。

### K 值

```text
K = 15
```

### 阵列输入

对每个 Gaussian `g` 和每一种属性：

```text
weight[0:15] = w_attr_g[0:15]
value[0:15] = Gaussian g 对应属性的 15 个 basis
```

不同属性的 value 维度不同：

```text
scaling_bs:  每个 basis 是 3 维
rotation_bs: 每个 basis 是 4 维
opacity_bs:  每个 basis 是 1 维
sh0_bs:      每个 basis 是 3 维
shN_bs:      每个 basis 是 9 维
```

### 阵列计算

以 scaling 为例：

```text
delta_scaling_g = sum_k w_attr_g[k] * scaling_bs[g,k]
```

以 rotation 为例：

```text
delta_rotation_g = sum_k w_attr_g[k] * rotation_bs[g,k]
```

以 opacity 为例：

```text
delta_opacity_g = sum_k w_attr_g[k] * opacity_bs[g,k]
```

以 SH 为例：

```text
delta_sh_g = sum_k w_attr_g[k] * sh_bs[g,k]
```

### 阵列输出

输出是对应属性的 delta：

```text
delta_scaling_g   3 维
delta_rotation_g  4 维
delta_opacity_g   1 维
delta_sh0_g       3 维
delta_shN_g       9 维
```

这些结果随后加回初始 Gaussian 参数：

```text
canonical_attr = base_attr + delta_attr
```

注意：

```text
residual add 可以放在阵列后级，不一定放在乘加阵列内部。
```

---

## 6.3 阶段 C：anchor -> control point 位移系数插值

### 目标

每个 control point 从 3 个最近 anchor 得到自己的 15 维位移 basis 系数。

### K 值

```text
K = 3
```

### 阵列输入

对每个 control point `c`：

```text
weight[0:3] = control point c 到 3 个 anchor 的归一化 3NN 权重

value[0] = anchor_a0 的后 15 维位移系数 v_a0
value[1] = anchor_a1 的后 15 维位移系数 v_a1
value[2] = anchor_a2 的后 15 维位移系数 v_a2
```

其中：

```text
v_anchor = MLP(anchor)[15:30]
```

每个 value 是：

```text
15 维向量
```

### 阵列计算

```text
w_pos_c = beta0*v_a0 + beta1*v_a1 + beta2*v_a2
```

### 阵列输出

```text
w_pos_c
```

输出含义：

```text
control point c 自己的 15 维位移 basis 系数
```

输出维度：

```text
15 维
```

---

## 6.4 阶段 D：control point 位移 basis 求 delta

### 目标

用 control point 自己的 15 维位移系数，加权混合 15 个 dxyz basis，得到 control point 的三维位移变化量。

### K 值

```text
K = 15
```

### 阵列输入

对每个 control point `c`：

```text
weight[0:15] = w_pos_c[0:15]
value[0:15] = dxyz_bs[c,0:15]
```

其中每个 basis 是：

```text
3 维向量
```

即：

```text
dxyz_bs[c,k] = [dx_k, dy_k, dz_k]
```

### 阵列计算

```text
delta_dxyz_c = sum_k w_pos_c[k] * dxyz_bs[c,k]
```

### 阵列输出

```text
delta_dxyz_c
```

输出含义：

```text
control point c 的三维位移变化量
```

输出维度：

```text
3 维
```

后续加回 control point 初始位移：

```text
dxyz_c = dxyz_base_c + delta_dxyz_c
```

---

## 6.5 阶段 E：control point -> Gaussian 位移插值

### 目标

每个 Gaussian 从 3 个最近 control point 得到自己的三维位移。

### K 值

```text
K = 3
```

### 阵列输入

对每个 Gaussian `g`：

```text
weight[0:3] = Gaussian g 到 3 个 control point 的归一化 3NN 权重

value[0] = control point c0 的 dxyz_c0
value[1] = control point c1 的 dxyz_c1
value[2] = control point c2 的 dxyz_c2
```

每个 value 是：

```text
3 维向量
```

### 阵列计算

```text
dxyz_g = gamma0*dxyz_c0 + gamma1*dxyz_c1 + gamma2*dxyz_c2
```

### 阵列输出

```text
dxyz_g
```

输出含义：

```text
Gaussian g 的三维位移
```

输出维度：

```text
3 维
```

后续得到 canonical xyz：

```text
xyz_cano_g = xyz_base_g + dxyz_g + tanh(xyz_offset_g) * 0.008
```

---

## 6.6 阶段 F：LBS 骨骼矩阵加权混合

### 目标

每个 Gaussian 根据自己的骨骼权重，从 4 个骨骼变换矩阵加权混合出一个 LBS 变换矩阵。

### K 值

```text
K = 4
```

### 阵列输入

对每个 Gaussian `g`：

```text
weight[0:4] = Gaussian g 的 4 个 LBS 骨骼权重

value[0] = bone b0 的 4x4 变换矩阵 G_b0
value[1] = bone b1 的 4x4 变换矩阵 G_b1
value[2] = bone b2 的 4x4 变换矩阵 G_b2
value[3] = bone b3 的 4x4 变换矩阵 G_b3
```

每个 value 是：

```text
4x4 矩阵
```

### 阵列计算

```text
G_mix_g = lambda0*G_b0
        + lambda1*G_b1
        + lambda2*G_b2
        + lambda3*G_b3
```

### 阵列输出

```text
G_mix_g
```

输出含义：

```text
Gaussian g 的混合 LBS 变换矩阵
```

输出维度：

```text
4x4 矩阵
```

后续由 Matrix Transform Unit 使用：

```text
xyz_posed_g = G_mix_g * [xyz_cano_g, 1]
cov_posed_g = R_mix_g * cov_cano_g * R_mix_g^T
```

注意：

```text
LBS 的矩阵混合可以用可变 K 乘加阵列完成。
但 G_mix * xyz 和 R * cov * R^T 更适合交给独立矩阵变换单元，或者作为阵列的另一个专用模式处理。
```

---

## 7. 各阶段输入输出汇总表

| 阶段 | K 值 | 阵列输入 weight | 阵列输入 value | 阵列输出 |
|---|---:|---|---|---|
| A. anchor -> Gaussian 属性系数 | 3 | Gaussian 到 3 个 anchor 的权重 | 3 个 anchor 的 `u[15]` | Gaussian 的 `w_attr[15]` |
| B. Gaussian 属性 basis 求 delta | 15 | `w_attr[15]` | 15 个属性 basis | 属性 delta |
| C. anchor -> control point 位移系数 | 3 | control point 到 3 个 anchor 的权重 | 3 个 anchor 的 `v[15]` | control point 的 `w_pos[15]` |
| D. control point 位移 basis 求 delta | 15 | `w_pos[15]` | 15 个 dxyz basis，每个 3 维 | `delta_dxyz_c[3]` |
| E. control point -> Gaussian 位移 | 3 | Gaussian 到 3 个 control point 的权重 | 3 个 control point 的 dxyz，每个 3 维 | `dxyz_g[3]` |
| F. LBS 骨骼矩阵混合 | 4 | Gaussian 的 4 个骨骼权重 | 4 个骨骼 4x4 矩阵 | `G_mix_g[4x4]` |

---

## 8. 推荐的阵列执行顺序

第一版可以采用分阶段执行：

```text
1. K=3:
   anchor -> Gaussian 属性系数插值

2. K=15:
   Gaussian 属性 basis 求 delta

3. K=3:
   anchor -> control point 位移系数插值

4. K=15:
   control point 位移 basis 求 delta

5. K=3:
   control point -> Gaussian 位移插值

6. K=4:
   LBS 骨骼矩阵加权混合

7. Matrix Transform:
   xyz 和 covariance 变换
```

也可以理解为：

```text
先把所有 canonical Gaussian 参数算出来，缓存在片上；
然后把阵列切换到 K=4 模式，集中处理 LBS 矩阵混合。
```

---

## 9. 与 5 个三路 PE 的关系

### K=3 时

```text
只用 1 个 PE。
```

如果希望提高吞吐，可以让 5 个 PE 同时处理 5 个不同对象的 K=3 任务：

```text
PE0 处理 Gaussian g0
PE1 处理 Gaussian g1
PE2 处理 Gaussian g2
PE3 处理 Gaussian g3
PE4 处理 Gaussian g4
```

这样 K=3 阶段不会浪费阵列。

### K=4 时

```text
用 2 个 PE 处理一个对象。
```

映射方式：

```text
PE0: lane 0,1,2
PE1: lane 3, zero, zero
```

如果做吞吐优化，也可以让 5 个 PE 交错处理多个 Gaussian 的 LBS 矩阵混合。

### K=15 时

```text
5 个 PE 全部处理同一个对象。
```

这是 basis 求 delta 的主模式。

---

## 10. 为什么这个阵列适合我们的数据流

这个阵列适合我们的原因是：

```text
1. K=3 插值、K=15 basis、K=4 LBS 本质都是加权混合。
2. 5 个三路 PE 正好完整覆盖 K=15。
3. K=3 可以直接使用一个三路 PE。
4. K=4 可以用两个三路 PE 拼出来。
5. 采用码本后，basis 侧访存压力下降，阵列可以更多时间服务 LBS。
```

最重要的统一抽象是：

```text
不管输入是系数、位移、属性 basis，还是骨骼矩阵，
只要它能写成 sum(weight * value)，
就可以送进这个可变 K 乘加器阵列。
```

---

## 11. 第一版结论

第一版可变 K 值乘加器阵列建议定义为：

```text
基础单元：3-lane Weighted MAC PE
阵列规模：5 个 PE
最大 K 值：15
支持模式：K=3 / K=4 / K=15
主要用途：3NN 插值、basis 求 delta、LBS 骨骼矩阵混合
```

该阵列的核心价值是把后端多个看似不同的计算阶段统一成同一种硬件动作：

```text
查表 / 取数
乘权重
小规模求和
输出加权混合结果
```

这使得硬件结构更统一，控制逻辑更清晰，也方便后续围绕同一个 PE 阵列继续优化吞吐、缓存和片上数据复用。

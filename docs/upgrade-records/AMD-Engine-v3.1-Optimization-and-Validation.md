# AMD-Engine v3.1 修订：优化路径与验证优先级

> **替代文档**: 原 `amd-engine-v3-upgrade.md` (v3) 与 `amd-engine-v3-execution.md` (v3 执行报告)
> **审计日期**: 2026-12-17
> **修订理由**: v3 阶段 A/B/D 已实际执行完毕，需修正状态标记；审计发现 Cooperative Matrix 仅驱动 enable 未实际查询属性；Prefill/Host-Cache 指标缺失；MTP spec 3 与 Sparse Decode 未覆盖

---

## 0. v3 实际执行结果总览（已完成，从"待执行"修订为"已完成"）

| 阶段 | 内容 | 状态 | 关键证据 |
|---|---|---|---|
| **A** | glslang 16.7.0 独立安装 | ✅ 完成 | `/opt/glslang-16.7.0/bin/glslangValidator` · `11:16.7.0` |
| **B** | RADV 只读审计 | ✅ 完成 | `VK_KHR_cooperative_matrix revision 2` 已暴露 |
| **C** | glslang 调用方式审计 | ✅ 完成 | `crates/gpu/build.rs:25` = `Command::new("glslangValidator")` (PATH lookup) |
| **D** | 独立构建 + SPIR-V diff | ✅ 完成 | 122 kernel 重编译 · `attn_prep.spv` +100B · binary SHA 变 |
| **E** | A/B 回归测试 | ✅ 完成 | 4/4 greedy 新旧完全一致 · 180.9 tok/s |

### v3 遗留项（未执行或证据不足）

| 项 | 遗留原因 | v3.1 处置 |
|---|---|---|
| 256K 长上下文回归 | 本轮回归只用了短 prompt | 📌 列入 v3.1 D3 |
| Prefill tok/s 指标 | v3 回归只测 Decode | 📌 列入 v3.1 D3 |
| GPU 显存峰值 | v3 未记录 | 📌 列入 v3.1 D3 |
| glslang 16.7.0 → 16.2.0 性能对比 | v3 没做完整 A/B benchmark | 📌 列入 v3.1 E2 |
| Mesa 26.2.8 | 决策推迟 | 📌 列入 v3.1 F1（P2 低优先级） |

---

## 1. 审计发现（v3→v3.1 修订依据）

### 1.1 Cooperative Matrix：驱动 enable ≠ 实际使用

**v3 已确认**: `vulkaninfo` 报告 `VK_KHR_cooperative_matrix revision 2`

**v3.1 审计新增**: Rust 源码层面检查

| 位置 | 代码 | 含义 |
|---|---|---|
| `crates/gpu/src/pick.rs:17` | `c"VK_KHR_cooperative_matrix"` | 设备选择偏好这个扩展 |
| `crates/gpu/src/lib.rs:242` | `cooperative_matrix(true)` | 设备 enable 了这个 feature |
| `spike/src/vk.rs:227-228` | `get_physical_device_cooperative_matrix_properties` | **spike crate 有完整属性查询代码** |
| `crates/engine/tests/i8_gemm.rs:1` | `TODO N3, step 1: s8×s8→i32 cooperative-matrix rate` | **明确标记为 TODO** |
| `crates/engine/src/gemm.rs:1` | `Prefill GEMM (TODO 7.2): C[n] = W·x[n] on cooperative-matrix (WMMA) path` | **明确标记为 TODO** |
| kernels/ | 18 个 `.comp` 文件涉及 `cooperative`/`matrix` | **Kernel 层面已写 WMMA 路径** |

**关键发现**: 

> ✅ **Kernel 层面**: 18 个 kernel 使用 cooperative matrix（`gemm_f16.comp`, `gemm_f16i.comp`, `xp_gemm_i8.comp`, `mvr_iq4_xs.comp` 等）
> 
> ✅ **驱动层面**: enable 了 `VK_KHR_cooperative_matrix` feature 和 extension
> 
> ❌ **应用层面**: 主引擎没有查询 **cooperative matrix 属性**（supported shapes/data types/accumulator types）
> 
> ❌ **测试层面**: 没有任何测试实际执行 cooperative matrix kernel 并验证输出正确性

### 1.2 KV Cache + 显存调度：三 Heap 完备，Host Cache 未充分利用

| 发现 | 说明 |
|---|---|
| Heap 类型 | `Heap::Device` (VRAM) · `Heap::Bar` (Resizable BAR) · `Heap::Host` (系统内存) 三系统 |
| BAR size | 当前 256MB（Resizable BAR 未开），`g.budget(Heap::Device) > 22.0 GiB` 确认 |
| `host-cache-budget` | 当前启动参数 8GiB，可升到 16GiB |
| Arena 分配器 | `g.arena(Heap::Device, size)` — 无外部碎片 |
| 未测试 | 切换 `host-cache-budget 8 → 16` 对 Prefill/Decode 的影响 |

### 1.3 MTP + Speculative Decode：spec 支持 0-3，只测了 0/1/2

| 发现 | 说明 |
|---|---|
| `--spec 0-3` | `crates/server/src/main.rs:106` 支持 draft depth 0 到 3 |
| Margins 策略 | `--margins 0.5,1[,m3]` 三段 margin 可配 |
| Suffix 策略 | `--suffix K` auto/uniform suffix policy |
| Sparse Decode | **prefill 特性**（不是 decode），kernel = `pf_attn_q8.comp`（PF_ATTN_WMMA=1） |
| 未覆盖 | `--spec 3` 三段 margins 的实际效果；Sparse Decode prefill 对比 |

### 1.4 glslang 构建链：确认 PATH lookup，无预编译 SPIR-V

| 发现 | 说明 |
|---|---|
| build.rs 调用 | `Command::new("glslangValidator")` + `--target-env vulkan1.3 -V` |
| 硬编码路径 | **无** |
| shaderc | **未使用** |
| 预编译 SPIR-V .rs | **未发现** |
| kernel 计数 | 122 个 `.comp` 文件 → 122 个 `.spv` |
| 输出路径 | `OUT_DIR/kernels.rs` → `include_bytes!` |
| glslang 16.7.0 影响 | 只改变 `attn_prep.spv` +100 字节，其余 121 个与 16.2.0 完全一致 |

---

## 2. v3.1 修订后的执行计划

### 阶段优先级重排

| 阶段 | 工作 | 优先级 | 前置条件 |
|---|---|---|---|
| **D1** | Cooperative Matrix 实际 Kernel 验证 | **P0** | 无 |
| **D2** | 全量 A/B benchmark（glslang 16.2.0 vs 16.7.0） | **P0** | D1 完成 |
| **D3** | Prefill 指标 + Host Cache A/B + 256K 长上下文回归 | **P0** | D2 完成 |
| **E1** | MTP spec 3 + 自适应 draft 策略 | P1 | D3 完成 |
| **E2** | Sparse Decode prefill + KV 访问效率 | P1 | E1 完成 |
| **F1** | Mesa 26.2.8 `/opt` 独立构建研究 | P2（低优先级） | D1-D3 全部完成 |
| **F2** | RADV 新旧版本 A/B 测试 | P2 | F1 完成 |

### 修订原则

> ❌ **不在 D1-D3 完成前升级 Mesa**。
> 
> ❌ **不在没有 benchmark 证据前修改生产服务**。
> 
> ✅ **所有审计 → 修改方案 → 验证 → 执行** 四步流程。

---

## 3. D1: Cooperative Matrix 实际 Kernel 验证（P0）

### 3.1 目标

验证 **RX 7900 XTX (gfx1100)** 上 cooperative matrix 扩展支持的具体形状、数据类型和累加类型，确认 AMD-Engine 使用的 18 个 kernel 能正常执行。

### 3.2 步骤

**Step 1 — spike crate 已有的属性查询（直接运行）**

spike crate (`./spike/src/vk.rs`) 已经实现了完整的 `get_physical_device_cooperative_matrix_properties`，可以直接跑：

```bash
cd ~/AMD-Engine
. "$HOME/.cargo/env"
export PATH="/opt/glslang-16.7.0/bin:$PATH"
cargo run --release -p spike -- --cooperative-matrix 2>&1 | tee ~/logs/v31-coop-matrix-props.log
```

如果 spike 没有 `--cooperative-matrix` 参数，直接运行 spike 然后 grep cooperative_matrix 输出。

**Step 2 — 确认 RDNA3 的 cooperative matrix 支持矩阵**

| 数据类型 | 累加类型 | 典型 M×N×K | gfx1100 应支持 |
|---|---|---|---|
| f16 | f32 | 16×16×16 | ✅ |
| bf16 | f32 | 16×16×16 | ✅ |
| i8 | i32 | 32×32×8 | ✅ |
| f8 | f32 | 32×32×16 | ✅ (gfx1100.1+) |

**Step 3 — 跑 `i8_gemm.rs` 测试**

```bash
cargo test -p engine i8_gemm -- --nocapture 2>&1 | tee ~/logs/v31-i8-gemm-test.log
```

**Step 4 — 写最小化验证脚本**

如果 spike crate 和现有测试都不直接跑 cooperative matrix dispatch，就写一个最小 Vulkan 程序（基于 spike 的 `vk.rs`）：

1. enable cooperative matrix extension + feature
2. 查询设备支持的所有 cooperative matrix 形状
3. dispatch 一个 `f16 × f16 → f32` 的 16×16×16 GEMM kernel
4. 结果与 CPU 参考比对

### 3.3 验收标准

- [ ] Cooperative matrix 属性查询成功返回至少 3 种数据类型组合
- [ ] `i8_gemm` 测试或等价代码成功 dispatch，GPU 无 crash
- [ ] 输出与 CPU 参考误差 < 1e-3

---

## 4. D2: 全量 A/B benchmark（P0）

### 4.1 目标

glslang 16.2.0 vs 16.7.0 新旧 binary 在 **相同机器 / 相同模型 / 相同参数** 下做严格 A/B 对比。

### 4.2 测试矩阵

| 场景 | Context | 生成长度 | Spec | 指标 |
|---|---|---|---|---|
| 短 Prompt | 16K | 256 | 2 | TTFT, Prefill tok/s, Decode tok/s |
| 中等 Prompt | 64K | 256 | 2 | TTFT, Prefill, Decode, Accept Rate |
| 长 Prompt | 128K | 256 | 2 | Decode, Accept Rate, GPU Mem Peak |
| **超长 Prompt** | **256K** | **128** | **2** | Decode, GPU Mem, Stability |
| 长文本生成 | 16K | 1024 | 2 | Decode, GPU Mem, Stability |
| 全 Spec 矩阵 | 64K | 256 | 0/1/2 | Decode, Accept Rate (每 spec) |

### 4.3 每轮测试方法

1. 每个 binary 每个场景跑 **5 次**
2. 取 **中位数** + 记录 **P10/P90**
3. 区分 **冷启动**（刚启动服务）vs **热启动**（lazy-load 后）
4. 记录首次请求时间（lazy-load 触发）
5. GPU 显存峰值用 `amd-smi list` 或 `/sys/class/drm/*/device/mem_info_vram_total` 间隔采样

### 4.4 验收标准

- [ ] 新旧 binary TTFT 无显著差异（< 5%）
- [ ] Decode tok/s 差异在 ±3% 以内（排除测试波动）
- [ ] Accept Rate 差异在 ±2 个百分点以内
- [ ] GPU 显存峰值无差异
- [ ] 256K 上下文连续生成 5 min 无 GPU hang
- [ ] 长时间输出文本**完全一致**（逐字比对）

---

## 5. D3: Prefill 指标 + Host Cache A/B + 256K 回归（P0）

### 5.1 Prefill vs Decode 分开测

当前 `predicted_per_second` 是 prefill + decode 的综合指标。需要单独拆出：

| 指标 | 含义 | 测量方式 |
|---|---|---|
| TTFT | First Token Time | prompt 结束到第一个 token 出来的毫秒数 |
| Prefill tok/s | Prompt 处理速度 | prompt_tokens / (ttft_ms / 1000) |
| Decode tok/s | 生成速度 | completion_tokens / decode_elapsed |

### 5.2 Host Cache 大小对比

当前启动参数 `--host-cache-budget 8`。对比：

| Budget | 影响 |
|---|---|
| 8 GiB (当前) | 默认，KV cache 放 host 内存 8G |
| 12 GiB | 多放 4G host，减少 device VRAM 压力 |
| 16 GiB | 最大可用值 |

测试场景：256K context → 128 tokens，看 decode tok/s 是否提升。

### 5.3 验收标准

- [ ] TTFT 记录精确毫秒
- [ ] Prefill tok/s 独立记录
- [ ] Host-cache-budget A/B 跑完
- [ ] 256K 上下文连续运行 10 min 无 GPU device lost

---

## 6. E1/E2: MTP spec 3 + Sparse Decode + KV 优化（P1）

### MTP spec 3

`--spec 3` 支持三段 margins：`--margins 0.5,1,2`。spec 3 比 spec 2 多了一层 N-gram 校验，draft_n 更大但 accept 率可能更低。

需要测试：spec 0/1/2/3 的 draft_n, accept_rate, decode tok/s 综合对比。

### Sparse Decode prefill

启用：`cargo build --release --locked -p server --features engine/xtx-sparse`

Prefill 场景下 `pf_attn_q8.comp` 的 WMMA 路径是否比 default prefill 更快。

### KV 访问效率

- `kv q8` vs `kv f16`：当前启动 `--kv q8`，对比 f16 精度
- KV cache 分块策略：有没有碎片化导致的 GPU stall
- 临时 Buffer 分配：decode 每轮的 scratch buffer 大小

---

## 7. F1/F2: Mesa 26.2.8（P2 低优先级）

### 7.1 先研究再行动

v3.1 建议暂时 **不升级 Mesa**。理由：

1. ✅ Cooperative Matrix revision 2 已存在
2. ✅ glslang 16.7.0 已解决 compiler 问题
3. ❌ 没有 benchmark 证明当前 26.0.8 是实际瓶颈
4. ⚠️ 独立编译 Mesa 26.2.8 到 `/opt` 涉及 **libdrm / LLVM 22 / Vulkan Loader / Gallium** 全链依赖对齐
5. ⚠️ `VK_ICD_FILENAMES` vs `VK_DRIVER_FILES` 适用情况取决于 Vulkan Loader 版本（当前 loader 1.4.341）

### 7.2 决策前置条件

必须在以下条件之一满足后再考虑：

- 独立 benchmark 证明 26.0.8 缺少某个 kernel path
- 引擎文档明确要求 26.2.8+ 才能编译某个新特性
- 新 shader extension 在 26.0.8 下报错

---

## 8. 关键技术决策汇总

| 决策 | v3 建议 | v3.1 修订 | 理由 |
|---|---|---|---|
| glslang 版本 | 16.7.0 独立安装 | ✅ 保持 | 已验证有效 |
| Mesa 版本 | 升级到 26.2.8 | **推迟** | Cooperative Matrix 已够用 |
| ROCm 版本 | 不动 | ✅ 不动 | 稳定 |
| AMD-Engine commit | 不动 | ✅ 不动 | 1b1182e8 已稳定 |
| Cooperative Matrix | 只查扩展声明 | **要实际验证 kernel** | spike crate 有完整代码 |
| benchmark 覆盖 | spec 0/1/2 已测 | **加 spec 3 + Prefill + Host Cache** | 之前不完整 |

---

## 9. 执行脚本索引（已上传服务器）

| 脚本 | 作用 | 状态 |
|---|---|---|
| `/tmp/install-glslang-16.7.0.sh` | glslang 独立安装 | ✅ 已完成 |
| `/tmp/v3-d1-save-state.sh` | OLD binary + git state 备份 | ✅ 已完成 |
| `/tmp/v3-d2-grep-glslang.sh` | glslang 调用方式审计 | ✅ 已完成 |
| `/tmp/v3-d3-build.sh` | 独立构建 | ✅ 已完成 |
| `/tmp/v3-spirv-check.sh` | SPIR-V diff 验证 | ✅ 已完成 |
| `/tmp/v3-e-regression.sh` | A/B 回归测试 | ✅ 已完成 |
| `/tmp/v31-source-audit.sh` | 源码审计（CoopMat + KV + MTP） | ✅ 已完成 |
| *(待写)* `/tmp/v31-d1-coop-matrix.sh` | Cooperative Matrix 属性查询 + 最小化 kernel | 🟡 下一步 |
| *(待写)* `/tmp/v31-d2-benchmark-ab.py` | 全量 A/B benchmark 5× | 🟡 下一步 |
| *(待写)* `/tmp/v31-d3-prefill-hostcache.sh` | Prefill + Host Cache A/B | 🟡 下一步 |

---

## 10. 服务器状态快照（2026-12-17）

```
hostname        : luochenyi-Z270X-UD3
OS              : Ubuntu 26.04.1 LTS (Resolute Raccoon)
Kernel          : 7.0.0-48-generic
GPU             : RX 7900 XTX (gfx1100) · BAR 256MB · Resizable BAR 未开
ROCm            : 10.1.0 (repo amdgpu/31.60 + rocmradeon/26.16)
Mesa/RADV       : 26.0.8 · RADV NAVI31 · LLVM 21.1.8
Vulkan Loader   : 1.4.341
glslang (sys)   : 11:16.2.0 (/usr/bin/glslangValidator)
glslang (opt)   : 11:16.7.0 (/opt/glslang-16.7.0/bin/glslangValidator)
AMD-Engine HEAD : 1b1182e8cd597fca659e2a856a76471d33b9d667
Service         : amd-engine.service (spec 2) · active
Model           : Qwen4-35B-A3B-UD-IQ4_XS · ctx 262144 · kv q8
NEW binary      : ~/amd-engine-v3-build/release/amd-engine-server (SHA 19f10a34...)
OLD binary      : ~/AMD-Engine/target/release/amd-engine-server   (SHA c99d439f...)
Backup          : ~/amd-engine-v3-backup-20261216-234451/
```

---

## 11. 下一步立即执行

**D1**: 跑 spike crate 的 cooperative matrix 属性查询，确认 gfx1100 支持的具体矩阵形状。如果 spike 没有合适参数，写最小化 Vulkan cooperative matrix dispatch 验证脚本。

**验收标准**:
- [ ] 属性查询成功返回 ≥ 3 种数据类型组合
- [ ] GPU dispatch 无 crash、输出与 CPU 参考误差 < 1e-3
- [ ] 记录支持的 M×N×K 形状和累加类型
- [ ] 对比 AMD-Engine kernel 用到的形状（`gemm_f16`, `gemm_f16i`, `xp_gemm_i8` 等），确认在支持范围内
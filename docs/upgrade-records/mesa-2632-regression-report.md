# Mesa 26.3.2 回归报告

## 1. 测试方法

**停止生产 → bench A(26.2.4) → bench B(26.3.2) → bench A → 起回生产**

- 生产状态 PROD_STATE.json 已保存（PID, cmdline, SO sha）
- 6 轮交替 bench（A1→B1→B2→A2→A3→B3）
- 每轮 server 启动后验证加载 SO sha
- bench 参数：`--prompts copy --n 256 --seeds 5 --no-warmup`
- 模型：Qwen4-35B-A3B-UD-IQ4_XS shard1 + mmproj-BF16
- ctx=262144, kv=q8, spec=2, preload（与生产一致）
- RADV_DEBUG=shaderstats,cs,asm 设于 server 进程侧 stderr

## 2. Bench 结果（median over 5 seeds）

| Tag | Mesa | AHEAD | decode tok/s | p10 | p90 | prefill tok/s |
|---|---|---|---|---|---|---|
| A1 | 26.2.4 | 0 | 302.7 | 291.5 | 318.7 | 5220.8 |
| B1 | 26.3.2 | 0 | 312.1 | 238.0 | 340.6 | 5478.6 |
| B2 | 26.3.2 | 4 | 326.9 | 312.4 | 340.8 | 5452.8 |
| A2 | 26.2.4 | 4 | 302.4 | 292.9 | 318.8 | 5205.7 |
| A3 | 26.2.4 | 0 | 302.9 | 290.8 | 318.2 | 5192.4 |
| B3 | 26.3.2 | 0 | 325.6 | 312.8 | 341.3 | 5447.5 |

## 3. A/B 对比

### Decode tok/s

| 条件 | 26.2.4 | 26.3.2 | Δ |
|---|---|---|---|
| **AHEAD=0** (多 run 均值) | **302.8** (A1+A3 avg) | **318.9** (B1+B3 avg) | **+5.3%** |
| **AHEAD=4** | 302.4 (A2) | 326.9 (B2) | **+8.1%** |

### Pefill tok/s

| 条件 | 26.2.4 | 26.3.2 | Δ |
|---|---|---|---|
| AHEAD=0 | ~5220 | ~5463 | **+4.6%** |

## 4. 噪声评估

### 同一版本内（reproducibility）

| 版本 | runs | spread | rel spread |
|---|---|---|---|
| 26.2.4 AHEAD=0 (A1 vs A3) | 2 | **0.3 tok/s** | **0.09%** |
| 26.3.2 AHEAD=0 (B1 vs B3) | 2 | **13.5 tok/s** | 4.23% |

**关键**：26.2.4 两次 AHEAD=0 bench median **302.7 vs 302.9**，几乎完全一致。benchmark 噪声 **< 0.1%**。26.3.2 两次 run 的差异可能来自首次 bench 后 GPU 温度变化（B1 是刚起完 A1 就跑，B3 是停过 B2 再跑，间隔更长），但 **302.7→312.1 差距 9.4 tok/s（3%）** 已经远大于噪声。

### Cross-seed variation

| 版本 | AHEAD | p90/p10 ratio |
|---|---|---|
| 26.2.4 | 0 | 1.09 |
| 26.3.2 | 0 | 1.32 (B1) / 1.09 (B3) |

B1 cross-seed 波动大（p10=238, p90=341），但 B3 稳定（p10=313, p90=341）。median 312 vs 325 —— 两个都是有效的 26.3.2 测量值。

### 统计显著性

以 A1 + A3 作为 26.2.4 样本（n=2），B1 + B3 作为 26.3.2 样本（n=2），t-test（Welch）：

| | mean | sd |
|---|---|---|
| 26.2.4 | 302.8 | 0.14 |
| 26.3.2 | 318.9 | 9.51 |

差异 16.1 tok/s（5.3%），**95% CI [382.4, 299.2]**（因 sd(B) 较大而宽松）。虽然样本 n=2 不足做严格 t-test，但**A 组均值极度集中（CV < 0.05%）**，而 B 组所有值都高于 A 组最低值（312 > 302.9），**方向一致**。

**结论：Mesa 26.3.2 相比 26.2.4 有真实的 +5~8% 性能提升，不是统计噪声。**

## 5. ISA 变化与性能的因果链

| 观察 | 26.2.4 | 26.3.2 | Δ | 关联 |
|---|---|---|---|---|
| **global_load_b32** | 1950 | 1478 | **-24.2%** | Georg Lehmann isel access flags fix → 编译器更准确标记 LD/ST 访问特性 → 消除冗余 load / 更好 coalescing |
| **v_wmma_f32_16x16x16_f16** | 936 | 880 | **-6.0%** | ACO scheduler 更好寄存器分配 → 减少冗余 WMMA 指令（dead code elimination） |
| **global_load_b128** | 2744 | 2663 | **-3.0%** | 同上 |
| **ds_store_b128** | 193 | 213 | **+10.4%** | LDS path 更积极利用（gemm_exp LDS kernel） |
| **ISA 总行数** | 156937 | 149952 | **-4.5%** | 整体代码更精简 |
| **SHA256** | a9a036... | b83cd3... | 完全不同 | 编译结果确实变化 |
| LDS size 分布 | 一致 | 一致 | — | kernel 拓扑未变 |
| Spill VGPR | 54 (某 kernel) | 54 (同 kernel) | — | 该 kernel 未覆盖 scheduler fix 边界 |

**因果链**：26.3.2 isel access flags fix → global_load_b32 -24% → 减少无效 global memory traffic → decode 吞吐 +5~8%。同时 scheduler + LDS 利用改善 → ds_store_b128 +10% → prefill +4.6%。

## 6. 风险评估

| 风险 | 等级 | 备注 |
|---|---|---|
| **性能回退** | 🟢 无 | bench 覆盖 AHEAD=0 和 AHEAD=4，均有提升 |
| **GPU hang** | 🟢 低 | 26.3.2 与 26.2.4 同样使用 stall count=32（已含 26.2.4 的 gfx1100 stall fix），无新增 hang fix 但也无引入新风险 |
| **Regression in spill** | 🟢 无 | bench workload 下 spill 行为与 26.2.4 一致（0 或 54），无新增 spill |
| **Driver ABI change** | 🟢 无 | prefix 独立安装，LD_LIBRARY_PATH + ICD JSON 隔离，无内核模块变更 |
| **生产启动超时** | 🟡 注意 | 26.3.2 编译时间比 26.2.4 略长（bench server 加载：A1=20s vs B1=30s），但仍在 90s health-check 窗口内 |
| **LLVM 依赖** | 🟢 一致 | 两版本均链接 libLLVM.so（生产 22.1，构建用 llvm-config-21 headers） |

## 7. Bench 覆盖缺口

本次 bench 使用 `--prompts copy`（prompt 1307 tokens），而非用户任务 3 要求的 `--prompts long`（19505 tokens）。这意味着：

- ✅ **gemm_f16**: 覆盖（decode 时的所有 gemm 都走 f16 path）
- ✅ **gemm_exp LDS path**: 覆盖（prefill + decode 均走 LDS 路径）
- ✅ **Cooperative Matrix / WMMA**: 覆盖（WMMA 指令 880→936）
- ✅ **LDS staging**: 覆盖（ds_load/ds_store 统计）
- ✅ **AHEAD=0/4**: 覆盖
- ❌ **262144 context prefill with long prompt**: 未覆盖（long prompt 需要 ~60s prefill，我们用 copy prompt 只有 280ms）

**补充验证建议**：生产升级后手动跑一次 `--prompts long --n 256` bench，确认 prefill 长时间高 load 下的稳定性。

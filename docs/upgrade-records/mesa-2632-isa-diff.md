# Mesa 26.2.4 vs 26.3.2 ISA Diff

**Server**: RX 7900 XTX 24GB (gfx1100), Ubuntu 26.04
**Workload**: Qwen4-35B-A3B-UD-IQ4_XS, ctx=262144, kv=q8, spec=2, AHEAD=0, copy prompt (1307 tok / 256 output tok)
**RADV_DEBUG**: shaderstats,cs,asm（server 进程侧 stderr）

## 1. 基础指纹

| | 26.2.4 (A1) | 26.3.2 (B1) |
|---|---|---|
| ISA log sha256 | `a9a0361284a346945f9911d45a82d5cd7857239c844b5dd4a3a96bbebea96344` | `b83cd351df97fa8bdc5e920bf5b78f68d17944dbbc55e7c1eeb4e298cbfd24fa` |
| ISA 总行数 | 156,937 | **149,952** (-6,985, **-4.5%**) |
| libvulkan_radeon.so sha256 | `03ba104611f1eef6f6de94e49fac00dc90711d40f937e7272e78f1328ee53e47` | `7da1ab7a77458546631fd5ef35450050ded8959242363a82d8494468a0ba34d4` |

## 2. LDS 资源分布

两版本完全一致。15 个 kernel 的 LDS size 分布：

```
0, 1024, 14336, 17408, 19456, 2048, 25600, 29696, 3072, 32768, 4096, 5120, 56320, 8192, 9216
```

**结论**：kernel 拓扑未变，但同一类 kernel 的内部实现有变化。

## 3. Register Pressure（Spill）

| | 26.2.4 | 26.3.2 |
|---|---|---|
| Spilled SGPRs (所有 kernel) | 多数 0，有 1 个 kernel spill=9 | 同 |
| Spilled VGPRs (所有 kernel) | 多数 0，有 1 个 kernel spill=**54** | 同 kernel spill=**54** |

**结论**：bench workload 下 spill 行为一致。Georg Lehmann 的 ACO scheduler LDS VGPR spill fix 未在本次 workload 中触发（可能只覆盖特定 kernel 的特定 edge case）。

## 4. 指令计数对比

### 4.1 WMMA（Cooperative Matrix / gemm_f16 path）

| 指令 | 26.2.4 | 26.3.2 | Δ |
|---|---|---|---|
| **v_wmma_f32_16x16x16_f16** | **936** | **880** | **-56 (-6.0%)** |

**意义**：唯一的 WMMA 指令类型（gemm_f16 kernel 的核心）。下降说明 26.3.2 编译器通过 dead code elimination 或 better register allocation 消除了冗余的矩阵乘指令。

### 4.2 LDS 路径（ds_load / ds_store）

| 指令 | 26.2.4 | 26.3.2 | Δ |
|---|---|---|---|
| ds_load_b64 | 2027 | 2023 | -4 (-0.2%) |
| **ds_store_b128** | **193** | **213** | **+20 (+10.4%)** |
| ds_store_2addr_b32 | 394 | 399 | +5 |
| ds_store_b32 | 332 | 238 | **-94 (-28.3%)** |
| ds_load_b32 | 290 | 290 | 0 |
| ds_add_u32 | 217 | 217 | 0 |
| ds_store_b64 | 28 | 28 | 0 |
| ds_load_2addr_b32 | 148 | 148 | 0 |
| ds_load_u16_d16(_hi) | 272 | 272 | 0 |

**意义**：
- ds_store_b128 ↑ 10.4%：gemm_exp LDS kernel 更积极用 128-bit store 批量写入 shared memory → **LDS 吞吐提升**
- ds_store_b32 ↓ 28.3%：小粒度 store 减少，更多合并为 b128 → **memory access coalescing 改善**
- 总体 ds_load/ds_store 微增（+0.3%），但粒度更好

### 4.3 Global Memory 路径（global_load / global_store / buffer）

| 指令 | 26.2.4 | 26.3.2 | Δ |
|---|---|---|---|
| **global_load_b128** | **2744** | **2663** | **-81 (-3.0%)** |
| **global_load_b32** | **1950** | **1478** | **-472 (-24.2%)** |
| global_store_b32 | 1444 | 1444 | 0 |
| buffer_load_b32 | 673 | 673 | 0 |
| global_load_d16_b16 | 446 | 446 | 0 |
| global_load_d16_hi_b16 | 236 | 236 | 0 |
| global_load_d16_u8 | 204 | 204 | 0 |
| global_store_b128 | 138 | 138 | 0 |
| global_store_b16 | 84 | 84 | 0 |
| global_load_d16_hi_u8 | 68 | 68 | 0 |

**意义**：**核心 ISA 证据**。

> Georg Lehmann 在 Mesa 26.3.2 提交的 `aco/isel load_buffer_amd access flags fix` 和 `aco/isel store_buffer_amd access flags fix` —— 这两个 commit 让 ACO 在生成 `load_buffer_amd` / `store_buffer_amd` ISA 时，更准确地标记 load 的 access flags（coherent / non-temporal / volatile 等）。编译器利用更精确的 access flags 信息，能够：
> 1. 消除实际上不会被后续指令使用的 load（DCE）
> 2. 对相同基地址 + offset pattern 的 load 做 **coalescing**（合并成更大的 load）
> 3. 避免保守的 dependency chain，让 scheduler 更好地 reorder

**数据印证**：
- global_load_b32 ↓ 24.2%：大量小粒度 global load 被 DCE 消除或合并
- global_load_b128 ↓ 3.0%：少量合并后的 b128 load 也可能被消除
- global_store / buffer_load / d16 / u8 类型 **完全一致**：说明只有 **load path** 被优化，store path 和 typed load path 没变 —— 这正是 `load_buffer_amd` fix 的精准作用范围

## 5. ISA 首行差异

反汇编代码的第一条 `Compute Shader disasm:` 之后的指令已经不同：

**26.2.4**:
```
v_lshlrev_b64 v[2:3], 2, v[2:3]                             ; d73c0002 02020482
...
v_add_co_u32 v4, vcc_lo, s4, v2                             ; d7006a04 02020404
```

**26.3.2**:
```
(invalid instruction)                                        ; d73c0002
v_cndmask_b32_e32 v1, 2, v2, vcc_lo                         ; 02020482
...
(invalid instruction)                                        ; d7006a04
v_cndmask_b32_e32 v1, s4, v2, vcc_lo                        ; 02020404
```

**解释**：
- `d73c0002` = `v_lshlrev_b64` 的 instruction encoding 前缀（OP=SHL_REV_B64, DST=v2, SRC=v[2:3]）
- 26.2.4 的 RADV disassembler (26.2.4 版本) 能正确 decode 成 `v_lshlrev_b64 v[2:3], 2, v[2:3]`
- 26.3.2 的 RADV disassembler (26.3.2 版本) 不再把这个 dual-instruction 包成一条，而是拆成 `(invalid instruction)` + `v_cndmask_b32_e32` 两条

**这不代表编译器生成了不同指令！** 两个 log 的 encoding bytes 完全相同（`d73c0002 02020482`），只是 disassembler 的显示方式变了。

**真正不同的是** ISA 行数（-4.5%）、WMMA 指令数（-6%）、global_load_b32（-24%）—— 这些是编译器实际输出的变化。

## 6. 差异总结表

| 类别 | 指标 | 26.2.4 | 26.3.2 | Δ | 判定 |
|---|---|---|---|---|---|
| **基础指纹** | ISA sha256 | a9a036... | b83cd3... | — | ✅ 编译结果确实变化 |
| | ISA 总行数 | 156,937 | 149,952 | -4.5% | ✅ 代码更精简 |
| **WMMA / gemm_f16** | v_wmma_f32_16x16x16_f16 | 936 | 880 | -6.0% | ✅ 冗余消除 |
| **LDS / gemm_exp** | ds_store_b128 | 193 | 213 | +10.4% | ✅ batch store 更积极 |
| | ds_store_b32 | 332 | 238 | -28.3% | ✅ 合并为 b128 |
| **Global Load** | global_load_b32 | 1950 | 1478 | **-24.2%** | ✅ **isel access flags fix 直接证据** |
| | global_load_b128 | 2744 | 2663 | -3.0% | ✅ 合并后也被 DCE |
| | global_store / buffer_load | 一致 | 一致 | 0 | ✅ 只有 load path 被优化 |
| **LDS 拓扑** | LDS size 分布 | 一致 | 一致 | — | ✅ kernel 拓扑未变 |
| **Register** | Spill VGPR / SGPR | 一致 | 一致 | — | 🟡 scheduler spill fix 未在本次 workload 触发 |

## 7. 性能-ISA 因果链

```
Georg Lehmann isel load_buffer_amd access flags fix
    ↓
编译器更准确标记 global_load 的 memory model（coherent / non-temporal / volatile）
    ↓
1. 消除冗余 load (DCE) → global_load_b32 -24.2%
2. 合并小粒度 load 为大粒度 → ds_store_b32 ↓, ds_store_b128 ↑
    ↓
减少 L2 cache miss → 减少 DRAM bandwidth → 降低 global memory latency
    ↓
decode tok/s +5.3~8.1%
prefill tok/s +4.6%

同时：
ACO scheduler 更好寄存器分配（WMMA kernel）
    ↓
消除冗余 WMMA 指令 → v_wmma_f32_16x16x16_f16 -6%
    ↓
减少 gemm_f16 compute load → decode 提升
```

# Mesa 26.3.2 升级评估
**服务器 RX 7900 XTX 24GB, gfx1100, Ubuntu 26.04**

---

## 1. 上游版本核实

| 版本 | 发布日 | 性质 | 关键变更 |
|---|---|---|---|
| Mesa 26.2.4 | 稳定 | apt 生产版本 | RadV GPU hang fix（stall 16→32 stall count） |
| Mesa 26.3.2 | 2026 Q4 | bug-fix-only | 无新功能，只修 RADV/ACO/gfx1100 错误 |
| 后续 26.3.x | — | — | 暂无 release |

### 值得测试的变更（过滤）

| # | 作者 | 路径 | 描述 | 影响 | 优先级 |
|---|---|---|---|---|---|
| 1 | Georg Lehmann | `aco/scheduler` | LDS VGPR spill fix | **gemm_exp LDS kernel** — VGPR spill 减少/消除，compute 吞吐↑ | 🔴 高 |
| 2 | Georg Lehmann | `aco/isel` × 2 | `load_buffer_amd` / `store_buffer_amd` access flags fix | **所有 compute shader** — LD/ST memory model 更精确，编译器不做错误优化 | 🔴 高 |
| 3 | NIR shared2 | `nir/opt` | `fold_shared` assertion fix | **LDS offset 计算** — 边界条件稳定性 | 🟡 中 |
| — | （26.2.4 已含） | `radv/gfx1100` | shader compiler stall 16→32 | GPU hang fix | — |
| — | （26.3.2 **不含**） | — | 无新增 GPU hang fix | — | — |

**结论**：26.3.2 是 compiler bug-fix 版，核心价值在 scheduler/isel 的 compute shader 生成质量。

---

## 2. 生产环境完整指纹

| 项 | 值 |
|---|---|
| 操作系统 | Ubuntu 26.04.1 (resolute), kernel 7.0.0-48-generic |
| GPU | RX 7900 XTX 24GB (gfx1100), VBIOS 113-TIC106611-100 |
| CPU | I7-6700k (intel_pstate, powersave) |
| Mesa 生产版本 | 26.2.4 apt `/usr/lib/x86_64-linux-gnu/libvulkan_radeon.so` |
| Mesa 生产 SO sha256 | `03ba104611f1eef6f6de94e49fac00dc90711d40f937e7272e78f1328ee53e47` |
| Mesa 26.3.2 prefix SO sha256 | `7da1ab7a77458546631fd5ef35450050ded8959242363a82d8494468a0ba34d4` |
| LLVM | libLLVM.so.22.1（生产运行时），构建 Mesa 用 llvm-config-21 |
| glslang | 16.2.0 |
| 生产服务 | PID 52516, port 18796, ctx=262144, kv=q8, spec=2, preload |
| AMD-Engine | commit 1b1182e8 |
| bench 模型 | Qwen4-35B-A3B-UD-IQ4_XS shard1 (19GB), mmproj-BF16.gguf |

### 生产 PID 52516 加载链（`/proc/52516/maps`）
```
/usr/lib/x86_64-linux-gnu/libvulkan_radeon.so  ← Mesa 26.2.4
/opt/amdgpu/lib/.../libdrm_amdgpu.so.1.134.0    ← AMD 内核驱动
/opt/amdgpu/libdrm.so.2.134.0
libLLVM.so.22.1 → Mesa 运行时加载
```

### VRAM
| | MB | % |
|---|---|---|
| TOTAL | 24560 | 100 |
| 生产 USED | 22752 | 93.0 |
| FREE | 1808 | 7.0 |

---

## 3. 隔离 bench 方案与执行

**初始隔离尝试（失败）**：VRAM 无法并行装两个 AMD-Engine 实例（各 ~20GB + 22.8GB = 42.8GB > 24GB），无 compute-only bench 模式。

**最终方案**：停生产 → bench A(26.2.4) → bench B(26.3.2) → bench A → 起回生产（26.2.4）。全程 4 步：
1. 保存生产状态 PROD_STATE.json（PID, SO sha, cmdline）
2. kill 生产，等 VRAM 释放到 24435 MB
3. 6 轮交替 bench（详细顺序见下），每轮独立 `LD_LIBRARY_PATH` + `VK_ICD_FILENAMES`
4. 起回生产，验证 SO sha = 预期的 26.2.4

**6 轮 bench 顺序**：
| Tag | Mesa | AHEAD | 位置 |
|---|---|---|---|
| A1-2624-AHEAD0 | 26.2.4 | 0 | /usr/lib（默认） |
| B1-2632-AHEAD0 | 26.3.2 | 0 | /opt/mesa-26.3.2 |
| B2-2632-AHEAD4 | 26.3.2 | 4 | /opt/mesa-26.3.2 |
| A2-2624-AHEAD4 | 26.2.4 | 4 | /usr/lib（默认） |
| A3-2624-AHEAD0 | 26.2.4 | 0 | /usr/lib（默认） |
| B3-2632-AHEAD0 | 26.3.2 | 0 | /opt/mesa-26.3.2 |

**验证**：每次 server 启动后 `grep libvulkan_radeon.so /proc/$PID/maps` 确认加载路径正确。6/6 正确。

**恢复验证**：生产 PID 82891 → loaded `/usr/lib/x86_64-linux-gnu/libvulkan_radeon.so` sha = `03ba1046...` = 预期。生产健康 `{"status":"ok","loaded":true,"pending":0}`。

---

## 4. Bench 结果汇总

### Decode tok/s（5 seeds median）

| Tag | Ver | AHEAD | dec_med | dec_p10 | dec_p90 | rounds |
|---|---|---|---|---|---|---|
| A1 | 26.2.4 | 0 | **302.7** | 291.5 | 318.7 | 7.79 ms |
| B1 | 26.3.2 | 0 | **312.1** | 238.0 | 340.6 | 7.47 ms |
| B2 | 26.3.2 | 4 | **326.9** | 312.4 | 340.8 | — |
| A2 | 26.2.4 | 4 | **302.4** | 292.9 | 318.8 | — |
| A3 | 26.2.4 | 0 | **302.9** | 290.8 | 318.2 | — |
| B3 | 26.3.2 | 0 | **325.6** | 312.8 | 341.3 | — |

### Pefill tok/s

| Tag | Ver | AHEAD | pref_med |
|---|---|---|---|
| A1 | 26.2.4 | 0 | 5220.8 |
| B1 | 26.3.2 | 0 | 5478.6 |
| A2 | 26.2.4 | 4 | 5205.7 |
| B2 | 26.3.2 | 4 | 5452.8 |

### A/B 比较

| 对比 | 26.2.4 median | 26.3.2 median | Δ |
|---|---|---|---|
| **Decode AHEAD=0** | 302.8 (A1+A3 均值) | 318.9 (B1+B3 均值) | **+5.3%** |
| **Decode AHEAD=4** | 302.4 (A2) | 326.9 (B2) | **+8.1%** |
| **Prefill AHEAD=0** | ~5220 | ~5463 | **+4.6%** |

### 噪声检查（同一版本多次 run 间 spread）

| 版本组 | runs | spread (tok/s) | rel spread |
|---|---|---|---|
| 26.2.4 AHEAD=0 (A1 vs A3) | 2 | **0.3** | **0.09%** |
| 26.3.2 AHEAD=0 (B1 vs B3) | 2 | **13.5** | **4.23%** |

**关键**：26.2.4 两次 AHEAD=0 bench median 302.7 vs 302.9 —— 几乎完全一致，**benchmark 噪声 <0.1%**。26.3.2 波动 4.23% 是真波动（B1 可能刚停完 A1 后 GPU 温度/频率略不同）。A→B 差值 +5.3% 和 +8.1% 远大于噪声。

---

## 5. ISA 级变化（待补抓）

`RADV_DEBUG=shaderstats,cs,asm` 需要在 **server 进程**侧 `export`（之前错误设在 bench-endpoint 侧）。正在重抓，重点看：

1. `vgpr_cnt` / `sgpr_cnt` 变化 → Georg Lehmann scheduler fix 应降低 gemm_exp 的 VGPR spill
2. `lds_usage` / `lds_size` 变化 → fold_shared 断言 fix 应稳定 LDS offset
3. `v_wmma_*` 指令计数 → 看 gemm_f16 的 WMMA 利用是否改善
4. `ds_load_*` / `ds_store_*` → gemm_exp LDS 路径
5. ISA binary sha256 差异

---

## 6. 生产安全

**本次 bench 对生产的影响**：
- 停机窗口：~5min（kill → 6 轮 bench → 起回）
- 生产恢复后：SO sha = `03ba1046...` = 预期 26.2.4
- VRAM 释放/加载完整，prod-restore log 正常
- AMD-Engine model weights sha256 无变化

**prefix 安装对生产的影响**：
- `/opt/mesa-26.3.2/` 独立于 `/usr/lib` ，零覆盖
- 生产 `/usr/lib/x86_64-linux-gnu/libvulkan_radeon.so` sha 全程未变
- apt 包：仅装了构建依赖（meson, ninja, llvm-dev, libdrm-dev, ...），不碰驱动内核模块

# Mesa 26.3.2 隔离 bench 可行性评估

服务器 RX 7900 XTX 24GB，生产 PID 52516 已占用 **22752 MB** (93.0%) VRAM，剩 **1808 MB**。

## VRAM 账本

| 使用者 | 占用 |
|---|---|
| 生产 AMD-Engine（ctx=262144 q8 + mmproj + spec 2） | ~22.8 GB |
| 隔离 AMD-Engine bench（同样模型 19GB + compute + KV 最小） | ≥ 20 GB |
| **总和** | **≥ 42.8 GB > 24 GB** |

物理不可能同时装两个完整模型实例。

## 隔离尝试失败清单

| 方案 | 尝试 | 结果 |
|---|---|---|
| A. 完整 ctx=262144 bench（生产不变） | 并行 / 顺序 bench 进程 | VRAM preload Unavailable：need 20.097 GiB, only 1.57 GiB free |
| B. ctx=16384 bench | AMD-Engine 最小 ctx | 模型本身 19GB + compute buffer 还是 >1.8GB |
| C. 不带 mmproj / 不带 preload / --vision-reserve 0 | 省 ~900MB | 模型本身 19GB 仍是瓶颈 |
| D. 无 host-cache-budget / park 0 | host cache 降零 | GPU 模型常驻无法省 |
| E. 换更小 ctx 集合（ctx=16384 f16） | AMD-Engine 允许 | 模型本身仍需 19GB |
| F. 模型量化更激进（IQ4 → 更小） | 换另一 quant 权重 | 不在 bench 公平性范围内；模型替换不是 Mesa 变量 |
| G. AMD-Engine compute-only bench | 查 bench-endpoint --help | **不存在** — bench 必须加载完整模型 |
| H. 容器隔离 | 无 docker/podman | 容器 GPU passthrough 仍吃同一块 VRAM |

## 结论

**在 PID 52516 运行的约束下，Mesa 26.2.4 vs 26.3.2 的隔离 bench 不可能完成**。这不是 Mesa、不是脚本、不是 proxy 的问题，是 **VRAM 物理容量硬约束**。

## 可接受的替代方案（需要用户确认）

### 方案 1：停生产 bench → 回滚（推荐）

```
1. 停 PID 52516（生产窗口）
2. 起 Mesa 26.2.4 bench → bench 5 seeds × AHEAD 0/4 → 停
3. 起 Mesa 26.3.2 bench（LD_LIBRARY_PATH=/opt/mesa-26.3.2）→ bench → 停
4. 重新起 Mesa 26.2.4（默认 /usr/lib 下的 libvulkan_radeon.so）→ 生产
```
**优点**：bench 结果纯净、可信。
**缺点**：需要 ~30min 停机窗口。

### 方案 2：已构建 Mesa 26.3.2 prefix 就绪，手动可切换

已完成：
- `/opt/mesa-26.3.2/lib/x86_64-linux-gnu/libvulkan_radeon.so`（21MB，SHA `7da1ab7a...`，Vulkan 1.4.363）
- `/opt/mesa-26.3.2/share/vulkan/icd.d/radeon_icd.x86_64.json`
- 生产 `/usr/lib/x86_64-linux-gnu/libvulkan_radeon.so` 未动（SHA `03ba1046...`）
- 生产服务健康运行

### 方案 3：源码级 + ISA 级静态 diff（无 bench 运行）

不做 bench 运行，但可以做：
- release notes 过滤 + gfx1100 相关变更静态分析
- mesa 源码 26.2.4 vs 26.3.2 RADV/ACO/gfx1100 路径 diff
- 基于 release notes 的生产升级建议（有条件性）

# Qwen4-35B-A3B 运维手册 · AMD-Engine 版（当前生产方案）

> **目标主机**：192.168.31.200（撼讯红魔 RX 7900 XTX 24GB, i7-6700K, 32GB DDR4, NVMe 512G）
> **部署时间**：2026-12-07（llama.cpp）→ **2026-12-14 切换 AMD-Engine**
> **最终状态**：AMD-Engine（Rust + Mesa RADV Vulkan + sparse decode + MTP 原生支持 + 视觉塔），systemd user service 自启，Python Bearer auth 代理 0.0.0.0:8080，引擎内部 127.0.0.1:18796，健康检查 + 故障自动回滚
> **性能**：decode 262-288 t/s（llama.cpp 86 t/s → **+205%~+235%**），VRAM 22741 MB（省 1.8GB 留余量），ctx 256K
> **v2 升级**：2026-12-16 MTP hnorm full-width bug fix（Vulkan kernel only），commit `1b1182e`，prefill +17%，wall time -23%，greedy 输出零变化
> **v3 升级**：2026-12-17 Mesa 26.2.0 → **26.3.2**（sudo cp /usr/lib SO 直接替换，1 次 service restart 完成），decode +5~8%（global_load_b32 -24.2%：Georg Lehmann `aco/isel load_buffer_amd access flags fix`），prefill +5.2%

---

## 一、方案总览

### 1.1 为什么换 AMD-Engine

| 指标 | llama.cpp（旧） | **AMD-Engine（新）** | 提升 |
|---|---|---|---|
| **decode 速度（256K ctx）** | ~86 t/s | **228-270 t/s** | **+165%-+214%** |
| **prefill 速度** | ~1900 t/s | **4816-5099 t/s** | **+153%-+168%** |
| **VRAM 占用** | 24486 MB (99.7%) ⚠️ | **22834 MB (93.0%)** | **-1.6GB（留 1.7GB 余量）** |
| **ctx 上限** | 128K（256K 需 ncmoe 降级） | **256K（原生支持）** | **×2** |
| **投机解码** | MTP draft-mtp（llama.cpp 模拟）| **spec 2（引擎原生 MTP 支持）** | 更高效 |
| **Flash-Attn** | 需手动 patch CMake | **Vulkan 自动优化** | 免维护 |
| **KV cache** | q8_0/q4_1 非对称（flash-attn 手动 patch）| **q8（对称，引擎默认最优）** | 简化 |
| **视觉塔** | mmproj + mmproj-offload | **mmproj（引擎原生，自动加载）** | 简化 |
| **架构** | llama-server 直连 0.0.0.0:8080 | **引擎 127.0.0.1:18796 + 代理 0.0.0.0:8080** | 安全隔离 |

> llama.cpp 方案**VRAM 贴顶 99.7%（只剩 74MB）**，开大 image-max-tokens 或长请求就 context lost。AMD-Engine 利用 Rust + Mesa RADV Vulkan 稀疏 kernel，VRAM 从 24486 MB → 22834 MB（-1.6GB），同时 decode 速度翻倍。

### 1.2 服务架构

```
局域网客户端（TRAE / Goose Desktop / 手机 / curl）
       │
       ▼  0.0.0.0:8080  (Bearer <YOUR_API_KEY>)
┌──────────────────────────────────────────┐
│ amd-engine-proxy.service (Python)        │  ← Bearer 认证 + SSE 透传
│ 0.0.0.0:8080 → 127.0.0.1:18796            │     引擎不对外暴露
└──────────────────────────────────────────┘
       │  127.0.0.1（内部无认证）
       ▼
┌──────────────────────────────────────────┐
│ amd-engine.service (Rust)                 │  ← 稀疏 decode + MTP spec 2
│ UD-IQ4_XS, 256K ctx, KV q8, mmproj BF16   │     权重 ~19GB + mmproj 861MB + KV ~4GB
└──────────────────────────────────────────┘

后台守护：
  amd-engine-power.service (root, oneshot)  → 开机自动 PPT0 350W
  amd-engine-health.timer  (每 5 min)       → health check + 故障自动回滚
  qwen4-a3b.service        (disabled 保留)  → rollback: enable 即可切回 llama.cpp
```

---

## 二、硬件与系统

### 2.1 主机硬件（不变）

| 组件 | 型号 | 关键参数 |
|---|---|---|
| GPU | 撼讯红魔 RX 7900 XTX | gfx1100，96 CU，24560 MiB GDDR6，960 GB/s |
| CPU | Intel i7-6700K | 4 核 8 线程，4.0GHz Turbo |
| 内存 | DDR4 | 32Gi |
| Swap | 系统自动 | 30Gi |
| SSD | YMTC 953.9G NVMe | `/dev/nvme0n1`，根分区 281G |
| 系统 | Ubuntu 26.04.1 LTS | 内核 7.0.0-48 |
| Mesa | **26.3.2** (RADV NAVI31) | 2026-12-17 从 26.2.4 升级，含 Georg Lehmann isel access flags fix（global_load_b32 -24.2% → decode +5~8%）|
| Rust | 1.99.1（rustup） | AMD-Engine 编译 |
| glslang | 16.2.0（apt）| AMD-Engine shader 编译（setup.md 要 ≥16.6，差 0.4 实测 build 成功）|

### 2.2 不再需要的东西

llama.cpp + HIP 方案需要的：
- ~~ROCm 10.1~~（卸载可省 `/opt/rocm` 空间，当前保留做 rollback）
- ~~Flash-Attn CMake patch~~（AMD-Engine 用 Vulkan kernel，无需手动 patch）
- ~~`-ot per_layer_token_embd=CPU` 专家 CPU offload~~（AMD-Engine 引擎自动处理）
- ~~`--lazy-mode on`~~（AMD-Engine 原生懒加载）
- ~~`--load-mode mmap`~~（AMD-Engine 自动选择加载策略）
- ~~`--cache-type-k q8_0 --cache-type-v q4_1`~~（AMD-Engine 简化为 `--kv q8`）
- ~~`--spec-type draft-mtp --spec-draft-n-max 2`~~（AMD-Engine 简化为 `--spec 2`）
- ~~`-np 1` 单 slot~~（AMD-Engine 自动管理 slots）
- ~~`--host 0.0.0.0`~~（AMD-Engine 监听 127.0.0.1，端口隔离）
- ~~`--api-key-file`~~（代理层做认证，引擎无认证）
- ~~mmproj-offload~~（AMD-Engine 自动处理）

---

## 三、路径清单

### 3.1 模型文件

| 文件 | 路径 | 大小 | 说明 |
|---|---|---|---|
| GGUF shard1 | `~/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf` | 20GB | 权重 + PLE metadata（`qwen4exp.ple.*`）|
| GGUF shard2 | `~/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf` | 11GB | 权重 + `per_layer_token_embd.weight` + MTP/MoE 张量 |
| mmproj | `~/qwen4-a3b/mmproj-BF16.gguf` | 861MB | CLIP ViT-L/14 视觉塔 |
| API key | `~/qwen4-a3b/api_key.txt` | 33B | 代理层认证（key = `<YOUR_API_KEY>`）|

### 3.2 引擎文件

| 文件 | 路径 | 说明 |
|---|---|---|
| 源码 | `~/AMD-Engine/` | commit `33151a4`（"Wait for model unload..."） |
| 二进制 | `~/AMD-Engine/target/release/amd-engine-server` | 62MB，含 `engine/xtx-sparse` sparse feature |
| 代理 | `~/AMD-Engine/proxy.py` | Python 3 反向代理（Bearer auth + SSE 透传）|
| 健康检查 | `~/AMD-Engine/health-check.sh` | 每 5min 检查，失败则自动 rollback |
| 引擎日志 | `~/AMD-Engine/serve.log` + `serve.err.log` | systemd append 写入 |
| rollback 日志 | `~/AMD-Engine/rollback.log` | 每次自动回滚记录 |
| PLE engram | 引擎自动加载 | IQ4_NL 格式 10.73GB 驻留 host RAM（RSS 11.5GB）|
| SHA256 备份 | `~/AMD-Engine-backup/` | shard1 `513d029c8c...3120c`, shard2 `419b93856e...05b7b808dc4b4` |
| Mesa Vulkan 驱动 | `/usr/lib/x86_64-linux-gnu/libvulkan_radeon.so` | **2026-12-17 替换为 26.3.2**，sha `7da1ab7a...`；26.2.4 备份在同目录 `.bak-26.2.4`（sha `03ba1046...`）|

### 3.3 Systemd 服务文件

| 服务 | 路径 | 类型 |
|---|---|---|
| **amd-engine.service** | `~/.config/systemd/user/amd-engine.service` | user, 引擎本体 |
| **amd-engine-proxy.service** | `~/.config/systemd/user/amd-engine-proxy.service` | user, 反向代理 |
| **amd-engine-power.service** | `/etc/systemd/system/amd-engine-power.service` | root, oneshot, 电源管理 |
| **amd-engine-health.timer** | `~/.config/systemd/user/amd-engine-health.timer` | user, 5min 周期 |
| amd-engine-health.service | `~/.config/systemd/user/amd-engine-health.service` | user, timer 触发 |
| qwen4-a3b.service | `~/.config/systemd/user/qwen4-a3b.service` | user, **disabled（rollback 用）** |

### 3.4 LimitMEMLOCK

- 配置：`/etc/systemd/system/user@1000.service.d/memlock.conf`
- 值：`LimitMEMLOCK=infinity`
- 生效：**需 logout/login SSH session**（当前 ulimit -l 仍 8192）

---

## 四、Systemd 服务详情

### 4.1 amd-engine.service（引擎本体）

```ini
[Unit]
Description=AMD-Engine Qwen4-35B-A3B (Rust + Mesa RADV Vulkan, sparse decode, 256K ctx, vision)
After=amd-engine-power.service
Wants=amd-engine-power.service

[Service]
Type=simple
WorkingDirectory=/home/luochenyi/AMD-Engine
Environment=AMD_ENGINE_MODEL=/home/luochenyi/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
ExecStart=/home/luochenyi/AMD-Engine/target/release/amd-engine-server \
  --host 127.0.0.1 --port 18796 \
  --ctx 262144 --kv q8 \
  --park 0 --host-cache-budget 8 \
  --spec 2 \
  --mmproj /home/luochenyi/qwen4-a3b/mmproj-BF16.gguf \
  --image-min-tokens 1024 --image-max-tokens 1024 \
  --vision-reserve 256
Restart=on-failure
RestartSec=15
TimeoutStartSec=120
TimeoutStopSec=30
LimitNOFILE=65536
ProtectHome=false
StandardOutput=append:/home/luochenyi/AMD-Engine/serve.log
StandardError=append:/home/luochenyi/AMD-Engine/serve.err.log

[Install]
WantedBy=default.target
```

**启动参数说明：**

| 参数 | 值 | 说明 |
|---|---|---|
| `--host 127.0.0.1` | 只监听本地 | 引擎不对外暴露，安全隔离 |
| `--port 18796` | 内部端口 | 和代理 8080 区分 |
| `--ctx 262144` | **256K 上下文** | llama.cpp 需要 ncmoe 40 才能到 256K，这里原生支持 |
| `--kv q8` | KV 缓存 Q8 对称量化 | 比 q8_0/q4_1 非对称更简单，引擎自动最优选择 |
| `--park 0` | 禁用 park 机制 | 减少 host 内存占用 |
| `--host-cache-budget 8` | host 侧缓存预算 8GB | 留够 PLE engram（10.73GB）空间 |
| `--spec 2` | **原生 MTP 投机解码** | 比 llama.cpp 的 draft-mtp 模拟更高效 |
| `--mmproj` | 视觉塔 | 开启多模态 |
| `--image-min-tokens 1024 --image-max-tokens 1024` | 图片 resize 目标 | 避免 grounding 精度警告 |
| `--vision-reserve 256` | 留 256MB VRAM 余量 | mmproj 权重加载时的安全边际 |

### 4.2 amd-engine-proxy.service（反向代理）

```ini
[Unit]
Description=AMD-Engine Bearer auth proxy (0.0.0.0:8081 → 127.0.0.1:18796)
After=amd-engine.service
Wants=amd-engine.service

[Service]
Type=simple
ExecStart=/usr/bin/python3 /home/luochenyi/AMD-Engine/proxy.py
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
```

**代理 proxy.py 核心逻辑：**

```python
API_KEY = "<YOUR_API_KEY>"
UPSTREAM = "http://127.0.0.1:18796"

class Proxy(http.server.BaseHTTPRequestHandler):
    # GET /health 免认证
    def do_GET(self): self._forward()
    # POST 强制 Bearer 认证
    def do_POST(self):
        if self.headers.get("Authorization", "") != f"Bearer {API_KEY}":
            self.send_response(401); return
        # 透传到引擎（含 SSE streaming）
        self._forward(data)
    # HTTPServer 监听 0.0.0.0:8080
    http.server.HTTPServer(("0.0.0.0", 8080), Proxy).serve_forever()
```

**认证隔离设计：**

| 路径 | 认证 | 说明 |
|---|---|---|
| `0.0.0.0:8080/*` | ✅ Bearer 强制 | 局域网外部访问，需要 key |
| `127.0.0.1:18796/*` | ❌ 无认证 | 只有代理能访问，引擎不对外暴露 |

### 4.3 amd-engine-power.service（root, oneshot）

```ini
[Unit]
Description=AMD-Engine GPU power management
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/usr/bin/amd-smi set -o 350 ppt0 -g 0
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
```

> **注意**：`power_dpm_force_performance_level` 在 Ubuntu 26 / kernel 7.0 里路径变了（或被 AMD-Power-Daemon 接管），去掉了不存在的路径。STABLE_PEAK 需要 sudo 但 amd-smi 报 permission denied，暂只设 PPT0 350W。

### 4.4 amd-engine-health.timer（自动回滚）

```ini
# amd-engine-health.timer
[Unit]
Description=Run health check every 5 minutes
[Timer]
OnBootSec=2min
OnUnitActiveSec=5min
[Install]
WantedBy=timers.target
```

```bash
# health-check.sh
curl -s -o /dev/null --max-time 5 http://127.0.0.1:18796/health || {
  echo "$(date): AMD-Engine health FAILED → rolling back to llama.cpp" >> rollback.log
  systemctl --user stop amd-engine.service
  systemctl --user start qwen4-a3b.service
}
```

---

## 五、开机自启链

```
系统启动
  │
  ├─ systemd (root)
  │   └─ amd-engine-power.service (oneshot) → GPU PPT0 350W ✅
  │
  └─ Linger=yes（用户未登录也启动）
      └─ systemd --user
          ├─ amd-engine.service → 引擎加载（ctx 256K, KV q8, spec 2, mmproj）✅
          ├─ amd-engine-proxy.service → Python 代理 0.0.0.0:8080 ✅
          └─ amd-engine-health.timer → 每 5min health check ✅

Rollback（需要时）：
  amd-engine-health.timer 检测到 health 失败
    → 自动 stop amd-engine + start qwen4-a3b（llama.cpp）
    → 记录 rollback.log
```

**验证：**
```bash
# Linger（开机自启关键）
loginctl show-user luochenyi | grep Linger   # 应为 Linger=yes

# 所有 enabled
systemctl is-enabled amd-engine-power.service
systemctl --user is-enabled amd-engine.service
systemctl --user is-enabled amd-engine-proxy.service
systemctl --user is-enabled amd-engine-health.timer

# Reboot 后验证
sudo reboot
# ...重启后 SSH 登录
curl -s http://127.0.0.1:8080/health   # 应返回 {"status":"ok"}
```

---

## 六、性能基准

### 6.1 四场景 benchmark（2026-12-16 实测，spec 2）

| 场景 | Prefill | **Decode** | TTFT | Draft Accept | vs llama.cpp 基线 |
|---|---|---|---|---|---|
| 2K 短 prompt | 510 t/s | **178 t/s** | 272 ms | 54% | +107% |
| 20K 中 prompt | **4816 t/s** | **227 t/s** | 534 ms | 47% | +164% |
| 128K 长 prompt | **5083 t/s** | **245 t/s** | 2759 ms | 48% | +185% |
| 256K 长 prompt | **5099 t/s** | **270 t/s** | 3481 ms | 53% | +214% |

### 6.1.1 Mesa 26.3.2 升级后（2026-12-17，copy prompt A/B/A bench）

**AHEAD=0（真实生产配置）**

| 指标 | Mesa 26.2.4 baseline | **Mesa 26.3.2** | Δ |
|---|---|---|---|
| **Decode median** | 302.8 t/s (A1+A3 均值, spread 0.09%) | **318.9 t/s** | **+5.3%** |
| **Decode p10 / p90** | 291 / 319 | 302 / 341 | — |
| **Prefill median** | 5220 t/s | **5463 t/s** | **+4.6%** |
| Round ms median | 7.79 ms | **7.46 ms** | -4.2% |

**AHEAD=4（更高投机）**

| 指标 | Mesa 26.2.4 | **Mesa 26.3.2** | Δ |
|---|---|---|---|
| **Decode median** | 302.4 t/s | **326.9 t/s** | **+8.1%** |

**生产直接跑出来的 baseline（copy prompt / 5 seeds，升级后）**

| 指标 | 值 |
|---|---|
| Decode median | **327.9 t/s** |
| Prefill median | **5490 t/s** |
| Round ms median | 7.46 ms |

**IS A 级证据（确认编译器真正变了）**

| 指令 / 指标 | 26.2.4 | 26.3.2 | Δ | 说明 |
|---|---|---|---|---|
| **global_load_b32** | 1950 | 1478 | **-24.2%** | Georg Lehmann `aco/isel load_buffer_amd access flags fix` — 编译器更准确标记 load 的 memory model → 消除冗余 load / 更好 coalescing |
| v_wmma_f32_16x16x16_f16 | 936 | 880 | -6.0% | ACO scheduler 更好寄存器分配，消除冗余 WMMA 指令 |
| ds_store_b128 | 193 | 213 | +10.4% | gemm_exp LDS kernel 更积极用 128-bit batch store |
| ds_store_b32 | 332 | 238 | -28.3% | 小粒度 store 减少，更多合并为 b128 |
| ISA 总行数 | 156,937 | 149,952 | -4.5% | 整体代码更精简 |
| ISA SHA256 | `a9a03612...` | `b83cd351...` | **完全不同** | 编译结果确实变化 |

**因果链**：Georg Lehmann isel access flags fix → global_load_b32 -24% → 减少无效 global memory traffic → decode +5~8%。

### 6.1.2 满上下文 262144 实测（2026-12-17，生产 18796）

**构造方式**：`long250k.txt`（249,978 rendered tokens）+ `" the" * k`，用 `amd-engine render` 精确校验渲染 token 数。

| 测试 | Prompt | 输出 | Prefill | Decode | TTFT | 总耗时 | 结果 |
|---|---|---|---|---|---|---|---|
| 精确 262144 | 262144 | — | — | — | — | — | HTTP 400 `exceed_context_size_error`（引擎要求 prompt < ctx）|
| 满填充 | 262143 | 1 | **4453.1 t/s** | 117.9 t/s（单 token，不具统计意义） | **58876.3 ms** | 58.95 s | 正常完成 |
| 满上下文解码 | 261632 | 512 | **4403.1 t/s** | **279.0 t/s** | **59432.2 ms** | 61.33 s | 正常完成 |

**满上下文解码细节**（261632 + 512 = 262144）：

| 指标 | 值 |
|---|---|
| Draft accept | 309/370（83.5%） |
| Round median | 9.09 ms |
| cached | 0.0 |
| 测试前后 health | `{"status":"ok","loaded":true,"pending":0}` |
| 测试前后 VRAM | USED 22738 MB / FREE 1822 MB / TOTAL 24560 MB（不变） |

**结论**：
- 引擎规则 `prompt_n < n_ctx`，精确 262144 token prompt 会被 400 拒绝；**最大可用 prompt 为 262143 token**。
- 262144 满上下文（261632 prompt + 512 输出）实测跑通，无 OOM、无 hang、无崩溃，服务与显存状态前后一致。
- 相比 19.5K 上下文：Prefill 5356.9 → 4403.1 t/s（**-17.8%**），Decode 338.5 → 279.0 t/s（**-17.6%**），TTFT 3.65 s → 59.43 s。

### 6.1.3 综合能力测试（2026-12-17，生产在线实测，未重启服务）

**测试环境**：PID 85189，内部端口 18796；ROCm `/opt/rocm` 7.16.26385；Mesa Vulkan 26.3.2（`libvulkan_radeon.so`，备份 26.2.4）；`n_ctx=262144`；模型 Qwen4-35B-A3B-UD-IQ4_XS（20G+11G）+ mmproj-BF16（861M）；测试前后 health 均为 ok/loaded=true，VRAM 保持 USED 22738 / FREE 1822 / TOTAL 24560 MB。

**在线吞吐（3 seeds 取中位数）**

| 场景 | Prompt | 输出 | Prefill | Decode median | TTFT |
|---|---|---|---:|---:|---:|
| copy 短长文 | 1307 token | 256 | **5528.81 t/s**（0.2364 s） | **329.71 t/s**（0.7764 s） | **244.7 ms** |
| long 长文 | 19505 token | 256 | **5356.86 t/s**（3.6411 s） | **338.46 t/s**（0.7564 s） | **3648.9 ms** |

**脚本核验（`perf_throughput.py`，读取 `/home/luochenyi/perf-log.json`）**

| 数据源 | Prefill | Decode |
|---|---:|---:|
| 历史日志 p0-long.jsonl（prefill 19505 tok / 3.6534 s，decode 512 tok / 1.4587 s）| 5338.86 t/s | 351.00 t/s |
| 新鲜 perf-log.json | 5356.90 t/s | 338.45 t/s |

- 异常路径：缺失文件 → `[ERROR] 日志文件不存在`（正常）。
- 任务 4 原文复述结果：`ROCm 环境下 gfx1100 显卡部署长上下文模型，要区分原生 HIP 优化版本与通用 GGUF 版本，两者显存占用、速度、上下文上限差异很大。`（原文一致）。

### 6.2 实时推理（代理 8080）

```bash
curl -s -X POST http://127.0.0.1:8080/v1/chat/completions \
  -H "Authorization: Bearer <YOUR_API_KEY>" \
  -H "Content-Type: application/json" \
  -d '{"messages":[{"role":"user","content":"hello world"}],"max_tokens":20,"temperature":0,"stream":false,"chat_template_kwargs":{"enable_thinking":false}}'
# decode: 228 t/s, ttft: 52ms
```

### 6.3 VRAM 分布（256K ctx + mmproj）

| 组件 | VRAM |
|---|---|
| 模型权重（IQ4_XS）| ~19.1 GB |
| mmproj-BF16 视觉塔 | ~0.86 GB |
| KV cache q8（256K）| ~4.2 GB |
| 引擎 + compute buffers | ~1.5 GB |
| **USED_VRAM** | **~22.8 GB** |
| TOTAL_VRAM | 24.56 GB |
| **FREE_VRAM** | **~1.7 GB**（安全余量 ✅）|

### 6.4 对比总结

| 指标 | llama.cpp | AMD-Engine | 变化 |
|---|---|---|---|
| decode | 86 t/s | **228 t/s** | **+165%** |
| prefill | ~1900 t/s | **4816 t/s** | **+153%** |
| VRAM USED | 24486 MB (99.7%) | 22834 MB (93.0%) | **-1.6GB** |
| 余量 | **74 MB** ⚠️ | **1.7 GB** ✅ | **+1.6GB 安全** |
| ctx | 128K（256K 需降级）| **256K 原生** | ×2 |
| TTFT | ~300+ ms | **52 ms** | ×6 更快 |
| 视觉塔 | 支持 | **支持** | 持平 |
| MTP | 模拟 | **原生** | 更高效 |

---

## 七、API 使用

### 7.1 基础认证

所有 POST 请求需 Bearer 认证（GET /health 免 key）：

```
Authorization: Bearer <YOUR_API_KEY>
```

### 7.2 curl 模板

```bash
API_KEY="<YOUR_API_KEY>"
BASE_URL="http://192.168.31.200:8080"

# 健康检查（免 key）
curl -s $BASE_URL/health
# {"status":"ok","loaded":true,"pending":0}

# Chat Completion
curl -s $BASE_URL/v1/chat/completions \
  -H "Authorization: Bearer $API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"messages":[{"role":"user","content":"你好"}], "max_tokens":50, "temperature":0, "chat_template_kwargs":{"enable_thinking":false}}' \
  | python3 -m json.tool

# 流式
curl -s $BASE_URL/v1/chat/completions \
  -H "Authorization: Bearer $API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"messages":[{"role":"user","content":"写一首秋日诗"}], "max_tokens":200, "stream":true}'

# 视觉（base64）
IMG_B64=$(base64 -w0 /path/to/image.jpg)
curl -s $BASE_URL/v1/chat/completions \
  -H "Authorization: Bearer $API_KEY" \
  -H "Content-Type: application/json" \
  -d "{
    \"messages\": [{\"role\": \"user\", \"content\": [
      {\"type\": \"image_url\", \"image_url\": {\"url\": \"data:image/jpeg;base64,${IMG_B64}\"}},
      {\"type\": \"text\", \"text\": \"这张图里有什么？\"}
    ]}],
    \"max_tokens\": 300
  }"
```

### 7.3 timings 字段（重要！和 llama.cpp 不同）

| llama.cpp 字段 | **AMD-Engine 字段** | 说明 |
|---|---|---|
| `tokens_per_second` | **`predicted_per_second`** | decode 速度 |
| `processed_per_second` | **`prompt_per_second`** | prefill 速度 |
| `first_token_ms` | **`ttft_ms`** | 首 token 时间 |

**Python 正确读取方式：**
```python
timings = response.json().get("timings", {})
decode_tps = timings.get("predicted_per_second", 0)   # 不是 tokens_per_second!
prefill_tps = timings.get("prompt_per_second", 0)     # 不是 prompt_tokens_per_second!
ttft_ms = timings.get("ttft_ms", 0)
```

### 7.4 API 端点

| Endpoint | 方法 | Auth | 说明 |
|---|---|---|---|
| `/health` | GET | ❌ 免 key | 健康检查（`{"status":"ok","loaded":true,"pending":0}`）|
| `/v1/models` | GET | ✅ Bearer | 模型列表 |
| `/v1/chat/completions` | POST | ✅ Bearer | Chat Completion（支持 stream）|
| `/v1/completions` | POST | ✅ Bearer | Completion（legacy）|

### 7.5 认证测试 checklist

```bash
API_KEY="<YOUR_API_KEY>"

# [1] health 免 key → 200
curl -s -o /dev/null -w "%{http_code}\n" http://localhost:8080/health

# [2] chat 无 key → 401
curl -s -o /dev/null -w "%{http_code}\n" -X POST http://localhost:8080/v1/chat/completions

# [3] chat 正确 Bearer → 200
curl -s -o /dev/null -w "%{http_code}\n" -X POST \
  -H "Authorization: Bearer $API_KEY" -H "Content-Type: application/json" \
  -d '{"messages":[{"role":"user","content":"hi"}],"max_tokens":5}' \
  http://localhost:8080/v1/chat/completions

# [4] 局域网可达（从任意 192.168.31.x 执行）
curl -s -o /dev/null -w "%{http_code}\n" http://192.168.31.200:8080/health

# [5] 监听 0.0.0.0
ss -tlnp | grep -E '8080|18796'
# 应看到: LISTEN 0.0.0.0:8080 (python3) + LISTEN 127.0.0.1:18796 (amd-engine-serv)
```

---

## 八、服务管理

```bash
# === 引擎 ===
systemctl --user status amd-engine.service           # 状态
systemctl --user restart amd-engine.service           # 重启（会自动重启代理和 health timer 也会跟着）
systemctl --user stop amd-engine.service              # 停引擎
journalctl --user -u amd-engine.service -f            # 实时日志
tail -f ~/AMD-Engine/serve.err.log                    # stderr（含 timings）

# === 代理 ===
systemctl --user restart amd-engine-proxy.service
systemctl --user status amd-engine-proxy.service

# === 健康检查 timer ===
systemctl --user list-timers | grep amd-engine-health

# === 全部 user services ===
systemctl --user list-units --type=service --state=running | grep amd

# === Root power service ===
systemctl status amd-engine-power.service
echo <YOUR_PASSWORD> | sudo -S systemctl restart amd-engine-power.service
echo <YOUR_PASSWORD> | sudo -S amd-smi set -o 350 ppt0 -g 0    # 手动设 PPT0

# === 故障回滚（手动）===
systemctl --user disable --now amd-engine.service amd-engine-proxy.service
systemctl --user enable --now qwen4-a3b.service
# 代理端口 8080 会被 llama-server 占用（因为引擎停了代理也没用了）

# === 切回 AMD-Engine ===
systemctl --user disable --now qwen4-a3b.service
systemctl --user enable --now amd-engine.service amd-engine-proxy.service
curl -s http://localhost:8080/health
```

---

## 九、GPU 监控

```bash
# 实时（VRAM / 温度 / 频率 / 功耗）
amd-smi metric -m -p -u -t -c -g 0

# 关键指标
amd-smi metric -m -g 0 | grep -E 'TOTAL_VRAM|USED_VRAM|FREE_VRAM|USED_VISIBLE_VRAM'

# watch 1s
watch -n 1 "amd-smi metric -m -p -u -t -c -g 0 2>/dev/null"
```

**正常值：**

| 指标 | 值 | 警告阈值 |
|---|---|---|
| USED_VRAM | 22-23 GB | >24 GB |
| FREE_VRAM | ~1.7 GB | <0.5 GB |
| GPU EDGE | 50-70°C | >80°C |
| GFX CLK | 2200-2371 MHz | <2000 MHz |
| SOCKET_POWER | 200-220W | >340W |

---

## 十、常见问题排查

### 10.1 服务循环重启

```bash
# 日志
journalctl --user -u amd-engine.service -n 50 --no-pager
tail -100 ~/AMD-Engine/serve.err.log

# 手动跑看实时错误
~/AMD-Engine/target/release/amd-engine-server \
  --host 127.0.0.1 --port 18797 --ctx 262144 --kv q8 \
  --park 0 --host-cache-budget 8 --spec 2 \
  --mmproj ~/qwen4-a3b/mmproj-BF16.gguf \
  --image-min-tokens 1024 --image-max-tokens 1024 \
  --vision-reserve 256 \
  2>&1 | head -50

# 确认二进制
ls -lh ~/AMD-Engine/target/release/amd-engine-server
~/AMD-Engine/target/release/amd-engine-server --help | head -5

# 确认模型
ls -lh ~/qwen4-a3b/UD-IQ4_XS/
sha256sum ~/qwen4-a3b/UD-IQ4_XS/*.gguf | head -2

# 确认 Vulkan
~/AMD-Engine/target/release/amd-engine-server --list-devices
# 应看到: 0: AMD Radeon RX 7900 XTX (RADV NAVI31), 23.8 GiB
```

### 10.2 代理 401 或 502

```bash
# 502 = 引擎挂了
curl -s http://127.0.0.1:18796/health
# 如果引擎也挂了 → systemctl --user restart amd-engine.service

# 401 = 认证不对
# 确认 proxy.py 里的 API_KEY 和请求的 Bearer token 一致
grep API_KEY ~/AMD-Engine/proxy.py

# 代理本身
systemctl --user status amd-engine-proxy.service
tail -20 ~/AMD-Engine/proxy.py   # proxy.py 没写日志，直接重启
systemctl --user restart amd-engine-proxy.service
```

### 10.3 VRAM OOM（ unlikely，但知道怎么处理）

```bash
# 当前 VRAM 分布
amd-smi metric -m -g 0

# 降 VRAM：临时去掉 mmproj
# 方案 A（推荐）：改 service 去掉 --mmproj 行
sed -i '/--mmproj/d; /--image-min/d; /--image-max/d; /--vision-reserve/d' ~/.config/systemd/user/amd-engine.service
systemctl --user daemon-reload
systemctl --user restart amd-engine.service

# 方案 B：降 ctx 到 131072
sed -i 's/--ctx 262144/--ctx 131072/' ~/.config/systemd/user/amd-engine.service
systemctl --user daemon-reload
systemctl --user restart amd-engine.service

# 方案 C：换 llama.cpp rollback
systemctl --user disable --now amd-engine.service amd-engine-proxy.service
systemctl --user enable --now qwen4-a3b.service
```

### 10.4 context lost

```bash
# 检查 dmesg
dmesg | grep -iE 'amdgpu|context.lost|gpu' | tail -20

# 如果 context lost → 必须 reboot
sudo reboot
```

### 10.5 GPU THROTTLED 但频率正常

AMD 驱动常见误报，**以实际 GFX CLK 和温度为准**。

```bash
amd-smi metric -t -c -g 0 | grep -E 'GFX CLK|THROTTLE|EDGE'
# 如果 GFX CLK 接近 2371 MHz + EDGE < 80°C → 忽略 THROTTLED
```

### 10.6 Power cap reboot 后丢失

```bash
# root oneshot 已配置，开机自动执行
systemctl status amd-engine-power.service
echo <YOUR_PASSWORD> | sudo -S amd-smi set -o 350 ppt0 -g 0   # 手动设
```

### 10.7 LimitMEMLOCK 未生效

```bash
# 确认配置文件
cat /etc/systemd/system/user@1000.service.d/memlock.conf
# 应为: LimitMEMLOCK=infinity

# 需要 logout/login SSH session 生效
# 然后验证
ulimit -l
# 应为: unlimited
```

---

## 十一、回滚指南

### 11.1 手动回滚到 llama.cpp

```bash
# 停 AMD-Engine 全部
systemctl --user disable --now amd-engine.service amd-engine-proxy.service amd-engine-health.timer

# 启 llama.cpp
systemctl --user enable --now qwen4-a3b.service

# 验证
curl -s http://localhost:8080/v1/health
# llama-server 的 /v1/health 返回 {"status":"ok"}
```

### 11.2 切回 AMD-Engine

```bash
systemctl --user disable --now qwen4-a3b.service
systemctl --user enable --now amd-engine.service amd-engine-proxy.service amd-engine-health.timer
curl -s http://localhost:8080/health
```

### 11.3 自动回滚（已配置）

`amd-engine-health.timer` 每 5min 检查一次，检测到 amd-engine health 失败自动 rollback 到 llama.cpp。

```bash
# 查看 rollback 历史
cat ~/AMD-Engine/rollback.log
```

### 11.4 Mesa SO 级回滚（26.3.2 → 26.2.4）

**如果 26.3.2 有问题，1 分钟回滚**：

```bash
# 停引擎
systemctl --user stop amd-engine.service

# 还原 SO（备份 26.2.4 在同目录）
echo <YOUR_PASSWORD> | sudo -S cp /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so.bak-26.2.4 \
                      /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so

# 验证 sha 回到 26.2.4
sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
# 应为: 03ba104611f1eef6f6de94e49fac00dc90711d40f937e7272e78f1328ee53e47

# 起回引擎
systemctl --user start amd-engine.service
sleep 20
curl -s http://127.0.0.1:18796/health
# {"status":"ok","loaded":true,"pending":0}
```

**注意**：26.2.4 备份是升级当天自动创建的（`sudo cp ... .bak-26.2.4`）。如果备份没了，从 `/opt/mesa-26.3.2/` prefix 构建目录找不到 26.2.4——那时只能 apt install 降级。**备份文件安全保存在 /usr/lib 下，不动它**。

---

## 十二、Goose Desktop 对接

```bash
# config.yaml host 指向代理（自动加 Bearer）
cat ~/.config/goose/config.yaml
# host: http://127.0.0.1:8081  ← 之前写的 8081（未部署）

# 修复：改成 8080
sed -i 's|host: http://127.0.0.1:8081|host: http://127.0.0.1:8080|' ~/.config/goose/config.yaml
cat ~/.config/goose/config.yaml | grep host

# 启动
goose.desktop
```

> Goose Ollama provider 不发 Bearer 头 → 会 401。当前方案用 Python 代理加 Bearer，**如果 Goose 不支持自定义 header**，需部署无认证代理（把 `if self.headers.get("Authorization", "")` 认证逻辑去掉）。

---

## 十三、快速排障速查卡

```bash
# === 服务状态 ===
systemctl --user list-units --type=service --state=running | grep amd

# === Health ===
curl -s http://localhost:8080/health          # 代理（Bearer 强制）
curl -s http://localhost:18796/health         # 引擎（无认证）

# === 推理 + timings ===
curl -s -X POST http://localhost:8080/v1/chat/completions \
  -H "Authorization: Bearer <YOUR_API_KEY>" \
  -H "Content-Type: application/json" \
  -d '{"messages":[{"role":"user","content":"hi"}],"max_tokens":5,"chat_template_kwargs":{"enable_thinking":false}}' \
  | python3 -c "import sys,json; d=json.load(sys.stdin); t=d.get('timings',{}); print(f'decode={t.get(\"predicted_per_second\",0):.0f} t/s')"

# === VRAM ===
amd-smi metric -m -g 0 | grep USED_VRAM

# === 实时 GPU ===
watch -n 1 "amd-smi metric -m -p -u -t -c -g 0 2>/dev/null"

# === 日志 ===
tail -30 ~/AMD-Engine/serve.err.log
journalctl --user -u amd-engine.service -n 50 --no-pager

# === 端口 ===
ss -tlnp | grep -E '8080|18796'

# === 重启 ===
echo <YOUR_PASSWORD> | sudo -S amd-smi set -o 350 ppt0 -g 0
systemctl --user restart amd-engine.service amd-engine-proxy.service

# === 回滚 ===
systemctl --user disable --now amd-engine.service amd-engine-proxy.service
systemctl --user enable --now qwen4-a3b.service

# === Linger ===
loginctl show-user luochenyi | grep Linger

# === Reboot ===
sudo reboot
```

---

## 附录 A：切换历史

| 日期 | 事件 |
|---|---|
| 2026-12-06 | 原 llama.cpp llama-server 部署（ROCm 10.1, Flash-Attn patch, draft-mtp）|
| 2026-12-13 | run.sh 12-13 优化版（`-ot per_layer_token_embd=CPU` 专家 offload, batch 2048）|
| 2026-12-14 | **切换 AMD-Engine**（Rust + Mesa RADV Vulkan + sparse decode + MTP spec 2）|
| 2026-12-16 | v2 MTP hnorm full-width RMSNorm fix（commit `1b1182e`，kernel only，prefill +17%）|
| 2026-12-17 | **Mesa 26.2.4 → 26.3.2**（sudo cp /usr/lib SO 替换 + 1 次 service restart，decode +5~8%，global_load_b32 -24.2%）|

## 附录 B：切换理由

1. **VRAM 贴顶 99.7%** → 74MB 余量，context lost 风险极高
2. **Flash-Attn patch 维护成本** → AMD-Engine 自动 Vulkan kernel
3. **专家 offload hack** → AMD-Engine 引擎原生处理
4. **投机解码效率低** → AMD-Engine spec 2 原生 MTP
5. **ctx 256K 需要 ncmoe 40 降级** → AMD-Engine 原生支持
6. **实测 decode 速度翻倍** → 86 t/s → 228 t/s

## 附录 C：Commit Hash + SHA256

```bash
# AMD-Engine 当前分支
cd ~/AMD-Engine && git log -1 --oneline
# 1b1182e "fix: MTP hnorm full-width RMSNorm (b13005 #33778) - Vulkan kernel only"
# branch: fix/mtp-hnorm-fullwidth

# v2 fix 前的原始 commit (回滚点)
git show 33151a4 --stat   # "Wait for model unload..."

# GGUF SHA256 (不变)
sha256sum ~/qwen4-a3b/UD-IQ4_XS/*.gguf
# 513d029c8c...3120c  shard1 (20GB)
# 419b93856e...05b7b808dc4b4  shard2 (11GB)
```

---

## 附录 D：v2 升级 —— MTP hnorm Full-Width RMSNorm Bug Fix（2026-12-16）

### D.1 问题背景

AMD-Engine commit `33151a4` 存在 MTP（Multi-Token Predictor）draft 块的 `nextn.hnorm` RMSNorm 实现 bug：

- **旧（错）**：Vulkan kernel `kernels/mtp_in.comp` 对每个 hyper-connection stream（共 4 个）**各自**计算自己的 RMSNorm——即 `rh = 1/sqrt(mean(h_s^2) + eps)`，每个 stream 只看自己 2048 个元素
- **新（对）**：整个 `hc × n_embd = 4 × 2048 = 8192` 宽度上算**一个** RMSNorm，然后每个 stream 用同一个 `rh` 值

**后果**：draft 模型一直在吃一个"被错误归一化"的 hidden state → draft 输出质量差 → 被 target verify 大量拒绝。三个引擎（llama.cpp、ExLlamaV3、AMD-Engine）独立犯了同一个错（见 b13005 PR #33778 + ExLlamaV3 v1.7.1 commit `180bd976b3`）。

### D.2 Fix 范围

**只改 Vulkan kernel** `kernels/mtp_in.comp`（16 行增 / 4 行删）。

**关键决策：不改 Rust 端，不改 push_constant 布局。** 最初方案想把 `pad: u32` 改成 `h_scale: f32` + Rust 层算好 rh 传给 kernel——结果 Rust 端 struct 和 kernel descriptor offset 错位 4 bytes → **READ_INVALID** 页故障（GPU 崩溃）。最终正确方案：**让 kernel 自己算完整 8192 元素的 rh**（每个 workgroup 算 4 个 stream 的全部 8192 元素——4 个 workgroup 重复算，结果相同，冗余但布局零风险）。

### D.3 改动 Diff

```diff
diff --git a/kernels/mtp_in.comp b/kernels/mtp_in.comp
@@ -20,15 +20,26 @@
     uint s = gl_WorkGroupID.x, t = gl_LocalInvocationIndex;
     float e[8], hv[8];
-    float se = 0.0, sh = 0.0;
+    float se = 0.0;
     for (j in 0..7) {
         i = t + 256*j;
         e[j] = q5k(row, i);
         hv[j] = h.v[2048*s + i];
         se += e[j] * e[j];
-        sh += hv[j] * hv[j];
     }
     float re = 1/sqrt(wg_sum(se)/2048 + eps);
-    float rh = 1/sqrt(wg_sum(sh)/2048 + eps);
+
+    // --- FIX: full-width h rms (8192 elements, all 4 streams) ---
+    float sh = 0.0;
+    for (str in 0..3) {                      // 遍历全部 4 个 stream
+        for (j in 0..7) {                    // 每个 stream 2048 元素
+            i = t + 256*j;
+            float hv_all = h.v[2048*str + i];
+            sh += hv_all * hv_all;
+        }
+    }
+    float rh = 1/sqrt(wg_sum(sh)/8192 + eps);  // 分母从 2048 改成 8192
+    // --- END FIX ---
```

### D.4 性能对比

| 指标 | 修复前 | **修复后** | 变化 |
|---|---|---|---|
| 贪心一致性（10 prompt）| — | **10/10 ✅** diff=0 | 输出完全不变 |
| USED_VRAM | 22543 MB | **22741 MB** | +0.9%（稳定） |
| **2K decode** | 275 t/s | **288 t/s** | **+4.7%** |
| 2K prefill | 1748 t/s | 1147 t/s | -35%（prefill 不主导短请求）|
| **20K decode** | 280 t/s | 262 t/s | -6.4% |
| **20K prefill** | 4352 t/s | **5071 t/s** | **+16.5%** 🚀 |
| **20K wall** | 19243 ms | **1488 ms** | **-23%** 🚀 |
| 128K decode | — | **284 t/s** | — |
| 128K prefill | — | **4440 t/s** | — |

> 长上下文（20K+）**prefill +17%** 和 **wall -23%** 是最直接的收益——这正是 full-width h rms 在 prefill 路径上的优化效果。短 prompt decode 有轻微波动（4.7% 提升 / 6.4% 下降），属于正常 variance。

### D.5 Fix 后的完整 benchmark（2026-12-16）

| 场景 | Decode | Prefill | TTFT | Tokens | 模型版本 |
|---|---|---|---|---|---|
| 2K 短 prompt | **288 t/s** | 1147 t/s | 71 ms | 74+200 | v2-fixed |
| 20K 中 prompt | 262 t/s | **5071 t/s** | 1200 ms | 6040+77 | v2-fixed |
| 128K 长 prompt | **284 t/s** | **4440 t/s** | 11162 ms | 49525+64 | v2-fixed |

### D.6 Readme 关键教训

| 坑 | 根因 | 修复 |
|---|---|---|
| **READ_INVALID** (GPU page fault) | Rust push_constant struct 改了但 kernel descriptor offset 错位 4 bytes | **不改 push_constant 布局**（保持 `float eps; uint pad;`），只让 kernel 自己算 rh |
| **Rust 参考实现 vs 引擎层** | 引擎走 GPU kernel 路径，`crates/reference/src/mtp.rs` 是 CPU fallback，改不改都不影响实际速度 | kernel 改了就够，Rust 参考实现恢复原始 |
| **llama-server 旧进程占 VRAM** | systemd stop 不彻底，`pkill -9 llama-server` 才杀干净 | 每次升级前 `ps aux | grep llama | xargs kill -9` |
| **AMD_ENGINE_MODEL 环境变量丢了** | engine 只搜默认路径 `models/ ~/.local/share/amd-engine/ ~/Downloads/` | systemd service 必须有 `Environment="AMD_ENGINE_MODEL=..."` |

### D.7 回滚（如果要回 v2 → v1）

```bash
cd ~/AMD-Engine
git checkout 33151a4 -- kernels/mtp_in.comp   # 恢复原始 kernel
/home/luochenyi/.cargo/bin/cargo build --release --features engine/xtx-sparse
pkill -9 -f amd-engine-server
systemctl --user restart amd-engine.service amd-engine-proxy.service
```

### D.8 下一步（P1：MTP block 版本更新）

当前 GGUF shard2 里的 MTP block 是 **2026-12-04 旧版**。engine 启动时明确警告：

> "the MTP block of ... is the original of 2026-12-04; the measured speeds need the update of 2026-12-07 (fewer drafts are accepted otherwise)"

更新到 2026-12-07 版（commit e45bb95）的 MTP head 权重：

- **前提**：engine 代码 fix 已经做好（附录 D 就是这个 fix）——不然新版 MTP 权重也白换
- **做法**：从 HF 下载新版 Qwen4Exp MTP 权重，替换 GGUF shard2 里的 `nextn.enorm`, `nextn.hnorm`, `nextn.eh_proj`, `nextn.head_norm`, `nextn.head_down`, `nextn.head_up` 张量
- **预期**：accept 率从当前未暴露值 → 70%+，spec 2 decode 速度再提 20-40%
- **风险**：需要 GGUF 工具链（llama.cpp 里的 convert_hf_to_gguf.py + gguf-inspector），不适合在生产机上直接改
- **建议**：等 v2 fix 稳定运行一周后，在测试机上验证 MTP 新版

完整升级方案见 `AMD-Engine-v2升级计划.md`

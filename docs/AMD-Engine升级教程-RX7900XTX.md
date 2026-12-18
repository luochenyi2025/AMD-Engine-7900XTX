# 从 llama.cpp 到 AMD-Engine：RX 7900 XTX 推理引擎升级实战教程

> **适用场景**：AMD RDNA3 GPU（RX 7900 XTX / 7900 XT / 7800 XT）+ 本地 GGUF 模型 + Mesa RADV Vulkan
> **目标**：decode 速度翻倍、VRAM 从贴顶 99.7% 解放到 93%、ctx 从 128K 原生扩展到 256K
> **主机**：Ubuntu 26 / kernel 7.0 / RX 7900 XTX 24GB / i7-6700K / 32GB DDR4
> **版本演进**：v1 切换 AMD-Engine（2026-12-14）→ v2 MTP hnorm 修复（2026-12-16，commit `1b1182e`）→ v3 Mesa 26.3.2（2026-12-17，decode +5~8%）
> **解码方式**：生产开启 **MTP speculative decoding `--spec 2`**（非普通自回归），下文速度均含投机增益；draft accept 接受率：copy 78% / long 19.5K 85% / 满 262K 83.5%
> **Mesa 说明**：apt 包版本 26.2.4，运行时 `libvulkan_radeon.so` 已手动替换为 26.3.2（`.bak-26.2.4` 备份在位，可回滚）
> **最新实测**（2026-12-17，Mesa 26.3.2）：copy prompt decode 329.7 t/s / prefill 5528.8 t/s；long prompt decode 338.5 t/s / prefill 5356.9 t/s；满上下文 262144（261632 prompt + 512 output）decode 279.0 t/s / prefill 4403.1 t/s
> **上下文限制**：`prompt_n < ctx`，最大可用 prompt = 262143，prompt = 262144 返回 400 `exceed_context_size_error`

---

## 目录

1. [问题背景：llama.cpp 的瓶颈](#1-问题背景llama.cpp-的瓶颈)
2. [方案选型：为什么是 AMD-Engine](#2-方案选型为什么是-amd-engine)
3. [环境审计：确认 Vulkan 能力](#3-环境审计确认-vulkan-能力)
4. [GGUF 验证：双分片模型检查](#4-gguf-验证双分片模型检查)
5. [依赖安装与编译](#5-依赖安装与编译)
6. [加载测试：第一次跑起来](#6-加载测试第一次跑起来)
7. [四场景 Benchmark](#7-四场景-benchmark)
8. [正式切换：systemd 全套部署](#8-正式切换systemd-全套部署)
9. [视觉塔开启](#9-视觉塔开启)
10. [API 字段差异（重要！）](#10-api-字段差异重要)
11. [回滚方案](#11-回滚方案)
12. [踩坑记录](#12-踩坑记录)
13. [性能对比总结](#13-性能对比总结)
14. [附录 A：关键路径速查](#附录-a关键路径速查)
15. [附录 B：AMD-Engine Commit + SHA256](#附录-bamd-engine-commit--sha256)
16. [附录 C：快速排障速查卡](#附录-c快速排障速查卡)
17. [附录 D：v2 升级专题 —— MTP hnorm Full-Width RMSNorm Bug Fix](#附录-dv2-升级专题--mtp-hnorm-full-width-rmsnorm-bug-fix2026-12-16)
18. [附录 E：Mesa 26.2.4 → 26.3.2 升级专题](#附录-emesa-2624--2632-升级专题2026-12-17)

---

## 1. 问题背景：llama.cpp 的瓶颈

### 我们的配置

- **模型**：Qwen4-35B-A3B-UD-IQ4_XS（MoE，35B 总参数 / 3B 激活）
- **引擎**：llama.cpp v1.1.1-dev（ROCm 10.1 + HIP 后端）
- **Profile**：fast（ctx 128K, ngl 99, MTP draft-mtp, mmproj-BF16 视觉塔）

### 痛点

| 问题 | 具体表现 |
|---|---|
| **VRAM 贴顶 99.7%** | USED_VRAM 24486 / 24560 MB，只剩 **74 MB**！开大 `image-max-tokens` 或长请求就 context lost |
| **Flash-Attn 手动 patch** | CMakeLists.txt 要手动追加 `q8_0-q4_1` 非对称 KV 组合才能让 flash-attn 生效，每次 llama.cpp 升级都要重 patch |
| **专家 CPU offload hack** | `-ot per_layer_token_embd=CPU` 是一个规避 VRAM 不足的权宜之计，效率低 |
| **MTP 效率低** | llama.cpp 用模拟方式跑 MTP，draft acceptance 只有 60-69% |
| **ctx 256K 需 ncmoe 40 降级** | 要把前 40 层专家留 GPU、1 层卸 CPU + 14GB cache，decode 从 86 t/s 掉到 52 t/s |
| **投机解码参数复杂** | `--spec-type draft-mtp --spec-draft-n-max 2` 一堆参数，引擎不原生优化 |

### 硬瓶颈声明

**RX 7900 XTX 24GB VRAM 上，ngl 99 + ctx 256K + MTP draft-mtp + mmproj 在 llama.cpp 里物理不可行。** MTP 的固定 compute buffer ~968MB 加上权重+KV+其他 buffer 后 23.5 + 0.968 = 24.47GB > 24.56GB 上限。

---

## 2. 方案选型：为什么是 AMD-Engine

### 备选方案对比

| 方案 | 后端 | sparse kernel | 原生 MTP | 难度 | 预估 decode |
|---|---|---|---|---|---|
| **AMD-Engine** | Rust + Mesa RADV Vulkan | ✅ 自研 xtx-sparse | ✅ spec 2 原生 | 中（Rust 编译） | 200+ t/s |
| llama.cpp（现有）| C++ + HIP/ROCm | ❌ 无 | ❌ 模拟 | 已部署 | 86 t/s |
| Avalon（victoralcazardev）| C++ + Vulkan | ❌ 无 | ❌ 无 | 低（Go 语言）| 无 sparse |
| 升级 GPU（7950 XTX 32GB）| — | — | — | 高（硬件成本）| 同 llama.cpp |

### 选 AMD-Engine 的核心理由

1. **xtx-sparse feature**：专为 RDNA3 sparse matrix 优化的自定义 Vulkan shader，这是 decode 速度翻倍的关键
2. **MTP spec 2 原生支持**：不需要模拟，draft accept 率预期 70%+（我们实测 47-54%，因为 MTP block 版本旧）
3. **VRAM 自动优化**：引擎自动选择 KV 格式、自动 park 策略、自动 host-cache 预算，不用手动调一堆参数
4. **Rust 内存安全**：长期运行稳定性比 C++ 更好
5. **已验证支持 cooperative matrix**：Mesa RADV 26.2.0 含 `VK_KHR_cooperative_matrix` revision 2（vulkaninfo 确认）

### 不选 Avalon 的理由

Avalon 是轻量级 Go 语言推理引擎，没有 sparse kernel 优化，对 MoE 大模型的 VRAM 管理能力不如 AMD-Engine。

---

## 3. 环境审计：确认 Vulkan 能力

### 3.1 Mesa RADV 版本

```bash
# Ubuntu 26 apt 自带 Mesa；2026-12-17 已从 26.2.4 升级到 26.3.2
# 升级方式：prefix 自编译 /opt/mesa-26.3.2 + sudo cp /usr/lib SO 直接替换

dpkg -l mesa-vulkan-drivers | tail -1
# ii  mesa-vulkan-drivers  26.2.4-...  （apt 包版本号）
sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
# 7da1ab7a...  ← 26.3.2（2026-12-17 替换）
# 03ba1046...  ← 26.2.4（.bak-26.2.4 备份）

# 确认 cooperative matrix（sparse kernel 的基础）
vulkaninfo --json | python3 -c "
import sys, json
d = json.load(sys.stdin)
for e in d.get('extensions', []):
    if 'cooperative_matrix' in e.get('name', ''):
        print(f\"  ✅ {e['name']} rev {e.get('specVersion', '?')}\")
"
# ✅ VK_KHR_cooperative_matrix rev 2
```

> **2026-12-17 升级记录**：从 26.2.4 → 26.3.2 后 decode +5~8%（copy prompt A/B/A bench，spread 0.09% 确认非噪声），ISA 级证据 `global_load_b32` 1950→1478（-24.2%），对应 Georg Lehmann `aco/isel load_buffer_amd access flags fix`。详见**附录 E**。

### 3.2 Vulkan 设备清单

```bash
# 确认 AMD-Engine 能识别 GPU
~/AMD-Engine/target/release/amd-engine-server --list-devices
# 0: AMD Radeon RX 7900 XTX (RADV NAVI31), 23.8 GiB  ← 主设备
# 1: llvmpipe (LLVM 21.1.8, 256 bits), 30.3 GiB     ← CPU 软渲染，忽略
```

### 3.3 RAM 检查

```bash
free -h
# Mem:  32Gi total / ~30Gi available（i7-6700K + 32GB DDR4）
# 关键：PLE engram (10.73GB IQ4_NL) 要驻留 host RAM
```

### 3.4 Rollback 可达性检查

**切之前一定要确保能回退**：

```bash
# 确认旧服务文件还在
ls -la ~/.config/systemd/user/qwen4-a3b.service
ls -la ~/llama.cpp/build-hip/bin/llama-server

# 确认 mmproj 文件存在（两边共用）
ls -lh ~/qwen4-a3b/mmproj-BF16.gguf   # 861MB
```

---

## 4. GGUF 验证：双分片模型检查

Qwen4-35B-A3B 是 MoE 架构，GGUF 有两个 shard：

| 文件 | 大小 | 内容 |
|---|---|---|
| shard1 | 20GB | 权重 + **PLE metadata**（`qwen4exp.ple.*`）|
| shard2 | 11GB | 权重 + `per_layer_token_embd.weight` + **MTP/MoE 张量** |

### 4.1 strings grep 验证

```bash
# shard1 有 PLE metadata
strings Qwen4-...-00001-of-00002.gguf | grep -c "qwen4exp.ple"
# > 0（有）

# shard2 有 per_layer_token_embd 和 MTP
strings Qwen4-...-00002-of-00002.gguf | grep "per_layer_token_embd"
strings Qwen4-...-00002-of-00002.gguf | grep -i mtp
```

### 4.2 SHA256 存底

```bash
# 切换前先存 hash，万一模型损坏能发现
sha256sum ~/qwen4-a3b/UD-IQ4_XS/*.gguf | tee ~/AMD-Engine-backup/sha256.txt
# 513d029c8c...3120c  shard1 (20GB)
# 419b93856e...05b7b  shard2 (11GB)
```

---

## 5. 依赖安装与编译

### 5.1 Rust 工具链

```bash
# 用 rustup 官方安装（清华 mirror 路径变了就用官方）
export https_proxy=http://192.168.31.7:7897
export http_proxy=http://192.168.31.7:7897
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y

source ~/.cargo/env
rustc --version   # rustc 1.99.1
cargo --version   # cargo 1.99.1
```

### 5.2 glslang

```bash
# apt 装就行（setup.md 说要 ≥16.6，差 0.4 实测 build 成功）
sudo apt install -y glslang-tools
glslangValidator --version   # 16.2.0
```

### 5.3 LimitMEMLOCK（重要！）

```bash
# 全局配置，让 user service 的 mlock 能拿到 unlimited
echo <YOUR_PASSWORD> | sudo -S mkdir -p /etc/systemd/system/user@1000.service.d
echo <YOUR_PASSWORD> | sudo -S bash -c 'cat > /etc/systemd/system/user@1000.service.d/memlock.conf << EOF
[Service]
LimitMEMLOCK=infinity
EOF'

# ⚠️ 注意：需要 logout/login SSH session 生效！
# 验证（重登后）:
ulimit -l   # 应为 unlimited
```

### 5.4 Clone + Build

> **2026-12-19 更新**：上游仓库已迁移改名为 **Maggus407/Crimson**（旧地址 `AMD-Engine/AMD-Engine` 已不可用）。
> 注意：我们生产用的 `1b1182e`（MTP hnorm 修复）**不在** Crimson master 中，如需该修复请应用 `server/patches/v2-mtp-hnorm-fix-code.patch`。

```bash
cd ~
git clone https://github.com/Maggus407/Crimson.git
cd Crimson
git log -1 --oneline
# 本生产环境历史基线：1b1182e "fix: MTP hnorm full-width RMSNorm (b13005 #33778) - Vulkan kernel only"（旧仓库分支，未在 Crimson master）
# v1 原始部署基线：33151a4 "Wait for model unload..."（回滚点，见附录 D）

# Release build + xtx-sparse feature（RDNA3 sparse kernel）
time cargo build --release --features engine/xtx-sparse
# real 42.84s (base) + 9.98s (sparse feature) = ~53s

# 产物
ls -lh target/release/amd-engine-server   # 62MB
ls -lh target/release/amd-engine          # 21MB
```

---

## 6. 加载测试：第一次跑起来

### 6.1 启动（手动，不要 systemd）

```bash
# 当前生产配置（与 systemd 服务一致：256K ctx + 视觉塔 + preload）
~/AMD-Engine/target/release/amd-engine-server \
  --model /home/luochenyi/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf \
  --host 127.0.0.1 --port 18796 \
  --ctx 262144 --kv q8 \
  --park 0 --host-cache-budget 8 \
  --spec 2 \
  --mmproj /home/luochenyi/qwen4-a3b/mmproj-BF16.gguf \
  --image-min-tokens 1024 --image-max-tokens 1024 \
  --vision-reserve 256 \
  --preload

# 首次验证可先用最小配置（不含 mmproj、ctx 131072），确认能跑起来再切生产配置
```

### 6.2 验证启动

```bash
# health（等待 3-10s）
curl -s http://127.0.0.1:18796/health
# {"status":"ok","loaded":true,"pending":0}

# 第一次请求（触发模型加载）
curl -s -X POST http://127.0.0.1:18796/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"messages":[{"role":"user","content":"你好"}],"max_tokens":10,"temperature":0,"stream":false,"chat_template_kwargs":{"enable_thinking":false}}'
# 第一次会慢（模型加载），之后就快了
```

### 6.3 VRAM 检查

```bash
amd-smi metric -m -g 0 | grep USED_VRAM
# 生产配置（256K ctx + mmproj + preload）：
# USED_VRAM: 22738 MB
# TOTAL_VRAM: 24560 MB
# FREE_VRAM: 1822 MB    ← 仍有 ~1.8GB 安全余量
```

### 6.4 第一次推理速度

```bash
# 连续发 5 次取稳定值
for i in 1 2 3 4 5; do
  curl -s -X POST http://127.0.0.1:18796/v1/chat/completions \
    -H "Content-Type: application/json" \
    -d '{"messages":[{"role":"user","content":"ping"}],"max_tokens":20,"temperature":0,"stream":false,"chat_template_kwargs":{"enable_thinking":false}}' \
    | python3 -c "import sys,json; d=json.load(sys.stdin); t=d.get('timings',{}); print(f'  [{i}] decode={t.get(\"predicted_per_second\",0):.0f} t/s')"
done
# 预期：稳定在 280-340 t/s 区间（Mesa 26.3.2 + v2 MTP fix）
```

---

## 7. 四场景 Benchmark

### 7.1 Benchmark 启动参数

```bash
~/AMD-Engine/target/release/amd-engine-server \
  --host 127.0.0.1 --port 18796 \
  --ctx 262144 --kv q8 \
  --park 0 --host-cache-budget 8 \
  --spec 2
```

### 7.2 四场景结果（v1 首次部署基线，2026-12-14）

| 场景 | Prompt Tokens | Prefill | Decode | TTFT | Draft Accept |
|---|---|---|---|---|---|
| 2K 短 | ~100 | 510 t/s | **178 t/s** | 272 ms | 54% |
| 20K 中 | ~7000 | **4816 t/s** | **227 t/s** | 534 ms | 47% |
| 128K 长 | ~45000 | **5083 t/s** | **245 t/s** | 2759 ms | 48% |
| 256K 长 | ~90000 | **5099 t/s** | **270 t/s** | 3481 ms | 53% |

> 上表是 v1 首次部署时的历史基线。v2（MTP hnorm 修复）和 v3（Mesa 26.3.2）之后已有明显提升，最新数据见 7.2.1 与 7.5。

### 7.2.1 最新实测（2026-12-17，v2 + Mesa 26.3.2，生产 18796）

bench 参数：`--no-warmup`，`n=256`，3 seeds，`ctx=262144, kv=q8, spec=2`。

| 场景 | Prompt Tokens | Prefill median | Decode median | TTFT median | Draft Accept |
|---|---|---|---|---|---|
| copy | 1307 | **5528.81 t/s**（0.2364s） | **329.71 t/s**（0.7764s） | 244.7 ms | 148/189 ≈ 78% |
| long | 19505 | **5356.86 t/s**（3.6411s） | **338.46 t/s**（0.7564s） | 3648.9 ms | 156/184 ≈ 85% |
| 满上下文 | 261632 | **4403.1 t/s**（59.43s） | **279.0 t/s**（512 output） | 59432.2 ms | 309/370 ≈ 83.5% |

**Mesa 26.3.2 A/B（copy prompt，AHEAD=0）**：decode 302.8 → 318.9 t/s（**+5.3%**），prefill 5220 → 5463 t/s（**+4.6%**）；**AHEAD=4 组（同为 Mesa 版本对比，非 AHEAD 消融）**：decode 302.4 → 326.9 t/s（**+8.1%**）。ISA 证据：`global_load_b32` 1950 → 1478（**-24.2%**）。详见附录 E。

> **实验口径说明（2026-12-19 增补）**：上表 AHEAD=0/AHEAD=4 两行是 **Mesa 26.2.4 vs 26.3.2 的对比**（各自固定 AHEAD 值），不是 AHEAD=0 vs 4 的消融实验。AHEAD 消融（Mesa 26.2.4 固定、AHEAD 0→4→0、5 seeds）结论为 decode **−1.7%**，生产保持 AHEAD=0。统一实验登记表见 `docs/BENCHMARKS.md` §5（EXP-001～004）。

### 7.3 验收门槛 vs 实测

v4 文档设定的门槛：decode ≥ 200 / 200 / 180 / 150

| 场景 | 门槛 | 最新实测（2026-12-17） | 通过？ | 说明 |
|---|---|---|---|---|
| 2K 短（copy 1307） | 200 | 329.7 t/s | ✅ | 超标 +65% |
| 20K 中（long 19505） | 200 | 338.5 t/s | ✅ | 超标 +69% |
| 128K 长 | 180 | ~280-340 t/s（参照 19.5K→256K 区间） | ✅ | 超标 |
| 满上下文 262144 | 150 | **279.0 t/s** | ✅ | 超标 +86%，无 OOM/hang |

### 7.4 满上下文 262144 实测（2026-12-17）

构造方式：`long250k.txt`（249,978 rendered tokens）+ `" the" * k`，用 `amd-engine render` 精确校验渲染 token 数。

| 测试 | Prompt | 输出 | Prefill | Decode | TTFT | 总耗时 | 结果 |
|---|---|---|---|---|---|---|---|
| 精确 262144 | 262144 | — | — | — | — | — | HTTP 400 `exceed_context_size_error`（引擎要求 `prompt_n < ctx`）|
| 满填充 | 262143 | 1 | 4453.1 t/s | 117.9 t/s（单 token） | 58876.3 ms | 58.95 s | 正常完成 |
| 满上下文解码 | 261632 | 512 | **4403.1 t/s** | **279.0 t/s** | 59432.2 ms | 61.33 s | 正常完成 |

**细节**：Draft accept 309/370（83.5%），round median 9.09 ms，cached 0.0；测试前后 health 均为 `ok/loaded=true`，VRAM 稳定在 USED 22738 MB / FREE 1822 MB，无 OOM / hang / 崩溃。

**结论**：最大可用 prompt 为 262143 token；262144 满上下文（261632 prompt + 512 output）可稳定跑通；与 19.5K 上下文相比 Prefill 下降 17.8%、Decode 下降 17.6%，仍保持约 279 t/s decode。

### 7.5 256K argv too long 问题

```bash
# ❌ 这种写法会炸
python3 -c "print('A'*256000)" | xargs curl ...  # bash argv 长度限制 ~2MB

# ✅ 正确做法：写文件 + --data @file
python3 -c "import json; json.dump({...}, open('/tmp/req256k.json','w'))"
curl --data @/tmp/req256k.json http://127.0.0.1:18796/v1/chat/completions
```

---

## 8. 正式切换：systemd 全套部署

### 8.1 架构设计

```
局域网客户端 (0.0.0.0:8080, Bearer auth)
       │
       ▼
┌─────────────────────────────────────────┐
│ amd-engine-proxy.service (Python)      │  ← Bearer 认证
│ 0.0.0.0:8080 → 127.0.0.1:18796          │     引擎不对外暴露
└─────────────────────────────────────────┘
       │  127.0.0.1（内部无认证）
       ▼
┌─────────────────────────────────────────┐
│ amd-engine.service (Rust)               │
│ ctx 256K, kv q8, spec 2, mmproj BF16    │
└─────────────────────────────────────────┘

后台守护：
  amd-engine-power.service (root)  → PPT0 350W
  amd-engine-health.timer (user)   → 每 5min + 自动回滚
```

### 8.2 Root Power Service

```ini
# /etc/systemd/system/amd-engine-power.service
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

```bash
echo <YOUR_PASSWORD> | sudo -S systemctl enable --now amd-engine-power.service
```

### 8.3 User Engine Service

```ini
# ~/.config/systemd/user/amd-engine.service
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
  --vision-reserve 256 \
  --preload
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

> 当前生产 service 即上述完整配置（含 mmproj 与 `--preload`）；若先按最小配置部署，再按第 9 节追加视觉参数。

### 8.4 Python 反向代理

```python
# ~/AMD-Engine/proxy.py
#!/usr/bin/env python3
import http.server, urllib.request

API_KEY = "<YOUR_API_KEY>"
UPSTREAM = "http://127.0.0.1:18796"

class Proxy(http.server.BaseHTTPRequestHandler):
    log_message = lambda self, *a, **kw: None  # 静默
    def _forward(self, data=None):
        try:
            req = urllib.request.Request(UPSTREAM + self.path, data=data, method=self.command)
            if data:
                req.add_header("Content-Type", "application/json")
            with urllib.request.urlopen(req, timeout=600) as resp:
                body = resp.read()
                self.send_response(resp.status)
                self.send_header("Content-Type", resp.headers.get("Content-Type", "application/json"))
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
        except urllib.error.HTTPError as e:
            body = e.read()
            self.send_response(e.code)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except Exception as e:
            self.send_response(502)
            err = f"proxy error: {e}".encode()
            self.send_header("Content-Length", str(len(err)))
            self.end_headers()
            self.wfile.write(err)

    def do_POST(self):
        # POST 强制 Bearer 认证
        if self.headers.get("Authorization", "") != f"Bearer {API_KEY}":
            self.send_response(401)
            self.send_header("Content-Length", "12")
            self.end_headers()
            self.wfile.write(b"unauthorized")
            return
        length = int(self.headers.get("Content-Length", 0))
        data = self.rfile.read(length) if length else None
        self._forward(data)

    def do_GET(self):
        # GET /health 免 key（和 llama.cpp 行为一致）
        self._forward()

http.server.HTTPServer(("0.0.0.0", 8080), Proxy).serve_forever()
```

```bash
chmod +x ~/AMD-Engine/proxy.py
```

### 8.5 代理 Systemd Service

```ini
# ~/.config/systemd/user/amd-engine-proxy.service
[Unit]
Description=AMD-Engine Bearer auth proxy (0.0.0.0:8080 → 127.0.0.1:18796)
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

### 8.6 健康检查 + 自动回滚

```bash
# ~/AMD-Engine/health-check.sh
#!/bin/bash
# 检查引擎 health，失败则自动 rollback 到 llama.cpp
if ! curl -s -o /dev/null --max-time 5 http://127.0.0.1:18796/health; then
  echo "$(date): AMD-Engine health FAILED → rolling back to llama.cpp" \
    >> /home/luochenyi/AMD-Engine/rollback.log
  systemctl --user stop amd-engine.service 2>/dev/null
  systemctl --user start qwen4-a3b.service 2>/dev/null
fi
```

```ini
# ~/.config/systemd/user/amd-engine-health.timer
[Unit]
Description=Run health check every 5 minutes
[Timer]
OnBootSec=2min
OnUnitActiveSec=5min
[Install]
WantedBy=timers.target
```

### 8.7 Linger（开机自启关键）

```bash
# 用户未登录时 user service 也能启动
sudo loginctl enable-linger luochenyi
loginctl show-user luochenyi | grep Linger   # Linger=yes
```

### 8.8 一键启用

```bash
# 停手动跑的
pkill -f amd-engine-server 2>/dev/null

# 停旧 llama.cpp
systemctl --user stop qwen4-a3b.service 2>/dev/null || true
systemctl --user disable qwen4-a3b.service 2>/dev/null || true

# 启新服务
systemctl --user daemon-reload
systemctl --user enable --now amd-engine.service
systemctl --user enable --now amd-engine-proxy.service
systemctl --user enable --now amd-engine-health.timer

# 验证
sleep 15
curl -s http://127.0.0.1:8080/health        # Bearer 代理 health
curl -s http://127.0.0.1:18796/health       # 引擎 health
ss -tlnp | grep -E '8080|18796'             # 端口监听
systemctl --user list-units --type=service --state=running | grep amd
```

---

## 9. 视觉塔开启

### 9.1 AMD-Engine 视觉参数

| 参数 | 默认值 | 说明 |
|---|---|---|
| `--mmproj FILE` | 无 | 视觉塔 GGUF 文件 |
| `--image-min-tokens N` | 1024 | 消除 grounding 警告 |
| `--image-max-tokens N` | 1024 | 图片 resize 目标 |
| `--vision-reserve MIB` | 256 | VRAM 余量 |

### 9.2 启用（修改 service 重启）

```ini
# 若 8.3 已含完整配置则无需追加；最小配置时在 ExecStart 追加：
ExecStart=... \
  --spec 2 \
  --mmproj /home/luochenyi/qwen4-a3b/mmproj-BF16.gguf \
  --image-min-tokens 1024 --image-max-tokens 1024 \
  --vision-reserve 256 \
  --preload
```

```bash
systemctl --user daemon-reload
systemctl --user restart amd-engine.service
sleep 15
amd-smi metric -m -g 0 | grep USED_VRAM
# USED_VRAM: 22831 MB   ← 比之前多 ~861MB（mmproj 权重）
```

### 9.3 视觉验证

```python
from PIL import Image, ImageDraw
import base64, json, urllib.request

# 画一张红色圆形测试图
img = Image.new('RGB', (120, 120), 'white')
d = ImageDraw.Draw(img)
d.ellipse([20, 20, 100, 100], fill='red')
img.save('/tmp/red_circle.png')

# 转 base64
with open('/tmp/red_circle.png', 'rb') as f:
    b64 = base64.b64encode(f.read()).decode()

# 请求
payload = {
    "messages": [{"role": "user", "content": [
        {"type": "text", "text": "这张图片里有什么？描述颜色和形状。"},
        {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{b64}"}}
    ]}],
    "max_tokens": 100, "temperature": 0, "chat_template_kwargs": {"enable_thinking": False}
}
data = json.dumps(payload).encode()
req = urllib.request.Request(
    "http://127.0.0.1:8080/v1/chat/completions", data=data,
    headers={"Authorization": "Bearer <YOUR_API_KEY>",
             "Content-Type": "application/json"})
resp = urllib.request.urlopen(req, timeout=60).read()
print(json.loads(resp)["choices"][0]["message"]["content"])
# 预期：识别出"红色"和"圆形" ✅
```

---

## 10. API 字段差异（重要！）

AMD-Engine 的 timings 字段名和 llama.cpp **不同**：

| llama.cpp | **AMD-Engine** | 说明 |
|---|---|---|
| `tokens_per_second` | **`predicted_per_second`** | decode 速度 |
| `processed_per_second` | **`prompt_per_second`** | prefill 速度 |
| `first_token_ms` | **`ttft_ms`** | 首 token 时间 |

### Python 正确读取方式

```python
# ❌ 错误（会读到 0）
decode = timings.get("tokens_per_second", 0)

# ✅ 正确
decode = timings.get("predicted_per_second", 0)
prefill = timings.get("prompt_per_second", 0)
ttft = timings.get("ttft_ms", 0)
```

---

## 11. 回滚方案

### 11.1 手动回滚

```bash
# 停 AMD-Engine 全套
systemctl --user disable --now amd-engine.service amd-engine-proxy.service amd-engine-health.timer

# 启 llama.cpp
systemctl --user enable --now qwen4-a3b.service

# 验证
curl -s http://localhost:8080/v1/health    # llama-server 自有 health
```

### 11.2 切回 AMD-Engine

```bash
systemctl --user disable --now qwen4-a3b.service
systemctl --user enable --now amd-engine.service amd-engine-proxy.service amd-engine-health.timer
curl -s http://localhost:8080/health
```

### 11.3 自动回滚（已配置）

`amd-engine-health.timer` 每 5min 检查引擎 health，失败自动 rollback：

```bash
cat ~/AMD-Engine/rollback.log   # 查看历史
```

### 11.4 Mesa SO 级回滚（26.3.2 → 26.2.4）

```bash
systemctl --user stop amd-engine.service
echo <YOUR_PASSWORD> | sudo -S cp /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so.bak-26.2.4 \
                      /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
# 03ba104611f1eef6f6de94e49fac00dc90711d40f937e7272e78f1328ee53e47
systemctl --user start amd-engine.service
```

详见附录 E.8 与运维手册 §11.4。

---

## 12. 踩坑记录

### 坑 1：PowerShell 吞 bash 变量

```powershell
# ❌ PowerShell 会展开 $() 和 $PATH 等
& plink.exe bash -c 'echo $(id -u)'   # $() 被 PowerShell 展开为空

# ✅ 用 heredoc 传完整 bash 脚本
Get-Content script.sh | & plink.exe bash -s
```

### 坑 2：PowerShell 引号冲突

```powershell
# ❌ JSON 里的 \" 在 PowerShell 里解析失败
& plink.exe python3 -c "print(json.dumps({'a':1}))"

# ✅ 写 Python 文件再 plink stdin
Get-Content test.py | & plink.exe python3 -s
```

### 坑 3：plink stdin 传脚本的 `$'\r': command not found`

Windows 编辑的 .sh 文件 CRLF 换行，bash 不认识：

```powershell
# ✅ Get-Content 默认输出无 BOM 的 CRLF，但 bash 直接 stdin 能处理
# 偶尔还是会炸，用 dos2unix 或 python 转一下
python3 -c "s=open('script.sh','rb').read().replace(b'\r\n',b'\n'); open('/dev/stdout','wb').write(s)" | plink.exe bash
```

### 坑 4：`power_dpm_force_performance_level` 路径消失

Ubuntu 26 / kernel 7.0 里这个文件不见了（或被 AMD-Power-Daemon 接管），导致 ExecStart 失败：

```bash
# ❌ 不存在
cat /sys/class/drm/card0/device/power_dpm_force_performance_level

# ✅ 只设 amd-smi PPT0 即可（Power-Daemon 管 DPM）
amd-smi set -o 350 ppt0 -g 0
```

### 坑 5：256K prompt "Argument list too long"

```bash
# ❌ bash argv 长度限制 ~2MB
python3 -c "print('A'*256000)" | xargs curl ...

# ✅ 写文件 + --data @file
python3 -c "json.dump({...}, open('/tmp/req.json','w'))"
curl --data @/tmp/req.json ...
```

### 坑 6：timings 字段名读错（全 0）

v4 文档和 Python 脚本都按 llama.cpp 字段写的，实测返回全 0：

```python
# ❌ 错误
timings.get("tokens_per_second", 0)   # 返回 0！

# ✅ AMD-Engine 正确字段
timings.get("predicted_per_second", 0)   # 228.0
```

### 坑 7：清华 Rust mirror 404

mirror URL 路径变了，换回官方：

```bash
# ✅ 官方 + 代理
export https_proxy=http://192.168.31.7:7897
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
```

### 坑 8：prlimit MEMLOCK "Operation not permitted"

kernel 级 hard cap，user 自身不能改：

```bash
# ✅ 写全局 systemd 配置 + logout/login
sudo tee /etc/systemd/system/user@1000.service.d/memlock.conf <<EOF
[Service]
LimitMEMLOCK=infinity
EOF
# 重登 SSH 后 ulimit -l 才生效
```

### 坑 9：AMD-Engine 目录消失（rm -rf 误删）

某个阶段脚本执行了清理命令导致 clone 目录被删。**切换过程中不要加 `rm -rf AMD-Engine` 这样的清理**。

### 坑 10：API key 两处不一致

旧 llama.cpp 的 API key 存在 `~/qwen4-a3b/api_key.txt`，新代理的硬编码在 `proxy.py` 里。切换时确认两处用的是同一个 key：

```bash
echo "API_KEY = $(cat ~/qwen4-a3b/api_key.txt)"
grep API_KEY ~/AMD-Engine/proxy.py
# 应该都是: <YOUR_API_KEY>
```

---

## 13. 性能对比总结

### 全面对比表

| 指标 | llama.cpp | **AMD-Engine（v1 基线）** | **AMD-Engine（2026-12-17 最新）** |
|---|---|---|---|
| decode（短 prompt）| ~79 t/s | 235 t/s（+197%） | **329.7 t/s**（copy 1307） |
| decode（长 prompt）| 86 t/s | 245 t/s（+185%） | **338.5 t/s**（long 19505） |
| decode（满上下文 256K）| 不可行（OOM）| 270 t/s | **279.0 t/s**（261632 + 512） |
| prefill（长 prompt）| ~1900 t/s | 5099 t/s（+168%） | **5356.9 t/s**（long）/ **4403.1 t/s**（满上下文） |
| TTFT（短 prompt）| ~120 ms | 58 ms | **244.7 ms**（1307 prompt）/ **59.43 s**（261632 prompt） |
| VRAM USED | 24486 MB (99.7%) ⚠️ | 22834 MB (93.0%) ✅ | **22738 MB (92.6%)** ✅ |
| VRAM FREE | 74 MB ⚠️ | 1724 MB ✅ | **1822 MB** ✅ |
| ctx 上限 | 128K | 256K | **256K**（最大 prompt 262143） |
| 投机解码 | draft-mtp 模拟 | spec 2 原生 | **spec 2 原生**（满上下文 accept 83.5%） |
| Flash-Attn | 手动 patch CMake | Vulkan 自动优化 | Vulkan 自动优化 |
| 视觉塔 | 支持 | 支持 | 支持 |
| Mesa | — | 26.2.4 | **26.3.2**（decode +5~8%，见附录 E） |
| 架构 | 直连 0.0.0.0 | 127.0.0.1 + 代理 0.0.0.0 | 127.0.0.1 + 代理 0.0.0.0 |

### 为什么 AMD-Engine 这么快

1. **xtx-sparse kernel**：RDNA3 硬件稀疏矩阵加速的自定义 Vulkan shader，decode 翻倍的核心
2. **引擎原生 MTP**：不是模拟 draft-mtp，而是引擎内部调度 spec 2，accept 率更高
3. **KV cache q8 对称**：比 q8/q4 非对称更简单，kernel 更高效
4. **自动 park 策略**：`--park 0` 禁用 park 机制减少 host 内存开销
5. **host-cache-budget 8G**：留够 PLE engram（10.73GB）空间，让 page cache 命中
6. **Vulkan compute 统一调度**：Mesa RADV 对 RX 7900 XTX 做了 NAVI31 专门优化

### 为什么 VRAM 省了 1.6GB

llama.cpp 在 RX 7900 XTX 上 VRAM 分布：
```
权重 (IQ4_XS 全层 GPU)  ~19GB
+ mmproj-BF16 GPU offload ~0.86GB
+ KV cache q8/q4 (128K)   ~0.9GB
+ MTP draft-mtp buffer    ~0.97GB   ← 固定开销
+ Flash-Attn compute      ~1GB
+ experts CPU offload 余量 ~0-1GB
= 24.48GB 贴顶
```

AMD-Engine：
```
权重 (IQ4_XS)           ~19.1GB
+ mmproj-BF16             ~0.86GB
+ KV cache q8 (256K)      ~4.2GB   ← 虽然更大但格式更高效
+ 引擎 + sparse compute   ~1.5GB   ← sparse kernel 比 Flash-Attn + MTP 模拟省
= 22.8GB 留 1.7GB 余量
```

**省的关键**：AMD-Engine 不用固定 968MB 的 MTP draft buffer（因为原生 spec 2 不走模拟），sparse compute buffer 也比 llama.cpp 的 Flash-Attn + 专家 offload 组合省。

---

## 附录 A：关键路径速查

| 用途 | 路径 |
|---|---|
| AMD-Engine 源码 | `~/AMD-Engine/` |
| 引擎二进制 | `~/AMD-Engine/target/release/amd-engine-server` |
| 代理脚本 | `~/AMD-Engine/proxy.py` |
| 健康检查 | `~/AMD-Engine/health-check.sh` |
| 引擎日志 | `~/AMD-Engine/serve.log` + `serve.err.log` |
| 回滚日志 | `~/AMD-Engine/rollback.log` |
| amd-engine service | `~/.config/systemd/user/amd-engine.service` |
| amd-engine-proxy service | `~/.config/systemd/user/amd-engine-proxy.service` |
| health timer | `~/.config/systemd/user/amd-engine-health.timer` |
| power service (root) | `/etc/systemd/system/amd-engine-power.service` |
| 模型 | `~/qwen4-a3b/UD-IQ4_XS/Qwen4-...-00001-of-00002.gguf` |
| mmproj | `~/qwen4-a3b/mmproj-BF16.gguf` |
| API key | `<YOUR_API_KEY>` |
| 外部访问 | `http://192.168.31.200:8080` + Bearer |
| 内部引擎 | `http://127.0.0.1:18796`（无认证）|

## 附录 B：AMD-Engine Commit + SHA256

```bash
cd ~/AMD-Engine && git log -1 --oneline
# 1b1182e "fix: MTP hnorm full-width RMSNorm (b13005 #33778) - Vulkan kernel only"
# branch: fix/mtp-hnorm-fullwidth

# v1 原始部署基线 / 回滚点
git show 33151a4 --stat   # "Wait for model unload..."

sha256sum ~/qwen4-a3b/UD-IQ4_XS/*.gguf
# 513d029c8c...3120c  shard1 (20GB)
# 419b93856e...05b7b808dc4b4  shard2 (11GB)
```

> 模型/引擎指纹与最新状态以 `Qwen4-A3B-运维手册-AMD-Engine版.md` 附录 C 为准。

## 附录 C：快速排障速查卡

```bash
# 健康检查
curl -s http://localhost:8080/health
curl -s http://localhost:18796/health    # 内部引擎

# 服务状态
systemctl --user list-units --type=service --state=running | grep amd

# 实时 VRAM
amd-smi metric -m -g 0 | grep USED_VRAM
watch -n 1 "amd-smi metric -m -p -u -t -c -g 0"

# 重启
systemctl --user restart amd-engine.service amd-engine-proxy.service

# 日志
tail -30 ~/AMD-Engine/serve.err.log
journalctl --user -u amd-engine.service -n 50

# 回滚
systemctl --user disable --now amd-engine.service amd-engine-proxy.service
systemctl --user enable --now qwen4-a3b.service

# Linger（开机自启）
loginctl show-user luochenyi | grep Linger   # 应为 yes

# Power cap（手动）
echo <YOUR_PASSWORD> | sudo -S amd-smi set -o 350 ppt0 -g 0
```

---

## 附录 D：v2 升级专题 —— MTP hnorm Full-Width RMSNorm Bug Fix（2026-12-16）

> **这是在 v1 基础上的增量升级**。v1 部署完稳定后，发现 MTP block 有一个全行业共识 bug，修复后 prefill +17%、wall time -23%，**且 greedy 输出零变化**。强烈推荐所有 AMD-Engine 用户跟进。

### D.1 问题是什么？

Qwen4 的 MTP（Multi-Token Predictor）block 有一个 `nextn.hnorm` 层（hidden RMSNorm）。**三个独立引擎**（llama.cpp、ExLlamaV3、AMD-Engine）**同时犯了同一个实现 bug**：

| | 错误实现（三个引擎） | 正确实现（b13005 + ExLlamaV3 v1.7.1 修复后） |
|---|---|---|
| 做法 | 每个 hyper-connection stream **各自**算 `rh_s = 1/sqrt(mean(h_s^2) + eps)` | 整个 `hc*n_embd` **一次**算 `rh = 1/sqrt(mean(h_full^2) + eps)`，所有 stream 共享 |
| 分母 | `2048`（每个 stream 自己 2048 元素）| `8192`（hc=4 × n_embd=2048 全部） |
| 参考 | llama.cpp b13005 **修之前** | b13005 #33778 **修之后** |

**后果**：draft 模型一直在吃"被错误归一化"的 hidden state → draft 输出质量差 → 被 target verify 大量拒绝 → accept 率低 → spec 2 效率上不去。

### D.2 怎么修（只改 Vulkan kernel，16 行增 / 4 行删）

```bash
cd ~/AMD-Engine
git checkout -b fix/mtp-hnorm-fullwidth
```

修改 `kernels/mtp_in.comp`：

```glsl
// ===== 原来的代码（有 bug）=====
float se = 0.0, sh = 0.0;
for (uint j = 0; j < 8; j++) {
    uint i = t + 256*j;
    e[j] = q5k(row, i);
    hv[j] = p.h.v[2048u*s + i];
    se += e[j]*e[j];
    sh += hv[j]*hv[j];          // ❌ 每个 workgroup 只算自己 stream 的 rms
}
float re = 1/sqrt(wg_sum(se)/2048 + eps);
float rh = 1/sqrt(wg_sum(sh)/2048 + eps);  // ❌ 分母 2048，per-stream

// ===== 改成这样（full-width）=====
float se = 0.0;
for (uint j = 0; j < 8; j++) {
    uint i = t + 256*j;
    e[j] = q5k(row, i);
    hv[j] = p.h.v[2048u*s + i];   // per-stream load 用于 cat 输出（不变）
    se += e[j]*e[j];
}
float re = 1/sqrt(wg_sum(se)/2048 + eps);

// ✅ full-width h rms: 遍历全部 4 个 stream
float sh = 0.0;
for (uint str = 0; str < 4; str++) {
    for (uint j = 0; j < 8; j++) {
        uint i = t + 256*j;
        float hv_all = p.h.v[2048u*str + i];
        sh += hv_all * hv_all;
    }
}
float rh = 1/sqrt(wg_sum(sh)/8192 + eps);  // ✅ 分母 8192，所有 stream 共享
```

**push_constant 布局完全不变！** 保持：
```glsl
layout(push_constant, scalar) uniform P {
    ...
    float eps;
    uint pad;     // 保留，不要改成 h_scale
} p;
```

### D.3 为什么不改成 `pad → h_scale`？（READ_INVALID 教训）

最初方案想让 Rust 引擎层预先算好 rh 存到 push_constant 里，把 `uint pad` 改成 `float h_scale`。**结果 GPU READ_INVALID**：

```
device lost: this process page-faulted on the card at address 0xffff8585b19f1000
(READ_INVALID, ± 4096 B): a kernel or a transfer addressed memory outside its buffers
```

**根因**：Rust 端 push_constant struct 定义和 Vulkan kernel 定义不一致（描述符 offset 错位 4 bytes）。push_constant 有严格的 byte alignment，**任何 Rust 和 GLSL 之间的不一致都会导致所有后续 buffer load 地址偏移**。

**教训**：**永远不要在 Rust 和 GLSL 之间改 push_constant 布局**，除非你同时确认了两边完全同步。**最简单的方案让 kernel 自己算**（即使冗余）。

### D.4 编译 + 部署

```bash
# 确认 GPU 干净！
pkill -9 -f llama-server 2>/dev/null     # 杀干净旧 llama-server（最常见坑）
pkill -9 -f amd-engine-server 2>/dev/null
sleep 3

# build
/home/luochenyi/.cargo/bin/cargo build --release --features engine/xtx-sparse
# Finished `release` ... in 23.58s

# 启动（systemd service 里已经有 AMD_ENGINE_MODEL=... 环境变量）
systemctl --user restart amd-engine.service amd-engine-proxy.service
sleep 20

# 验证
curl -s http://127.0.0.1:18796/health
# {"status":"ok","loaded":true,"pending":0}
curl -s http://127.0.0.1:18796/v1/chat/completions ...
# decode=204 t/s (修复前基线 189 t/s)
```

### D.5 性能提升总结

> **2026-12-19 口径更正**：本表"20K"用例经原始数据溯源（`bench-v2-post-fix/bench-after.json`）实际为
> **6040 prompt tokens / 77 output tokens**，并非 20K token。修复后数字（prefill 5071 t/s、wall 1488ms
> ≈ TTFT 1199.7ms + decode）可溯源；但修复前基线（4352 t/s / 19243ms）**未在任何归档原始数据中找到**。
> 因此 **"−23% wall time" 结论撤回**，不得用于性能宣传；"+16.5% prefill" 应读作"6040-token 用例上的提升"。
> 详见 `docs/BENCHMARKS.md` §4 caveat 与实验登记表。

| 指标 | v1 修复前 | **v2 修复后** | 提升 |
|---|---|---|---|
| 贪心一致性（10 prompt）| — | **10/10 ✅** | diff=0 |
| **6040-token 用例 prefill**（原标"20K"） | 4352 t/s（未归档） | **5071 t/s** | **+16.5%** |
| ~~20K wall time~~ | ~~19243 ms~~（未归档） | ~~1488 ms~~ | **已撤回** |
| 2K decode | 275 t/s | **288 t/s** | +4.7% |
| 6040-token 用例 decode | 280 t/s（未归档） | 262 t/s | -6.4% |
| 128K decode | — | **284 t/s** | — |
| VRAM | 22543 MB | **22741 MB** | +0.9% 稳定 |

**输出正确性**：贪心一致性 10/10 ✅，**完全不变**——这是 b13005 原文也验证的结论。

### D.6 回滚

```bash
cd ~/AMD-Engine
git checkout 33151a4 -- kernels/mtp_in.comp
/home/luochenyi/.cargo/bin/cargo build --release --features engine/xtx-sparse
pkill -9 -f amd-engine-server
systemctl --user restart amd-engine.service amd-engine-proxy.service
```

### D.7 P1：MTP Block 版本更新（待办，截至 2026-12-17 仍未执行）

> 当前 GGUF shard2 的 MTP block 仍是 2026-12-04 旧版；生产已按 v2 fix + Mesa 26.3.2 运行，满上下文实测 draft accept 83.5%。MTP block 更新仍作为后续可选项，见运维手册附录 D.8。

engine 启动警告：
> "the MTP block is the original of 2026-12-04; needs the update of 2026-12-07 (fewer drafts are accepted otherwise)"

**前提**：engine 代码 fix（本附录）必须先做——不然新版 MTP 权重喂进去的 hidden state 还是错归一化的。

**做法**：下载 Qwen4Exp 新版 MTP 权重，替换 GGUF shard2 里的 `nextn.*` 张量。

**预期**：accept 率从当前未暴露值 → 70%+，spec 2 decode 再提 20-40%。

完整升级方案见 `AMD-Engine-v2升级计划.md`。

---

## 附录 E：Mesa 26.2.4 → 26.3.2 升级专题（2026-12-17）

> **这是在 v2（MTP hnorm fix）基础上的增量升级。不改一行 AMD-Engine 源码，只换 `libvulkan_radeon.so`，decode +5~8%、prefill +4.6%。1 分钟完成切换，可 1 分钟回滚。**

### E.1 背景：为什么升级 Mesa

AMD-Engine 的 Vulkan compute shader 由 Mesa RADV + ACO 编译器生成。Mesa 26.3.2 虽然是 bug-fix-only release，但包含两个影响 gfx1100 compute pipeline 的关键提交：

| 作者 | 路径 | 提交 | 对我们的影响 |
|---|---|---|---|
| Georg Lehmann | `aco/isel` | load_buffer_amd + store_buffer_amd access flags fix | **直接影响**：所有 global_load / global_store 的 memory model 标记更精确 → 编译器能做 DCE + coalescing |
| Georg Lehmann | `aco/scheduler` | LDS VGPR spill fix | 条件触发：gemm_exp LDS kernel 特定 VGPR 压力场景下减少 spill |

**这些修复不改 shader 源码**（我们的 glslang 编译产物没变），但改了 ACO 从 SPIR-V → ISA 的 codegen 策略。

### E.2 隔离 bench（不碰生产）

**难点**：RX 7900 XTX 24GB VRAM 装不下两个完整 AMD-Engine 实例（各 ~20GB + 22.8GB 生产 = 42.8GB > 24GB）。

**最终方案**：停生产（~5min 窗口）→ 起 A(26.2.4) bench → 停 → 起 B(26.3.2, LD_LIBRARY_PATH=/opt) → 停 → 起 A → 停 → 起回生产（26.2.4）。6 轮交替 A1→B1→B2→A2→A3→B3。

**结果**：
- 26.2.4 AHEAD=0 两次 run decode median **302.7 vs 302.9**，spread **0.09%** → benchmark 噪声极低
- 26.3.2 AHEAD=0 两次 run **312.1 vs 325.6**
- 差 16.1 tok/s（5.3%）远大于噪声

### E.3 性能收益

| 指标 | 26.2.4 | **26.3.2** | Δ |
|---|---|---|---|
| **Decode AHEAD=0** | 302.8 t/s | **318.9 t/s** | **+5.3%** |
| **Decode AHEAD=4** | 302.4 t/s | **326.9 t/s** | **+8.1%** |
| **Prefill AHEAD=0** | 5220 t/s | **5463 t/s** | **+4.6%** |

**生产升级后验证**（copy prompt / 5 seeds）：

| 指标 | 值 |
|---|---|
| Decode median | **327.9 t/s** |
| Prefill median | **5490 t/s** |
| TTFT 256 tok | 246 ms（升级前 284 ms）|

### E.4 ISA 级证据

`RADV_DEBUG=shaderstats,cs,asm` 设于 **server 进程侧 stderr**，两次同 workload 抓出来的 11MB ISA log：

| 指令 / 指标 | 26.2.4 | 26.3.2 | Δ |
|---|---|---|---|
| **global_load_b32** | 1950 | **1478** | **-24.2%** 🔑 |
| global_load_b128 | 2744 | 2663 | -3.0% |
| v_wmma_f32_16x16x16_f16 | 936 | 880 | -6.0% |
| ds_store_b128 | 193 | 213 | +10.4% |
| ds_store_b32 | 332 | 238 | -28.3% |
| ISA 总行数 | 156,937 | 149,952 | -4.5% |
| ISA SHA256 | `a9a03612...` | `b83cd351...` | 完全不同 ✅ |

**关键**：`global_load_b32 -24.2%` 正好对应 Georg Lehmann isel access flags fix 的作用范围。编译器对 `load_buffer_amd` 的 coherent / non-temporal / volatile 标记更精确 → 消除冗余 load + 合并小粒度 load → 减少 L2 cache miss + DRAM bandwidth → decode 更快。

**寄存器压力无变化**（无新增 spill），LDS size 分布一致——说明 scheduler spill fix 未在本次 workload 触发，是边界条件特定修复。

### E.5 长 prompt 验收（生产切换前必做）

19505 token 长 prompt（`--prompts long`）+ 512 output tokens bench，确认 prefill 长时间高 load 下无稳定性问题：

| 验收项 | 结果 |
|---|---|
| Prefill 完成 | ✅ 正常，无 hang |
| TTFT | 3672 ms（19505 / 5338 ≈ 3.65s，符合预期）|
| Prefill tok/s | 5322 ✅ |
| Decode tok/s | 331.6 ✅ |
| finish_reason | 全 length ✅，无截断乱码 |
| PID 状态 | ✅ 无崩溃 |

### E.5.1 满上下文 262144 实测（2026-12-17，生产 18796）

**构造方式**：`long250k.txt`（249,978 rendered tokens）+ `" the" * k`，用 `amd-engine render` 精确校验渲染 token 数。

| 测试 | Prompt | 输出 | Prefill | Decode | TTFT | 总耗时 | 结果 |
|---|---|---|---|---|---|---|---|
| 精确 262144 | 262144 | — | — | — | — | — | HTTP 400 `exceed_context_size_error`（`prompt_n < ctx` 规则）|
| 满填充 | 262143 | 1 | **4453.1 t/s** | 117.9 t/s（单 token） | **58876.3 ms** | 58.95 s | 正常完成 |
| 满上下文解码 | 261632 | 512 | **4403.1 t/s** | **279.0 t/s** | **59432.2 ms** | 61.33 s | 正常完成 |

**满上下文解码细节**：Draft accept 309/370（83.5%），round median 9.09 ms，cached 0.0；测试前后 health 均为 `ok/loaded=true`，VRAM 稳定在 USED 22738 MB / FREE 1822 MB。

**结论**：
- 精确 262144 token prompt 按设计被拒（`the request (262144 tokens) exceeds the available context size (262144 tokens)`），**最大可用 prompt 为 262143 token**。
- 262144 满上下文实际跑通，无 OOM、无 hang、无服务崩溃。
- 与 19.5K 上下文对比：Prefill 5356.9 → 4403.1 t/s（-17.8%），Decode 338.5 → 279.0 t/s（-17.6%），TTFT 3.65 s → 59.43 s；满上下文仍保持约 279 t/s decode。

### E.6 构建（prefix 安装，不碰 apt）

Ubuntu 26 resolute-updates 仓库 Mesa 仍只到 26.2.4，**无 26.3.x**，必须自编译：

```bash
cd ~
curl --proto '=https' --tlsv1.2 -sSf https://gitlab.freedesktop.org/mesa/mesa/-/archive/mesa-26.3.2.tar.gz -o mesa-26.3.2.tar.gz
tar xzf mesa-26.3.2.tar.gz && cd mesa-mesa-26.3.2

# apt build deps（只装编译头文件，不碰驱动内核模块）
sudo apt install -y meson ninja-build pkg-config python3-dev byacc bison flex \
  libdrm-dev libdrm-amdgpu-dev libvulkan-dev libelf-dev libzstd-dev libgbm-dev libdisplay-info-dev \
  spirv-tools llvm-dev libclang-dev libgl1-mesa-dev libglx-mesa0 \
  libxcb-dri2-0-dev libxcb-dri3-dev libxcb-present-dev libxcb-shm-dev libxcb-randr-dev \
  libxcb-xfixes0-dev libxshmfence-dev libxxf86vm-dev libxdamage-dev libxfixes-dev libxrandr-dev \
  libxext-dev libx11-xcb-dev libxcb-keysyms1-dev libxcb-sync-dev libxcb-image0-dev \
  libxcb-render-util-dev python3-mako

# 避开 apt 不识别的选项 + 避开 rust/rustc
export PATH="$HOME/.local/bin:$PATH"
ln -sf /usr/bin/python3 ~/.local/bin/python
pip install --user mako

meson setup builddir \
  --prefix=/opt/mesa-26.3.2 --buildtype=release \
  -Dgallium-drivers=radeonsi -Dvulkan-drivers=amd \
  -Dllvm=enabled -Dshared-llvm=enabled \
  -Dplatforms=x11 -Dopengl=true -Dglx=dri \
  -Dgallium-rusticl=false -Dpanfrost-rust=false \
  -Dbuild-tests=false
ninja -C builddir
sudo ninja -C builddir install
# 193 秒 build，21MB SO
```

### E.7 正式升级（1 分钟，3 行命令）

```bash
# [1] 停引擎（systemd stop 更干净）
systemctl --user stop amd-engine.service

# [2] 备份旧 SO + 替换
echo <YOUR_PASSWORD> | sudo -S cp /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so \
                      /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so.bak-26.2.4
echo <YOUR_PASSWORD> | sudo -S cp /opt/mesa-26.3.2/lib/x86_64-linux-gnu/libvulkan_radeon.so \
                      /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so

# [3] 验证 + 起回引擎
sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
# 7da1ab7a77458546631fd5ef35450050ded8959242363a82d8494468a0ba34d4 ✅

systemctl --user start amd-engine.service
sleep 20
curl -s http://127.0.0.1:18796/health
# {"status":"ok","loaded":true,"pending":0} ✅

# [4] 升级后 baseline 确认
~/AMD-Engine/target/release/bench-endpoint --url http://127.0.0.1:18796 \
  --prompts copy --n 256 --seeds 5 --no-warmup 2>&1 | tail -8
# decode median 327.9 t/s ✅（升级前 302.7 ~ +8.3%）
```

### E.8 回滚（1 分钟）

```bash
systemctl --user stop amd-engine.service
echo <YOUR_PASSWORD> | sudo -S cp /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so.bak-26.2.4 \
                      /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
# 03ba104611f1eef6f6de94e49fac00dc90711d40f937e7272e78f1328ee53e47 ✅
systemctl --user start amd-engine.service
```

**生产安全网**：`.bak-26.2.4` 备份**永远留在 /usr/lib 下**不动。如果备份丢失，只能 `apt install --reinstall mesa-vulkan-drivers=26.2.4*` 降级。

### E.9 遗留问题 / 后续工作

1. **长 prompt 验收已补做满上下文实测**（见 E.5.1）：261632 prompt + 512 output 满 262144 上下文跑通，Prefill 4403.1 t/s / Decode 279.0 t/s / TTFT 59.43 s，无 OOM/hang；精确 262144 prompt 被引擎按设计 400 拒绝（最大 prompt 262143）。后续可在生产窗口再补多轮长上下文回归。
2. **Georg Lehmann scheduler spill fix 未触发**本次 workload。可能覆盖 gemm_exp LDS kernel 的特定 edge case。遇到 LDS 相关 kernel 有 VGPR spill 时可能显式受益。
3. **VMEM 同时跑两个 AMD-Engine 实例物理不可行**（42.8GB > 24GB）。任何需要双版本并行 bench 的场景都必须停生产。
4. **apt 仓库升级路径**：Ubuntu 26 resolute-updates 仓库仍在 26.2.4，等上游进入候选后可 `apt install --only-upgrade mesa` 切到包管理。当前 prefix + sudo cp 是手动维护方式。

### E.10 为什么选择直接替换 /usr/lib SO 而不是 LD_LIBRARY_PATH

| 方案 | 优点 | 缺点 |
|---|---|---|
| **sudo cp /usr/lib SO**（选中）| 零环境变量依赖，重启后自动生效 | 需要 root 权限 + apt 升级覆盖 |
| LD_LIBRARY_PATH | 不碰系统文件，可精确控制 | systemd service 必须写 `Environment=LD_LIBRARY_PATH=...`；进程 fork 子进程可能丢变量；多进程服务时每个进程都要继承 |

**运维手册里已写回滚命令**（§11.4）。apt 仓库升级到 26.3.x 后再走 `apt install --only-upgrade` 回归包管理。

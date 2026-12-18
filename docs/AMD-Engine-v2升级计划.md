# AMD-Engine v2 升级计划：MTP hnorm Bug Fix + MTP Block 更新

> **主机**: 192.168.31.200 (RX 7900 XTX 24GB, i7-6700K, 32GB DDR4)
> **当前方案**: AMD-Engine commit `33151a4` (2026-12-13), Rust + Mesa RADV Vulkan + xtx-sparse feature
> **当前性能**: decode 228-270 t/s, accept 47-54%, VRAM 22834 MB, ctx 256K, spec 2
> **目标**: fix MTP hnorm per-stream bug → accept 70%+ → decode 320-380 t/s; 可选再换 MTP block 权重
> **风险**: 低 (有完整回滚)

---

## 一、问题根因

### 1.1 Accept 率为什么只有 47-54%？

b13005 (#33778) 发现 **llama.cpp qwen4exp 的 MTP hnorm 实现跟参考实现不一致**：

- **旧 (错)**: `nextn.hnorm` 对每个 hyper-connection stream 单独做 RMSNorm（`hc × n_embd` reshape 后 per-stream）
- **新 (对)**: 在整个 `hc*n_embd` 宽度上做 **一个** RMSNorm，再 reshape 回来

我们的 AMD-Engine 有**两处**同样的 bug（2026-12-16 源码审计确认）：

| 文件 | 位置 | Bug |
|---|---|---|
| `crates/reference/src/mtp.rs:66-73` | Rust CPU 参考实现 | `for s in 0..HC { rms_norm(&h[o..o+D], hnorm[s*D..(s+1)*D]) }` per-stream |
| `kernels/mtp_in.comp:32-35` | Vulkan Compute Kernel | 每个 workgroup (workgroupID=stream) 自己算 `sh` 和 `rh`，per-stream |

**影响**：draft 模型一直在吃"被错误归一化"的 hidden state → draft 输出质量差 → 被验证时大量被拒绝 → accept 率低 → spec 2 效率上不去

### 1.2 Fix 参考

llama.cpp PR #33778 + ExLlamaV3 v1.7.1 commit `180bd976b3` + backport commit `bong-water-water-bong/llama.cpp@0a06981`

三者同时独立修了这个 bug，证明是共识性 bug。

---

## 二、Fix 方案

### 2.1 Rust 参考实现 `crates/reference/src/mtp.rs`

```diff
- // per stream: [rms(e)*enorm ; rms(h_s)*hnorm_s] -> eh_proj
+ // full-width: [rms(e)*enorm ; rms(h)*hnorm_full] -> eh_proj
  let mut cat = Vec::with_capacity(t_n * HC * 2 * D);
  for (t, &tok) in toks.iter().enumerate() {
      let e = w.token_embd.dequant_rows(&w.model, tok as u64, 1);
      let en = rms_norm(&e, Some(&enorm), eps);
-     for s in 0..HC {
-         let o = t * DW + s * D;
-         cat.extend_from_slice(&en);
-         cat.extend(rms_norm(
-             &h[o..o + D],
-             Some(&hnorm[s * D..(s + 1) * D]),
-             eps,
-         ));
-     }
+     let hn = rms_norm(&h[t * DW..(t + 1) * DW], Some(&hnorm), eps);
+     for s in 0..HC {
+         let o = s * D;
+         cat.extend_from_slice(&en);
+         cat.extend_from_slice(&hn[o..o + D]);
+     }
  }
```

关键变化：`rms_norm` 调用从循环内移到循环外，一次 over 全宽 DW=8192。

### 2.2 Vulkan Kernel `kernels/mtp_in.comp`

**设计改动**：Rust 引擎层预先计算好 `rho_h = sqrt(mean(h^2) + eps)` 和 `h_rms_inv = 1/rho_h`，通过 push_constant 传给 kernel。kernel 不再自己算 rms。

#### kernel push_constant 新增字段：
```glsl
layout(push_constant, scalar) uniform P {
    U32Buf tok;
    U8Buf emb;
    F32Buf enorm;
    F32Buf hnorm;
    F32Buf h;
    F32Buf cat;
    float eps;
-   uint pad;
+   float h_rms_inv;   // 新增：1 / rms(h) over full hc*n_embd width
+   uint pad;          // 位置后移
} p;
```

#### kernel 主体改动：
```diff
  void main() {
      uint s = gl_WorkGroupID.x, t = gl_LocalInvocationIndex;
      ...
      float e[8], hv[8];
-     float se = 0.0, sh = 0.0;
+     float se = 0.0;
      [[unroll]] for (uint j = 0u; j < 8u; j++) {
          uint i = t + 256u * j;
          e[j] = q5k(row, i);
          hv[j] = p.h.v[2048u * s + i];
          se += e[j] * e[j];
-         sh += hv[j] * hv[j];
      }
      float re = 1.0 / sqrt(wg_sum(se) / 2048.0 + p.eps);
-     float rh = 1.0 / sqrt(wg_sum(sh) / 2048.0 + p.eps);  // ← 删除！
      [[unroll]] for (uint j = 0u; j < 8u; j++) {
          uint i = t + 256u * j;
          p.cat.v[4096u * s + i] = e[j] * re * p.enorm.v[i];
-         p.cat.v[4096u * s + 2048u + i] = hv[j] * rh * p.hnorm.v[2048u * s + i];
+         p.cat.v[4096u * s + 2048u + i] = hv[j] * p.h_rms_inv * p.hnorm.v[i];  // full-width hnorm
      }
  }
```

### 2.3 引擎 launch 层

改 `crates/engine/src/decode/prefill/mtp.rs` 和 `crates/engine/src/decode/mtp.rs`：
- launch `mtp_in.comp` 前，先计算 **全宽** `h_rms_inv = 1 / sqrt(mean(h^2) + eps)`
- 填入 push_constant 的 `h_rms_inv` 字段
- 注意 push_constant 布局：`h_rms_inv` 在 `pad` 前面，所有 offset 后移 4 bytes

### 2.4 eh_proj 融合（PR #33702，可选）

llama.cpp 还有个配套 fix：把 `eh_proj` 从 `n_tokens × 小 matmul` 合并成 `1 × 大 matmul`。AMD-Engine 可能已经是大 matmul（因为 Rust 层写的 `self.mm(&m.eh_proj, &cat)` cat 是展平的），先确认如果是就不重复改。

---

## 三、完整回滚方案

### 3.1 防坏措施（每一步都有）

| 步骤 | 防坏 | 具体操作 |
|---|---|---|
| **阶段 0 基线** | git tag | `git tag v2-pre-fix-$(date +%s)` |
| 改 Rust | 代码备份 | 改前 `cp mtp.rs mtp.rs.bak` |
| 改 kernel | 代码备份 | 改前 `cp mtp_in.comp mtp_in.comp.bak` |
| 改 launch | 代码备份 | 改前 `cp mtp.rs mtp.rs.bak` |
| build 前 | target 备份（可选，大） | 直接用 `git checkout` 回退源码后重 build |
| 启新二进制 | 先不覆盖旧 systemd 里的二进制路径 | 改 systemd service 的 ExecStart 到新二进制（或先手动跑验证）|
| 跑坏了 | kill 新进程 | `systemctl --user stop amd-engine.service` |
| 回滚源码 | `git checkout HEAD` | — |
| 重 build | `cargo build --release --features engine/xtx-sparse` | ~55s |
| 回滚二进制 | 旧二进制还在 target/release/ 或者 target/ 备份了 | — |

### 3.2 一键回滚脚本

```bash
# 如果 fix 后引擎起不来或输出明显变了
#!/bin/bash
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$HOME/.cargo/bin
cd ~/AMD-Engine

echo "=== 回滚到 v2-pre-fix ==="

# 1. 停服务
systemctl --user stop amd-engine.service amd-engine-proxy.service
sleep 3

# 2. 源码 checkout（如果 tag 存在）
git checkout v2-pre-fix-* 2>/dev/null || git checkout 33151a4

# 3. 重 build
time cargo build --release --features engine/xtx-sparse

# 4. 重启
systemctl --user start amd-engine.service
sleep 15

# 5. 验证
curl -s http://127.0.0.1:18796/health
amd-smi metric -m -g 0 | grep USED_VRAM
```

### 3.3 回滚触发条件

| 条件 | 动作 |
|---|---|
| 引擎起不来（health 返回 false）| 回滚 |
| 引擎起了但 context lost / crash | 回滚 |
| 贪心输出**跟修复前不一样**（同一 prompt 文本差异 > 50 chars）| 回滚（b13005 说 target output unchanged，我们要验证）|
| accept 率**反而下降** | 回滚（极端情况：kernel fix 方向错了）|
| decode 速度 < 修复前的 90% | 回滚 |
| VRAM > 24200 MB（接近贴顶）| 回滚 |

---

## 四、执行计划

### 阶段 0：基线快照

```
0.1 存 git tag
    cd ~/AMD-Engine && git tag v2-pre-fix-$(date +%s)

0.2 记录当前状态
    systemctl --user status amd-engine.service --no-pager | head -5
    curl -s http://127.0.0.1:18796/health
    amd-smi metric -m -g 0 | grep -E 'TOTAL_VRAM|USED_VRAM|FREE_VRAM'

0.3 贪心一致性测试（10 个固定 prompt 存输出）
    写 Python 脚本：同一温度 0，同一种子，跑 10 个 prompt，存 output.json
    修复后对比

0.4 四场景 benchmark
    复用之前的 test-qwen4.py 改：
    -- 输出 prompt_tokens / completion_tokens / ttft_ms / predicted_per_second
    -- 从 timings 里拿 draft accept（如果 AMD-Engine API 给了）
    或者看 serve.err.log 里的 accept 数字
    输出: baseline-2k.json, baseline-20k.json, baseline-128k.json, baseline-256k.json
```

### 阶段 1：Bug Fix

```
1.1 修改 crates/reference/src/mtp.rs  → full-width rms_norm
1.2 修改 kernels/mtp_in.comp        → 删除 workgroup 内 rms 计算，改用 push_constant
1.3 修改 crates/engine/src/decode/prefill/mtp.rs  → 算全宽 h_rms_inv，填 push_constant
1.4 修改 crates/engine/src/decode/mtp.rs         → 同上（可能有另一处）
1.5 确认 mtp_input.glsl (include) 不需要改（它只是 load/store）
1.6 编译: cargo build --release --features engine/xtx-sparse
    预计: Rust 增量编译 30-50s（kernel 改了可能要重新 compile shader）
1.7 手动启动验证:
    pkill -f amd-engine-serv 2>/dev/null
    ~/AMD-Engine/target/release/amd-engine-server \
      --host 127.0.0.1 --port 18797 \
      --ctx 131072 --kv q8 --park 0 --spec 2 \
      --mmproj ~/qwen4-a3b/mmproj-BF16.gguf \
      --image-min-tokens 1024 --image-max-tokens 1024 --vision-reserve 256 \
      2>&1 | head -30 &
    sleep 15
    curl -s http://127.0.0.1:18797/health

1.8 推理冒烟:
    for i in 1 2 3 4 5; do
      curl -s -X POST http://127.0.0.1:18797/v1/chat/completions ... | python3 -c "..."
    done
    看 decode t/s 和 accept 数字（serve.err.log 里会打印）

1.9 停手动进程，切回 systemd（ExecStart 里指向新二进制）
    systemctl --user restart amd-engine.service amd-engine-proxy.service
    sleep 15
```

### 阶段 2：对比验证

```
2.1 贪心一致性（10 prompt 输出 vs baseline）
    python3 compare.py baseline-output.json current-output.json
    如果有 diff > 50 chars → 回滚

2.2 四场景 benchmark 重跑（跟阶段 0 完全相同的参数和 prompt）
    输出: fix-2k.json, fix-20k.json, fix-128k.json, fix-256k.json

2.3 对比表:
    | 场景 | baseline decode | fix decode | 提升 | baseline accept | fix accept |
    |------|----------------|------------|------|----------------|------------|

2.4 如果 accept 率提升 < 10% 或 decode 提升 < 15% → 检查是不是 bug 没改干净
    → 查 Rust launch 层 push_constant 填的对不对
    → 查 kernel push_constant offset 对不对（pad 位置变了）
    → 查有没有其他调用 mtp_in.comp 的地方也需要改
```

### 阶段 3：MTP Block 更新（可选，阶段 2 结束后决定）

```
3.1 确认 GGUF 里 MTP head 时间戳
    strings shard2.gguf | grep -iE 'mtp|MTP|nextn|hnorm' | head -10
    或者用 gguf-inspector 工具看张量 metadata

3.2 下载新版 MTP 权重 (commit e45bb95 "Update MTP weights 1207")
    HF: https://huggingface.co/Qwen/Qwen4-35B-A3B-UD-IQ4_XS

3.3 用 GGUF 工具替换 shard2 里的 MTP 相关张量:
    nextn.enorm, nextn.hnorm, nextn.eh_proj, nextn.head_norm, nextn.head_down, nextn.head_up

3.4 备份旧 shard2 + 存 SHA256
    cp shard2.gguf shard2.gguf.bak
    sha256sum shard2.gguf > baseline-sha256.txt

3.5 重启引擎 + benchmark

3.6 可选：也可以等 AMD 发布新 GGUF 直接下载（Qwen4-35B-A3B-V2）
```

### 阶段 4：收尾

```
4.1 如果 fix 验证通过 → systemd service 里 ExecStart 用新二进制（路径不变，build 覆盖）
4.2 如果是全新 build 目录 → 改 ExecStart 路径
4.3 更新运维手册:
    - 加 MTP hnorm bug fix 章节
    - 更新 benchmark 表格
    - 更新 commit hash / SHA256
4.4 更新升级教程: 加 MTP hnorm fix 专题
4.5 commit: git add -A && git commit -m "fix: full-width hnorm in MTP block (b13005 #33778)"
```

---

## 五、预期结果

| 指标 | 修复前 | 修复后预期 | 阶段 1+2 后预期 |
|---|---|---|---|
| Accept 率 | 47-54% | **70-75%** | 75-80% |
| 2K decode | 235 t/s | ~300 t/s | ~320 t/s |
| 20K decode | 227 t/s | ~320 t/s | ~350 t/s |
| 128K decode | 245 t/s | ~350 t/s | ~380 t/s |
| 256K decode | 270 t/s | ~360 t/s | ~390 t/s |
| 输出正确性 | — | greedy text 不变 | greedy text 不变 |

---

## 六、代码改动点汇总（要改哪些文件）

| # | 文件 | 改动类型 | 改动量 | 验证 |
|---|---|---|---|---|
| 1 | `crates/reference/src/mtp.rs` | bug fix | ~5 行 | CPU fallback 正确 |
| 2 | `kernels/mtp_in.comp` | bug fix + push_constant 结构 | ~8 行 | GPU kernel 正确编译 |
| 3 | `crates/engine/src/decode/prefill/mtp.rs` | 适配 kernel 新 push_constant | ~5 行 | prefill 路径正确 |
| 4 | `crates/engine/src/decode/mtp.rs` | 同上 | ~5 行 | decode 路径正确 |
| 5 | 可能的 mtp_input.glsl include | 如果用了 push_constant offset 计算 | ~2 行 | 编译不报错 |

---

## 七、排障 checklist（如果 build 后引擎跑不动）

```bash
# 1. 引擎日志看启动错误
tail -30 ~/AMD-Engine/serve.err.log

# 2. 手动启动看崩溃
~/AMD-Engine/target/release/amd-engine-server --host 127.0.0.1 --port 18798 --ctx 65536 2>&1 | head -50

# 3. kernel 编译错误？
# 如果 mtp_in.comp 改坏了，amd-engine-server --list-devices 可能还有但 engine 起不来
# 或者启动时 Vulkan shader 编译失败

# 4. accept 率还是 50% → 检查 push_constant 有没有填对
#    在 mtp.rs launch kernel 前加 eprintln!("h_rms_inv = {}", h_rms_inv); 看数值对不对

# 5. 回滚（任何时候）
git checkout v2-pre-fix-* 33151a4
cargo build --release --features engine/xtx-sparse
systemctl --user restart amd-engine.service
```

---

## 附录 A：关键路径速查

| 文件 | 路径 |
|---|---|
| 当前 commit | `cd ~/AMD-Engine && git log -1 --oneline` |
| Rust mtp 实现 | `~/AMD-Engine/crates/reference/src/mtp.rs` |
| Vulkan kernel | `~/AMD-Engine/kernels/mtp_in.comp` |
| 引擎 prefill mtp 调用 | `~/AMD-Engine/crates/engine/src/decode/prefill/mtp.rs` |
| 引擎 decode mtp 调用 | `~/AMD-Engine/crates/engine/src/decode/mtp.rs` |
| kernel include | `~/AMD-Engine/kernels/mtp_input.glsl` |
| 引擎二进制 | `~/AMD-Engine/target/release/amd-engine-server` |
| 模型 shard2（含 MTP） | `~/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf` |
| mmproj | `~/qwen4-a3b/mmproj-BF16.gguf` |
| systemd service | `~/.config/systemd/user/amd-engine.service` |
| health log | `~/AMD-Engine/serve.err.log`（accept 率在这里）|
| rollback log | `~/AMD-Engine/rollback.log` |

# EXP-006: Context Ladder 64K–256K (real measurements)

> 状态：**待执行**（在 EXP-005 之后；生产 spec=2 实例上执行，无需停服务）
> 目的：用真实 prompt 长度补齐 64K/128K/192K 实测，复核 256K 现有结果。

## 测试矩阵

| 档位 | prompt tokens | 输出 tokens | 说明 |
|---|---|---|---|
| 64K | ~65536（渲染计数验证） | 256 | 实测 |
| 128K | ~131072 | 256 | 实测（替换教程中的估算值） |
| 192K | ~196608 | 256 | 实测 |
| 256K | 261632 | 512 | 复核 2026-12-17 结果（4403.1/279.0） |

Prompt 构造：复用 `long250k.txt` + `" the"` filler 方法（`scripts/make-full-ctx.py` 模式），
用 `AMD_ENGINE_MODEL=... amd-engine render` 精确计数验证每档 token 数（必须 < 262144）。

## 执行方式

对运行中的生产实例（127.0.0.1:18796, spec=2）逐档发送：
`bench-endpoint --prompts <file> --n <seeds> --seeds 3 --no-warmup --out raw/exp006-<tier>.jsonl`
每档期间并行采样：`amd-smi metric`（USED_VRAM/温度/功耗）+ `free`（RAM），1s 间隔写 CSV。

## 记录指标（每档）

prefill tok/s、decode tok/s、TTFT、Peak VRAM、Peak RAM、GPU 温度/功耗峰值、请求成功率、
实际输入/输出 token 数（从 JSONL timings 读取）。

## 安全边界

同 EXP-005：不修改生产配置；每档后健康检查；异常立即停止；256K 档已知 TTFT ~60s，超时设置放宽；
不允许推算数据。

## 归档

`benchmark/EXP-006-context-scaling/raw/`（JSONL + smi CSV + prompt token 计数证明 + env.txt）

## 验收标准

三档新实测 + 256K 复核各 ≥3 seeds；与 2026-12-17 数据偏差分析；更新 BENCHMARKS.md 与教程 §7.3
（128K 行从"估算"改为实测）。产出报告：`docs/releases/v1.0.0-benchmark-validation.md` §Context。

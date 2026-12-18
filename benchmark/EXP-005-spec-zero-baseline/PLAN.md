# EXP-005: MTP Contribution Baseline (spec 0/1/2)

> 状态：**待执行**（用户 2026-12-19 批准，顺序：先 EXP-005 后 EXP-006）
> 目的：分离 MTP 投机解码对性能的贡献。spec=0 必须真正关闭 MTP（`--spec 0`，非改显示值）。

## 硬件约束与方案

24GB VRAM 无法双实例并行（每实例 ~20GB）。方案：**停生产 → 依次跑 spec=0 / spec=1 测试实例 → 恢复生产 spec=2**。
生产配置文件/systemd 单元**不修改**；测试实例用独立命令行参数启动（与生产相同模型参数，仅 `--spec` 不同）。

## 测试矩阵

| 组 | spec | 说明 |
|---|---|---|
| A | 0 | 真关闭 MTP（验证：启动日志无 MTP/draft 加载；bench 无 draft accept 字段） |
| B | 1 | 单步投机 |
| C | 2 | 现有生产配置（对照，可与 2026-12-17 基线互证，建议重跑） |

每组：`bench-endpoint --url http://127.0.0.1:18796 --model amd-engine --prompts copy,long --seeds 5 --no-warmup --out <jsonl>`
外加贪心一致性：10 个固定 prompt（temperature=0, max_tokens=64），三组输出互比 diff。

## 记录指标（每组）

decode tok/s、prefill tok/s、TTFT（median/p10/p90）、draft accept 率、Peak VRAM、Peak RAM、
GPU 温度/功耗（测试期间 `amd-smi monitor` 或循环采样 1s）、请求成功率、原始 JSONL 归档。

## 安全边界（用户授权条件）

- 不修改生产配置/不升级驱动/不重编译引擎
- 每阶段完成后 `curl /health` + `amd-smi` 检查
- 显存不足 / device lost / 生产异常 → 立即停止并恢复生产
- 不允许推算数据填补缺失
- 停生产前记录当前生产 PID/参数；恢复后验证 SHA 与健康

## 归档

`benchmark/EXP-005-spec-zero-baseline/raw/`（JSONL + 环境指纹 env.txt + amd-smi 采样日志）

## 验收标准

三组各 ≥5 seeds 完整 JSONL；贪心一致性对比表；MTP 贡献 = (spec2 − spec0)/spec0 明确计算；
生产恢复验证记录。产出报告：`docs/releases/v1.0.0-benchmark-validation.md` §MTP。

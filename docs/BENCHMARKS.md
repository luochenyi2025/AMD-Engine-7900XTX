# Standardized Benchmarks — RX 7900 XTX / Qwen4-35B-A3B

> Test date: **2026-12-17** · Stack: AMD-Engine `1b1182e` + Mesa 26.3.2 (manual SO swap)
> Method: `bench-endpoint --no-warmup`, medians over 3–5 seeds, `--ctx 262144 --kv q8 --spec 2`
> Hardware: RX 7900 XTX 24GB (gfx1100) · i7-6700K · 32GB DDR4 · Ubuntu 26.04

## 1. Main results — AMD-Engine with MTP speculative decoding (`--spec 2`)

⚠️ **These decode numbers include the MTP speculative-decoding gain.** They are *not* plain autoregressive decode.

| Scenario | prompt tokens | prefill tok/s | decode tok/s (MTP) | TTFT | draft accept |
|---|---|---|---|---|---|
| copy (short) | 1307 | 5528.8 | 329.7 | 244.7 ms | 148/189 ≈ 78% |
| long (mid) | 19505 | 5356.9 | 338.5 | 3648.9 ms | 156/184 ≈ 85% |
| full context | 261632 (+512 output) | 4403.1 | 279.0 | 59432.2 ms | 309/370 ≈ 83.5% |

Full-context note: the engine requires `prompt_n < ctx`; a 262144-token prompt returns HTTP 400 `exceed_context_size_error`, so the max usable prompt is **262143**.

## 2. Plain autoregressive decode (spec=0) — TODO

Plain (non-speculative) decode numbers on this exact stack have **not been measured/published yet**.
They will be added here once benchmarked, so that MTP gains can be attributed separately.
**Status: UNKNOWN / TODO** — do not infer spec=0 performance from the numbers above.

## 3. Baseline comparison — llama.cpp (HIP/ROCm, fast profile)

| Metric | llama.cpp | AMD-Engine v1 baseline (2026-12-14) | AMD-Engine latest (2026-12-17) |
|---|---|---|---|
| decode, short prompt | ~79 t/s | 235 t/s | **329.7 t/s** (copy 1307, MTP) |
| decode, long prompt | 86 t/s | 245 t/s | **338.5 t/s** (long 19.5K, MTP) |
| decode, 256K context | infeasible (OOM) | 270 t/s | **279.0 t/s** (261632+512, MTP) |
| prefill, long prompt | ~1900 t/s | 5099 t/s | **5356.9 t/s** |
| VRAM used | 24486 MB (99.7%), 74 MB free | 22834 MB (93.0%) | **22738 MB (92.6%), 1822 MB free** |
| ctx ceiling | 128K | 256K | 256K (max prompt 262143) |

Note: llama.cpp figures are from the same host's earlier production deployment (tutorial §1/§13); its 256K config required CPU expert offload and still OOM'd at full load.

## 4. Version deltas (attribution)

| Change | Scope | Effect | Evidence |
|---|---|---|---|
| v2 — MTP hnorm full-width RMSNorm fix | engine kernel `mtp_in.comp` | prefill **+16.5%** (see workload caveat below); greedy output consistency 10/10 unchanged | `docs/upgrade-records/`, patch in `server/patches/` |
| v3 — Mesa 26.3.2 SO swap | driver only, **no engine source change** | decode **+5.3–8.1%** (A/B/A, spread 0.09%) | `docs/upgrade-records/mesa-2632-*.md`; ISA: `global_load_b32` −24.2% |
| `PF_GEMM_AHEAD=4` experiment | engine env flag | decode **−1.7%** (occupancy halved) → rejected, production stays AHEAD=0 | `docs/upgrade-records/amd-engine-v3-upgrade-complete.md` §7 |

### ⚠️ v2 workload caveat (corrected 2026-12-19)

The v2 validation case labeled "20K" in `docs/upgrade-records/` actually ran a
**6040-token prompt with 77 output tokens** (verified against archived
`bench-v2-post-fix/bench-after.json`: `prompt_tokens: 6040, completion_tokens: 77`).
The post-fix numbers (prefill 5071 t/s, wall 1488 ms ≈ TTFT 1199.7 ms + decode) are
traceable to that archive. However:

- The pre-fix "20K" baseline numbers (prefill 4352 t/s, wall 19243 ms) are **not found
  in any archived raw data** on the host.
- The "**−23% wall time**" claim is therefore **retracted** and must not be used
  in promotional material.
- The "+16.5% prefill" figure should be read as "on a 6040-token workload", not 20K.

## 5. Experiment registry (unified A/B records)

All A/B experiments, with the variable that was actually changed:

| ID | Variable changed | Mesa | AHEAD | Workload | Seeds | Result | Conclusion |
|---|---|---|---|---|---|---|---|
| EXP-001 | Mesa 26.2.4 → 26.3.2 | 26.2.4 vs 26.3.2 | 0 (default) | copy prompt (1307 tok) | 3, A/B/A | decode 302.8 → 318.9 (+5.3%), prefill 5220 → 5463 (+4.6%), spread 0.09% | Mesa upgrade adopted |
| EXP-002 | Mesa 26.2.4 → 26.3.2 **under AHEAD=4** | 26.2.4 vs 26.3.2 | 4 | copy prompt | 3 | decode 302.4 → 326.9 (+8.1%) | This is a **Mesa comparison at AHEAD=4**, NOT an AHEAD=0-vs-4 comparison |
| EXP-003 | `PF_GEMM_AHEAD` 0 → 4 → 0 | 26.2.4 (fixed) | 0 vs 4 vs 0 | long prompt (19.5K tok) | 5, A/B/A | decode 324.2 → 318.8 → 318.9 (**−1.7%** at AHEAD=4); VGPR 48→96, no spills, occupancy halved | AHEAD=4 rejected; production stays AHEAD=0 |
| EXP-004 | v2 MTP hnorm fix on/off | 26.2.4 | 0 | 6040-token case (mislabeled "20K") | greedy 10 prompts | prefill 4352 → 5071 (+16.5%, pre-fix value unarchived); greedy 10/10 identical | Fix adopted; wall-time claim retracted (see §4 caveat) |

Note: performance gains of MTP, xtx-sparse, and Mesa are **not additive** —
interaction effects exist; only controlled single-variable experiments are
listed above. A plain spec=0 baseline is still missing (see §2).

## 6. VRAM under production load

| Item | Value |
|---|---|
| USED_VRAM | 22738 MB |
| FREE_VRAM | 1822 MB |
| Utilization | 92.6% of 24560 MB |
| Config | ctx 262144, kv q8, spec 2, mmproj-BF16 loaded, image tokens 1024 |

## 7. Reproduction

See [REPRODUCE.md](REPRODUCE.md) for the independent re-test guide. When reporting your own numbers, please include: GPU model, Mesa version (and whether the SO was swapped), engine commit, `--spec` setting, prompt size, seed count, and draft acceptance if available.

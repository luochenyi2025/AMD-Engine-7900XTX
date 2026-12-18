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

## 2. Plain autoregressive decode (spec=0) — EXP-005 measured

Benchmarked 2026-12-19 on the same stack, by stopping the production engine, launching
an **identical** cmdline with only `--spec 0` changed, benching copy + long (5 seeds each),
then restoring production to `--spec 2`. Verifications: `draft_submit=0`, `draft_wait=0`,
accept rate `0/0`, greedy consistency 10/10 with spec=1 and spec=2. Full MTP attribution
and raw data in `docs/releases/v1.0.0-benchmark-validation.md §2` and `benchmark/EXP-005-spec-zero-baseline/raw/`.

| workload | prompt tok | **decode tok/s** | prefill tok/s | TTFT |
|---|---|---|---|---|
| copy (short) | 1307 | **208.8** | 5475.4 | 245.0 ms |
| long (mid)   | 19505 | **198.4** | 5287.9 | 3695.3 ms |

**MTP contribution (spec=2 vs spec=0)**: copy **+54.2%**, long **+68.9%**. Single-step
`--spec 1` already delivers ~70% of the total MTP gain. Prefill and TTFT show no meaningful
difference between spec settings (Δ < 4%), confirming that MTP affects decode only.

⚠️ These spec=0 numbers are for **copy + long (19.5K)** workloads. spec=0 decode at
128K/192K/~250K has **not** been measured — a second production stop-and-restart cycle would
be required, and is deferred. Do not linearly extrapolate the 68.9% MTP gain to ~250K.

## 3. Context ladder 64K → ~250K — EXP-006 measured (production spec=2, 2026-12-19)

Four tier prompts built from `long250k.txt` via binary search byte-prefix slicing, each
tier token-counted by `amd-engine render` and verified `prompt_n < 262144`. Bench-run
against the **running production instance** (no restart, production healthy throughout).
Full report in `docs/releases/v1.0.0-benchmark-validation.md §3`.

> **Naming convention**: top tier is `long250k.txt` full = **249,978 tokens** (≈250K), not
> the 262,144 "256K ctx ceiling" which is unusable (HTTP 400 contract). Do not confuse
> 249,978 with the ctx limit.

| Tier | prompt tok (verified) | output | prefill tok/s | decode tok/s | TTFT | draft accept | Peak VRAM |
|---|---|---|---|---|---|---|---|
| **64K**  | 65536  | 512 | 5219 | 308.1 | 12566 ms | 0.735 | 22732 MB |
| **128K** | 131072 | 512 | 5038 | 297.8 | 26026 ms | 0.841 | 22749 MB |
| **192K** | 196608 | 512 | 4634 | 286.5 | 42435 ms | 0.855 | 22749 MB |
| **~250K** | 249978 | 512 | 4116 | 268.6 | 60747 ms | 0.815 | 22750 MB |

Context-scaling (relative to 64K): prefill −3.5% → −21.1% (near-linear), decode −3.4% → −12.8%
(milder than prefill — hypothesised MTP absorbed KV-cache cost, but **unproven**: spec=0 long-context
run needed for causal attribution), TTFT grows roughly linearly with prompt length. No cliff, no OOM,
no engine device-lost observed across the four tiers. VRAM stays flat ~22.7 GB (KV q8 budget,
1.8 GB headroom).

~250K tier uses `long250k.txt` (249,978 tokens), which is **slightly shorter** than the original
2026-12-17 baseline `full262k_512out.txt` (261,632 tokens). Directionally, both runs agree
(prefill 4116 vs 4403, decode 269 vs 279, TTFT 60.7s vs 59.4s — within seed + prompt-n noise).

## 4. Baseline comparison — llama.cpp (HIP/ROCm, fast profile)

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
| EXP-005 | `--spec` 0 → 1 → 2 (MTP attribution) | 26.3.2 (fixed) | 0 (engine env flag; MTP is per-request `--spec`) | copy 1307 + long 19.5K | 5 seeds each + greedy 10 prompts | decode spec0→spec2: copy 208.8→322.1 (+54.2%), long 198.4→335.0 (+68.9%); prefill flat; greedy 10/10 across all specs; spec=0 verified (draft_submit=0, accept 0/0) | MTP fully quantified; v1.0.0-blocking gap closed |
| EXP-006 | context ladder 64K → 128K → 192K → 256K (real measurements) | 26.3.2 | 0 | 65536 / 131072 / 196608 / 249978 token prompts, each rendered-counted | 3 seeds per tier (spec=2 production instance) | prefill 5219→4116 (−21.1% rel 64K, near-linear); decode 308→269 (−12.8%); TTFT 12.6s→60.7s; no cliff, no OOM; 256K re-check vs 2026-12-17 baseline directionally consistent | 128K / 192K / 64K / 256K independent validation; v1.0.0-blocking gap closed |

Note: performance gains of MTP, xtx-sparse, and Mesa are **not additive** —
interaction effects exist; only controlled single-variable experiments are
listed above. Contexts of MTP contribution **at 128K/192K/256K (spec=0 long-context)**
remain UNKNOWN — EXP-005 ran only copy + long-19.5K, not the full ladder in spec=0.

## 6. VRAM under production load

| Item | Value |
|---|---|
| USED_VRAM | 22738 MB |
| FREE_VRAM | 1822 MB |
| Utilization | 92.6% of 24560 MB |
| Config | ctx 262144, kv q8, spec 2, mmproj-BF16 loaded, image tokens 1024 |

## 7. Reproduction

See [REPRODUCE.md](REPRODUCE.md) for the independent re-test guide. When reporting your own numbers, please include: GPU model, Mesa version (and whether the SO was swapped), engine commit, `--spec` setting, prompt size, seed count, and draft acceptance if available.

# Project Decisions — 2026-12-19

Context: After v1.0.0 release + EXP-005/EXP-006 batch-2 execution, the team agreed
to enter a **low-cost maintenance phase**. These decisions are recorded explicitly
so that anyone re-opening the repo can understand what was intentionally deferred.

| Item | Decision | Rationale | Status |
|---|---|---|---|
| v1.0.0 Release | **Keep as-is**; do NOT rewrite or amend the v1.0.0 tag | A release tag freezes history; post-release updates go to `main`, not into the tag | Frozen |
| v3.0 tag | **Never move** | Historical artifact; protected by convention in `PROJECT.md` | Protected |
| Mesa / ROCm / Vulkan driver | **Freeze**; no upgrades without explicit change-control PR | Driver changes invalidate every MTP/benchmark attribution; only documented "SO swap" path allowed and requires new experiment ID | Frozen |
| AMD-Engine rebuild | **Do not trigger**; no new binaries unless benchmark attribution demands | Compile drift would hide real gains from driver or prompt changes | Frozen |
| 24h Soak Test | **Defer indefinitely** | Production serves real traffic; GPU cost + production risk > additional evidence at this stage; "long-term stability NOT validated" stays in release-notes boundaries | Deferred |
| Vision long-context (128K+ stacking) | **Deferred** | All EXP-005/006 runs are text-only; mmproj loaded but not exercised; needs multi-image benchmark spec | Deferred |
| spec=0 long-context bench (128K/192K/~250K) | **Open; requires second prod stop→spec0→restore cycle** | Only copy + long (19.5K) run in spec=0; the "MTP absorbs KV-cache cost" hypothesis at ~250K is currently **unproven** | Open |
| Other GPUs (7900 GRE / 7900 XT / 7800 XT) | **Deferred** until port work; do not claim "RX 7900 family validated" | EXP-005/006 only on gfx1100 (RX 7900 XTX); downstream ports must re-run the full ladder | Deferred |
| Production service | **Keep running**; only stop via an explicit L3-approved experiment script | No auto-stop allowed without human review + backup evidence | Running |
| Token/PAT security | **Never embed PAT in scripts, git, history, logs, or chat**; rotate on exposure; SSH keys preferred | `push-final.sh` v1 (2026-12-19) inline PAT was surfaced to agent logging → old PAT must be replaced immediately; every future push script must read token from `~/.config/amd-engine/push-token` (chmod 600) or use `gh auth` | Enforced |
| Skill automation | **Create** but under L0–L5 permission model (see SKILL.md) | Reject any plan that auto-moves tags, auto-pushes without diff-review, or auto-stops production | Enforced |
| Benchmark attribution | **Continue to be single-variable**; no interaction claims without EXP-00N | Non-additivity of MTP × Mesa × xtx-sparse known; cross-factor studies require new planned experiments | Enforced |
| Prompt construction | **Always token-counted by `amd-engine render`**; never byte-length guessed | Binary search + "NNNN tokens:" line is canonical; `~250K` naming reflects 249,978 actual tokens, not the ctx ceiling | Enforced |

## Security guardrails (non-negotiable)

1. Never force-push. Every published branch must be fast-forward only.
2. Never move, delete, or overwrite a git tag. Protected: `v3.0`, `v1.0.0`.
3. Never auto-invoke commands that stop a running production engine. Only scripts with a clear
   header `# PERMISSION=L3` may do that, and only after a human reads the script contents.
4. Never auto-commit anything that contains a PAT, sudo password, API key, or username.
   The repo pre-push hook should run a scan. (To add later.)
5. Every GPU bench run must have a unique `EXP-NNN` plan file under `benchmark/EXP-*` before starting.
   Plan files declare: what changes, what stays the same, rollback procedure, who approved.
6. All raw data (JSONL, CSV, env.txt) is considered ground truth. Reports derive from those
   files; never invent numbers to fill gaps.

## Definition of "Done" for an experiment

An experiment is done only when **all** of the following exist in the repo:

- `benchmark/EXP-NNN-*/PLAN.md` (what was supposed to happen, who approved)
- All raw data under `benchmark/EXP-NNN-*/raw/` (JSONL rows, amd-smi CSVs, env.txt,
  server logs, prompt files)
- `docs/BENCHMARKS.md` experiment registry row updated with the result
- `docs/releases/v1.0.0-benchmark-validation.md` updated if the result changes a conclusion
- One commit message that references the experiment ID

A test run without any of these is **not** part of the project's evidence trail.

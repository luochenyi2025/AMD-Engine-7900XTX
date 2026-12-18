# Engine Source Snapshot — Provenance

This directory is a **vendored source snapshot** of the inference engine used in production
on this project's RX 7900 XTX host.

| Item | Value |
|---|---|
| Upstream | originally `AMD-Engine/AMD-Engine`, now moved/renamed to **https://github.com/Maggus407/Crimson** (2026-12-19) |
| Snapshot commit | `1b1182e` — "fix: MTP hnorm full-width RMSNorm (b13005 #33778) - Vulkan kernel only" |
| Branch | `fix/mtp-hnorm-fullwidth` (v1 rollback point: `33151a4`) |
| Extracted | `git archive 1b1182e` from the production host's clone |
| Sanitization | `proxy.py` credentials replaced with `<YOUR_API_KEY>` / `<YOUR_PASSWORD>` placeholders |
| Removed | runtime logs only (`serve.log`, `serve.err.log`, `rollback.log`) |

## Why vendored here

- The original upstream repo location no longer resolves, and upstream **Crimson master does
  not contain** the `1b1182e` MTP hnorm fix (verified 2026-12-19).
- This snapshot preserves the exact source that produced the benchmarks in
  `docs/BENCHMARKS.md`, so results remain reproducible independently of upstream changes.

## Build

```bash
cargo build --release --features engine/xtx-sparse
```

Run with the production config documented in `docs/REPRODUCE.md` §4.

> License: this snapshot is provided for reference/reproduction of the documented
> results; upstream licensing terms apply to the engine code.

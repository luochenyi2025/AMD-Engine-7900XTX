# Independent Re-Test Guide — RX 7900 XTX

Goal: let another 7900 XTX owner reproduce (or falsify) the benchmark results in `docs/BENCHMARKS.md`.

## 1. Hardware / software prerequisites

| Item | Required | Check |
|---|---|---|
| GPU | RX 7900 XTX (gfx1100) | `lspci | grep -i vga` |
| VRAM | 24GB, Resizable BAR recommended | `amd-smi metric -m -g 0` |
| OS | Ubuntu 26.04 (other distros untested) | — |
| Mesa | 26.2.4 (apt) is the minimum; 26.3.2 SO swap optional | `vulkaninfo --summary` |
| Vulkan ext | `VK_KHR_cooperative_matrix` rev ≥2 **required** | see below |
| RAM | 32GB (16GB may fail to hold PLE engram host cache) | `free -h` |
| Rust | stable toolchain (rustup) | `rustc --version` |
| glslang | ≥16.2 (`glslang-tools`) | `glslangValidator --version` |

Cooperative matrix check:

```bash
vulkaninfo --json | python3 -c "
import sys, json
d = json.load(sys.stdin)
for e in d.get('extensions', []):
    if 'cooperative_matrix' in e.get('name', ''):
        print(e['name'], 'rev', e.get('specVersion'))
"
```

## 2. Build the engine

> **Upstream moved**: the engine repo was renamed/moved to **https://github.com/Maggus407/Crimson**
> (old `AMD-Engine/AMD-Engine` URL no longer resolves, as of 2026-12-19).
> Note: our production commit `1b1182e` (MTP hnorm fix) is **not** in upstream Crimson master —
> if you need it, apply `server/patches/v2-mtp-hnorm-fix-code.patch` (written against
> `33151a4..1b1182e`; may need conflict resolution on newer master).

```bash
git clone https://github.com/Maggus407/Crimson.git
cd Crimson
cargo build --release --features engine/xtx-sparse
```

Optional (v2 fix not in upstream master): apply `server/patches/v2-mtp-hnorm-fix-code.patch`.

## 3. Model

Qwen4-35B-A3B-UD-IQ4_XS (dual-shard GGUF, ~31GB total) + `mmproj-BF16.gguf` vision tower.
Verify shard-1 contains `qwen4exp.ple.*` metadata and shard-2 contains `per_layer_token_embd` + MTP tensors (`strings ... | grep`).

## 4. Start the server (production config)

```bash
export AMD_ENGINE_MODEL=/path/to/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
./target/release/amd-engine-server \
  --host 127.0.0.1 --port 18796 \
  --ctx 262144 --kv q8 --park 0 --host-cache-budget 8 --spec 2 \
  --mmproj /path/to/mmproj-BF16.gguf \
  --image-min-tokens 1024 --image-max-tokens 1024 --vision-reserve 256
```

Wait for `curl -s http://127.0.0.1:18796/health` to report `"loaded":true` (model preload can take tens of seconds).

## 5. Benchmark

```bash
./target/release/bench-endpoint \
  --url http://127.0.0.1:18796 --model amd-engine \
  --prompts <copy|long|path-to-prompt-file> \
  --n 256 --seeds 3 --no-warmup --out results.jsonl
```

Parse medians from the JSONL (`type=row` records: `tok_s`, `prompt_tps`, `ttft_ms`, `timings.*`). Helper scripts: `scripts/perf_throughput.py`, `scripts/parse-bench.py`.

### Expected results (median, this host)

| Scenario | prompt | prefill tok/s | decode tok/s (MTP) | TTFT |
|---|---|---|---|---|
| copy | 1307 | ~5529 | ~330 | ~0.24 s |
| long | 19505 | ~5357 | ~338 | ~3.6 s |
| full context | 261632 (+512 out) | ~4403 | ~279 | ~59 s |

Full-context prompt construction: total rendered tokens must be **< 262144**; 261632 + 512 output is a safe load. `scripts/make-full-ctx.py` and `scripts/run-full-ctx-decode.py` show how to build and verify prompts with `amd-engine render` token counting.

## 6. Optional: ISA-level verification (Mesa 26.3.2 claim)

Start the server with `RADV_DEBUG=shaderstats,cs,asm` **on the server side** and inspect stderr for per-kernel VGPR/LDS/`global_load_b32` counts. Compare 26.2.4 vs 26.3.2 SO. See `docs/upgrade-records/mesa-2632-isa-diff.md` for the reference method and expected deltas (`global_load_b32` −24.2%).

## 7. Gotchas

- **CRLF**: shell scripts edited on Windows must be converted to LF (`dos2unix`) before running.
- **Prompt limit**: exactly-262144-token prompts are rejected (400). Keep prompt < n_ctx.
- **VRAM**: two engine instances cannot coexist in 24GB (~20GB each). A/B testing requires stopping the first instance.
- **First request after start** is slow if `--preload` is not used; health `loaded:false` means still loading, not crashed.
- **sudo**: scripts in this repo use `<YOUR_PASSWORD>` placeholders — substitute locally, never commit.

## 8. Report format

When sharing results, please report: GPU model, Mesa version + whether SO was swapped, engine commit, `--spec`, prompt sizes, seeds, medians, draft acceptance (if shown), VRAM used/free, and any deviations. Issues and PRs welcome at https://github.com/luochenyi2025/AMD-Engine-7900XTX.

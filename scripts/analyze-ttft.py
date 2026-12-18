#!/usr/bin/env python3
"""Deep TTFT + prompt analysis."""
import json, pathlib

ROOT = pathlib.Path.home() / "AMD-Engine" / "bench" / "results"

for f in sorted(ROOT.glob("*.jsonl")):
    rows = []
    for ln in f.read_text(errors="replace").splitlines():
        ln = ln.strip()
        if not ln: continue
        try: o = json.loads(ln)
        except: continue
        if o.get("type") == "row": rows.append(o)
    if not rows: continue

    print(f"\n## {f.name}")
    for i, r in enumerate(rows[:3]):  # show first 3 rows
        # key fields
        prompt_n = r.get("prompt_n") or r.get("prompt_tokens") or "?"
        ttft = r.get("ttft_ms")
        tok_s = r.get("tok_s")
        prompt_tps = r.get("prompt_tps")
        round_ms = r.get("round_ms")
        out_n = r.get("completion_tokens") or r.get("output_n") or r.get("predicted_n") or "?"
        draft_acc = r.get("draft_acceptance") or "?"

        # Calculate implied prefill time: ttft ≈ prompt_n / prefill_tps * 1000
        implied_prefill_ms = None
        if isinstance(prompt_n, (int, float)) and isinstance(prompt_tps, (int, float)) and prompt_tps > 0:
            implied_prefill_ms = prompt_n / prompt_tps * 1000

        print(f"  seed{i}: prompt_n={prompt_n} out_n={out_n} ttft_ms={ttft} round_ms={round_ms}")
        print(f"    decode_tok_s={tok_s} prefill_tok_s={prompt_tps} draft_acc={draft_acc}")
        if implied_prefill_ms:
            print(f"    → implied prefill_ms = {prompt_n}/{prompt_tps}*1000 = {implied_prefill_ms:.1f}ms")
            if isinstance(ttft, (int, float)):
                print(f"    → overhead (ttft - prefill) = {ttft - implied_prefill_ms:.1f}ms")

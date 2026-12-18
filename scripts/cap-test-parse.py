#!/usr/bin/env python3
import json, statistics

for name, path in [("copy", "/home/luochenyi/cap-test-copy.jsonl"),
                   ("long", "/home/luochenyi/cap-test-long.jsonl")]:
    rows = []
    with open(path, encoding="utf-8") as f:
        for line in f:
            o = json.loads(line)
            if o.get("type") == "row":
                rows.append(o)
    if not rows:
        print(name, "no rows"); continue
    dec = [r["tok_s"] for r in rows]
    pref = [r["prompt_tps"] for r in rows]
    pt = [r["timings"]["prompt_ms"] / 1000 for r in rows]
    dt = [r["timings"]["predicted_ms"] / 1000 for r in rows]
    ttft = [r["ttft_ms"] for r in rows]
    print(f"[{name}] seeds={len(rows)} prompt_n={rows[0]['prompt_n']} predicted_n={rows[0]['predicted_n']}")
    print(f"  prefill_tps median={statistics.median(pref):.2f}  prefill_time median={statistics.median(pt):.4f}s")
    print(f"  decode_tps  median={statistics.median(dec):.2f}  decode_time  median={statistics.median(dt):.4f}s")
    print(f"  TTFT median={statistics.median(ttft):.1f}ms  decode_time/token={statistics.median(dt)/rows[0]['predicted_n']*1000:.3f}ms")
    if name == "long":
        perf = {
            "source": "cap-test-long.jsonl (live run 2026-12-17)",
            "prefill_tokens": rows[0]["prompt_n"],
            "prefill_time": round(statistics.median(pt), 4),
            "decode_tokens": rows[0]["predicted_n"],
            "decode_time": round(statistics.median(dt), 4),
        }
        with open("/home/luochenyi/perf-log.json", "w", encoding="utf-8") as f:
            json.dump(perf, f, ensure_ascii=False, indent=2)
        print("  -> /home/luochenyi/perf-log.json:", json.dumps(perf, ensure_ascii=False))

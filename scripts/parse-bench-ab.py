#!/usr/bin/env python3
"""汇总 bench JSONL + 对比 ISA log，输出 CSV + 控制台对比表"""
import json, os, glob, re, sys
LOGDIR = sys.argv[1] if len(sys.argv) > 1 else "/home/luochenyi/mesa2632-bench-logs"

results = {}
for jf in sorted(glob.glob(f"{LOGDIR}/*.jsonl")):
    tag = os.path.basename(jf).replace(".jsonl", "")
    rows = []
    with open(jf) as f:
        for line in f:
            line = line.strip()
            if not line: continue
            try: rows.append(json.loads(line))
            except: pass
    seed_rows = [r for r in rows if r.get("type") == "row"]
    sum_row = next((r for r in rows if r.get("type") == "summary"), None)

    if not seed_rows:
        print(f"[WARN] {tag}: 无 row 数据")
        continue

    def pct(vals, p):
        vals = sorted(vals)
        return vals[min(len(vals)-1, int(len(vals)*p))]

    ts_decode = [r.get("tok_s_decode", r.get("tok_s", 0)) for r in seed_rows]
    ts_prefill = [r.get("tok_s_prefill", r.get("prompt_tps", 0)) for r in seed_rows]
    ttfts = [r.get("ttft_ms", 0) for r in seed_rows]
    rounds = [r.get("round_ms", 0) for r in seed_rows]
    draft_accept = None
    for r in seed_rows:
        da = r.get("draft_accept", r.get("draft_accept_rate"))
        if da is not None: draft_accept = da; break

    results[tag] = {
        "decode_med": pct(ts_decode, 0.5),
        "decode_p10": pct(ts_decode, 0.1),
        "decode_p90": pct(ts_decode, 0.9),
        "prefill_med": pct(ts_prefill, 0.5),
        "prefill_p10": pct(ts_prefill, 0.1),
        "prefill_p90": pct(ts_prefill, 0.9),
        "ttft_med": pct(ttfts, 0.5),
        "ttft_p90": pct(ttfts, 0.9),
        "round_med": pct(rounds, 0.5),
        "draft_accept": draft_accept,
        "n": len(seed_rows)
    }

print(f"\n{'TAG':<25} {'N':>3} {'decode_med':>11} {'prefill_med':>11} {'ttft_med':>10} {'round_med':>10} {'d_accept':>8}")
print("-" * 85)
for tag, v in sorted(results.items()):
    print(f"{tag:<25} {v['n']:>3} {v['decode_med']:>11.1f} {v['prefill_med']:>11.1f} {v['ttft_med']:>10.1f} {v['round_med']:>10.2f} {str(v['draft_accept']):>8}")

print("\n=== 成对对比 ===")
# 配对：A*-2624 vs B*-2632 同 AHEAD
pairs = [("A1-2624-AHEAD0", "B1-2632-AHEAD0"), ("A2-2624-AHEAD4", "B2-2632-AHEAD4"), ("A3-2624-AHEAD0", "B3-2632-AHEAD0")]
for a, b in pairs:
    if a not in results or b not in results: continue
    av, bv = results[a], results[b]
    d_d = (bv["decode_med"] / av["decode_med"] - 1) * 100
    d_p = (bv["prefill_med"] / av["prefill_med"] - 1) * 100
    d_t = (bv["ttft_med"] / av["ttft_med"] - 1) * 100
    d_r = (bv["round_med"] / av["round_med"] - 1) * 100
    print(f"  {a} vs {b}:")
    print(f"    decode  {av['decode_med']:.1f} → {bv['decode_med']:.1f}  ({d_d:+.1f}%)")
    print(f"    prefill {av['prefill_med']:.1f} → {bv['prefill_med']:.1f}  ({d_p:+.1f}%)")
    print(f"    ttft    {av['ttft_med']:.1f} → {bv['ttft_med']:.1f} ms  ({d_t:+.1f}%)")
    print(f"    round   {av['round_med']:.2f} → {bv['round_med']:.2f} ms  ({d_r:+.1f}%)")

# 输出 CSV
csv_path = f"{LOGDIR}/bench-summary.csv"
with open(csv_path, "w") as f:
    f.write("tag,n,decode_med,decode_p10,decode_p90,prefill_med,prefill_p10,prefill_p90,ttft_med,ttft_p90,round_med,draft_accept\n")
    for tag, v in sorted(results.items()):
        f.write(f"{tag},{v['n']},{v['decode_med']:.2f},{v['decode_p10']:.2f},{v['decode_p90']:.2f},{v['prefill_med']:.2f},{v['prefill_p10']:.2f},{v['prefill_p90']:.2f},{v['ttft_med']:.2f},{v['ttft_p90']:.2f},{v['round_med']:.2f},{v['draft_accept']}\n")
print(f"\nCSV written: {csv_path}")

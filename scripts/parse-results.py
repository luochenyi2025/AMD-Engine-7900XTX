#!/usr/bin/env python3
"""Parse 6 bench JSONLs, output tok/s comparison table + CSV."""
import json, os, statistics

LOGDIR = os.path.expanduser("~/mesa2632-bench-logs")
TAGS = [
    ("A1", "A1-2624-AHEAD0", 0, "26.2.4"),
    ("B1", "B1-2632-AHEAD0", 0, "26.3.2"),
    ("B2", "B2-2632-AHEAD4", 4, "26.3.2"),
    ("A2", "A2-2624-AHEAD4", 4, "26.2.4"),
    ("A3", "A3-2624-AHEAD0", 0, "26.2.4"),
    ("B3", "B3-2632-AHEAD0", 0, "26.3.2"),
]

def pct(a, p):
    a = sorted(a)
    return a[min(int(len(a) * p / 100), len(a) - 1)]

print(f"{'tag':<6} {'ver':<8} {'AHEAD':<6} {'dec_med':>10} {'dec_p10':>10} {'dec_p90':>10} {'pref_med':>10} {'pref_p10':>10} {'pref_p90':>10} {'n':>4}")
print("-" * 100)

rows = {}
for short, fname, ahead, ver in TAGS:
    path = os.path.join(LOGDIR, fname + ".jsonl")
    if not os.path.exists(path):
        print(f"{short} MISSING"); continue
    dec_tok, pref_tok = [], []
    with open(path) as fh:
        for line in fh:
            obj = json.loads(line)
            if obj.get("type") == "row":
                dec_tok.append(obj.get("tok_s", 0))
                pref_tok.append(obj.get("prompt_tps", 0))
    if not dec_tok:
        print(f"{short} no row data"); continue
    dmed = statistics.median(dec_tok)
    pmed = statistics.median(pref_tok)
    rows[short] = dict(ver=ver, ahead=ahead, dmed=dmed, dp10=pct(dec_tok,10), dp90=pct(dec_tok,90), pmed=pmed, pp10=pct(pref_tok,10), pp90=pct(pref_tok,90), n=len(dec_tok))
    print(f"{short:<6} {ver:<8} {ahead:<6} {dmed:>10.1f} {rows[short]['dp10']:>10.1f} {rows[short]['dp90']:>10.1f} {pmed:>10.1f} {rows[short]['pp10']:>10.1f} {rows[short]['pp90']:>10.1f} {len(dec_tok):>4}")

print("\n=== AHEAD=0 A vs B (交替 A1→B1→A3→B3) ===")
a0 = [rows[k]["dmed"] for k in ["A1", "A3"] if k in rows]
b0 = [rows[k]["dmed"] for k in ["B1", "B3"] if k in rows]
if a0 and b0:
    A_avg = sum(a0)/len(a0); B_avg = sum(b0)/len(b0)
    diff = (B_avg - A_avg) / A_avg * 100
    print(f"  26.2.4 AHEAD=0 median 均值: {A_avg:.1f} tok/s (n={len(a0)} runs: A1={rows['A1']['dmed']:.1f}, A3={rows['A3']['dmed']:.1f})")
    print(f"  26.3.2 AHEAD=0 median 均值: {B_avg:.1f} tok/s (n={len(b0)} runs: B1={rows['B1']['dmed']:.1f}, B3={rows['B3']['dmed']:.1f})")
    print(f"  Δ: {diff:+.2f}%")

print("\n=== AHEAD=4 B2 vs A2 ===")
a4 = rows["A2"]["dmed"] if "A2" in rows else 0
b4 = rows["B2"]["dmed"] if "B2" in rows else 0
if a4 and b4:
    diff = (b4 - a4) / a4 * 100
    print(f"  26.2.4 AHEAD=4: {a4:.1f} tok/s")
    print(f"  26.3.2 AHEAD=4: {b4:.1f} tok/s")
    print(f"  Δ: {diff:+.2f}%")

print("\n=== 逐 seed 噪声评估（同一版本多次 run） ===")
for grp_name, keys in [("26.2.4 AHEAD=0", ["A1", "A3"]), ("26.3.2 AHEAD=0", ["B1", "B3"])]:
    vals = [rows[k]["dmed"] for k in keys]
    spread = max(vals) - min(vals)
    rel = spread / (sum(vals)/len(vals)) * 100 if vals else 0
    print(f"  {grp_name}: {vals} spread={spread:.1f} ({rel:.2f}%)")

# write CSV
outcsv = os.path.join(LOGDIR, "benchmark.csv")
with open(outcsv, "w") as f:
    f.write("tag,version,AHEAD,decode_median,decode_p10,decode_p90,prefill_median,prefill_p10,prefill_p90,n\n")
    for short, fname, ahead, ver in TAGS:
        r = rows.get(short)
        if not r: continue
        f.write(f"{short},{ver},{ahead},{r['dmed']:.2f},{r['dp10']:.2f},{r['dp90']:.2f},{r['pmed']:.2f},{r['pp10']:.2f},{r['pp90']:.2f},{r['n']}\n")
print(f"\nCSV → {outcsv}")

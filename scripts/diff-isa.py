#!/usr/bin/env python3
"""ISA diff: 解析两份 RADV_DEBUG=shaderstats,cs,asm log，比 VGPR/SGPR/LDS/Occ/WMMA/ds_*/g*_"""
import sys, os, glob, re, hashlib
LOGDIR = sys.argv[1] if len(sys.argv) > 1 else "/home/luochenyi/mesa2632-bench-logs"
PAIR = sys.argv[2:4] if len(sys.argv) > 3 else ("A1-2624-AHEAD0", "B1-2632-AHEAD0")

def parse_isa(path):
    with open(path, "r", errors="ignore") as f:
        text = f.read()
    shasum = hashlib.sha256(text.encode()).hexdigest()
    vgprs = re.findall(r'VGPR\s*=\s*(\d+)', text, re.IGNORECASE)
    sgprs = re.findall(r'SGPR\s*=\s*(\d+)', text, re.IGNORECASE)
    lds_used = re.findall(r'LDS\s*:\s*(\d+)\s*bytes', text, re.IGNORECASE)
    occ = re.findall(r'(?:Occupancy|occupancy)\s*[:=]\s*([\d.]+)', text, re.IGNORECASE)
    wave_simd = re.findall(r'(?:Wave|wave).*?(\d+)\s*per.*?SIMD', text, re.IGNORECASE)
    ds_load = text.count('ds_load')
    ds_store = text.count('ds_store')
    g_load = text.count('global_load')
    g_store = text.count('global_store')
    flat_load = text.count('flat_load')
    flat_store = text.count('flat_store')
    v_wmma = text.count('v_wmma')
    v_dot = text.count('v_dot')
    v_mac_f32 = text.count('v_mac_f32')
    s_barrier = text.count('s_barrier')
    return {
        "sha": shasum, "len_kb": len(text)/1024,
        "vgpr": [int(x) for x in vgprs],
        "sgpr": [int(x) for x in sgprs],
        "lds_bytes": [int(x) for x in lds_used],
        "occupancy": [float(x) for x in occ],
        "waves_per_simd": [int(float(x)) for x in wave_simd],
        "ds_load": ds_load, "ds_store": ds_store,
        "g_load": g_load, "g_store": g_store,
        "flat_load": flat_load, "flat_store": flat_store,
        "v_wmma": v_wmma, "v_dot": v_dot, "v_mac_f32": v_mac_f32,
        "s_barrier": s_barrier,
    }

def dist(vals):
    if not vals: return {}
    from collections import Counter
    c = Counter(vals)
    return {str(k): v for k, v in sorted(c.items())}

def compare(a_name, a, b_name, b):
    print(f"\n{'='*60}")
    print(f"ISA DIFF: {a_name} vs {b_name}")
    print(f"{'='*60}")
    print(f"size  KB: {a['len_kb']:.0f} vs {b['len_kb']:.0f}  delta {b['len_kb']-a['len_kb']:+.0f}")
    print(f"sha256  : {a['sha'][:16]}... vs {b['sha'][:16]}... {'✅ SAME' if a['sha']==b['sha'] else 'DIFF'}")

    for key, label, bigger_better in [
        ("vgpr", "VGPR 分布", "—"),
        ("lds_bytes", "LDS bytes (per kernel)", "—"),
        ("occupancy", "Occupancy (waves/SIMD)", "—"),
    ]:
        ad = dist(a[key]); bd = dist(b[key])
        if ad != bd:
            print(f"\n  {label} 分布变化:")
            print(f"    A: {dict(ad)}")
            print(f"    B: {dict(bd)}")

    for key, label in [
        ("v_wmma", "v_wmma/WMMA 指令数"),
        ("ds_load", "ds_load (LDS load)"),
        ("g_load", "global_load"),
        ("flat_load", "flat_load"),
        ("s_barrier", "s_barrier"),
        ("v_dot", "v_dot"),
        ("v_mac_f32", "v_mac_f32"),
    ]:
        av = a[key]; bv = b[key]
        if av != bv:
            print(f"  {label}: {av} → {bv}  ({bv-av:+.0f})")

a_path = f"{LOGDIR}/{PAIR[0]}.isa.log"
b_path = f"{LOGDIR}/{PAIR[1]}.isa.log"
if not (os.path.exists(a_path) and os.path.exists(b_path)):
    print(f"ISA log 缺失: {a_path} / {b_path}")
    sys.exit(1)

a = parse_isa(a_path)
b = parse_isa(b_path)
compare(PAIR[0], a, PAIR[1], b)

# 也对比 AHEAD=4 版本
for pair in [("A2-2624-AHEAD4", "B2-2632-AHEAD4"), ("A1-2624-AHEAD0", "A3-2624-AHEAD0")]:
    p1, p2 = pair
    p1p, p2p = f"{LOGDIR}/{p1}.isa.log", f"{LOGDIR}/{p2}.isa.log"
    if os.path.exists(p1p) and os.path.exists(p2p):
        compare(p1, parse_isa(p1p), p2, parse_isa(p2p))

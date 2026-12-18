#!/usr/bin/env python3
"""Parse all AMD-Engine endpoint bench JSONL files."""
import json, sys, pathlib

ROOT = pathlib.Path.home() / "AMD-Engine" / "bench" / "results"

files = sorted(ROOT.glob("*.jsonl"))
print(f"=== Parse {len(files)} bench JSONL files ===")

for f in files:
    try:
        rows = []
        summary = None
        for ln in f.read_text(errors="replace").split('\n'):
            ln = ln.strip()
            if not ln: continue
            try:
                obj = json.loads(ln)
            except: continue
            t = obj.get("type")
            if t == "row": rows.append(obj)
            elif t == "summary": summary = obj
        
        print(f"\n{f.name} ({len(rows)} rows, size={f.stat().st_size}B, mtime={f.stat().st_mtime})")
        if not rows: continue
        
        # Extract metric types
        for key in ["tok_s", "prompt_tps", "round_ms", "ttft_ms"]:
            vals = [r for r in rows if key in r]
            if not vals: continue
            numbers = [r[key] if isinstance(r[key], (int,float)) else r[key].get("median",0) for r in vals]
            numbers = [float(n) for n in numbers]
            if not numbers: continue
            mn = min(numbers); mx = max(numbers); med = sorted(numbers)[len(numbers)//2]
            p10 = sorted(numbers)[max(0, int(len(numbers)*0.1))]
            p90 = sorted(numbers)[min(len(numbers)-1, int(len(numbers)*0.9))]
            label = {
                "tok_s": "decode tok/s",
                "prompt_tps": "prefill tok/s", 
                "round_ms": "round ms",
                "ttft_ms": "ttft ms",
            }.get(key, key)
            print(f"  {label}: min={mn:.1f} p10={p10:.1f} med={med:.1f} p90={p90:.1f} max={mx:.1f}")

        # Draft acceptance
        draft = [r for r in rows if "draft_acceptance" in r and r["draft_acceptance"]]
        if draft:
            vals = [r["draft_acceptance"] for r in draft]
            print(f"  draft_acceptance: avg={sum(vals)/len(vals)*100:.1f}%")
    except Exception as e:
        print(f"  ERROR: {e}")

# Also look for any old/non-endpoint bench
print(f"\n=== Other bench files ===")
import subprocess
result = subprocess.run(["find", str(pathlib.Path.home()), "-maxdepth", "3", "-name", "*bench*", "-o", "-name", "*baseline*"],
                       capture_output=True, text=True)
print(result.stdout[:2000])

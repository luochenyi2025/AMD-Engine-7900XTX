#!/bin/bash
# Gather ALL bench results for v3 upgrade record + v2 vs v3 comparison

set +e

echo "===== SERVER: 192.168.31.200 bench results inventory ====="
date -Iseconds

echo ""
echo "--- 1. AMD-Engine bench results (all JSONL) ---"
find /home/luochenyi -name '*.jsonl' -path '*/bench/results/*' -o -name 'bench-*.jsonl' 2>/dev/null | sort
find /home/luochenyi -name '*baseline*' -o -name '*spike*' -o -name '*bench*' 2>/dev/null | grep -v '.log$' | grep -v '.sh$' | head -30

echo ""
echo "--- 2. AMD-Engine commit + Mesa version ---"
cd /home/luochenyi/AMD-Engine && git log --oneline -3 2>/dev/null
echo "Mesa:"
dpkg-query -W -f='${Package}=${Version}\n' 'mesa-vulkan-drivers' 'libgl1-mesa-dri' 2>/dev/null

echo ""
echo "--- 3. ALL AMD-Engine / RADV related logs ---"
ls -lt /home/luochenyi/logs/ 2>/dev/null | head -30
ls -lt /home/luochenyi/AMD-Engine/bench/results/ 2>/dev/null | head -30

echo ""
echo "--- 4. D1.5 spike TFLOPS (v2 baseline production benchmark) ---"
# From D1.5 deliverables
echo "D1.5 spike_gemm_vs_engine_gemm: see D1.5-deliverables/spike-baseline.csv"

echo ""
echo "--- 5. Find all old RADV logs (v2 Mesa 26.0.8 era) ---"
find /home/luochenyi/logs -name '*isa*' -o -name '*radv*' -o -name '*prod*' -o -name 'd2*' 2>/dev/null | sort

echo ""
echo "--- 6. v3 all production bench results (recent .jsonl) ---"
cd /home/luochenyi/AMD-Engine/bench/results 2>/dev/null && ls -laS 2>/dev/null | head -20
find /home/luochenyi -name 'endpoint-b*.jsonl' -o -name '*bench*.jsonl' 2>/dev/null | sort

echo ""
echo "--- 7. Parse B0 (AHEAD=0 baseline from D3-B) ---"
if [ -f /home/luochenyi/AMD-Engine/bench/results/endpoint-b0-a0.jsonl ]; then
  python3 << 'PY'
import json, sys
with open("/home/luochenyi/AMD-Engine/bench/results/endpoint-b0-a0.jsonl") as f:
    rows = [json.loads(l) for l in f if '"type":"row"' in l]
    summ = [json.loads(l) for l in open("/home/luochenyi/AMD-Engine/bench/results/endpoint-b0-a0.jsonl") if '"type":"summary"' in l]
print(f"B0 AHEAD=0 baseline: {len(rows)} rows")
if summ:
    s = summ[0]
    print(f"  decode tok/s: {s['tok_s']}")
    print(f"  prefill tok/s: {s['prompt_tps']}")
    print(f"  round ms: {s['round_ms']}")
    print(f"  ttft ms: {s['ttft_ms']}")
PY
fi

echo ""
echo "--- 8. Parse B1 (AHEAD=4 from D3-B) ---"
if [ -f /home/luochenyi/AMD-Engine/bench/results/endpoint-b1-ahead4.jsonl ]; then
  python3 << 'PY'
import json, sys
with open("/home/luochenyi/AMD-Engine/bench/results/endpoint-b1-ahead4.jsonl") as f:
    rows = [json.loads(l) for l in f if '"type":"row"' in l]
    summ = [json.loads(l) for l in open("/home/luochenyi/AMD-Engine/bench/results/endpoint-b1-ahead4.jsonl") if '"type":"summary"' in l]
print(f"B1 AHEAD=4: {len(rows)} rows")
if summ:
    s = summ[0]
    print(f"  decode tok/s: {s['tok_s']}")
    print(f"  prefill tok/s: {s['prompt_tps']}")
    print(f"  round ms: {s['round_ms']}")
PY
fi

echo ""
echo "--- 9. Parse B3 (final AHEAD=0 rollback from D3-B) ---"
if [ -f /home/luochenyi/AMD-Engine/bench/results/endpoint-b3-a0-final.jsonl ]; then
  python3 << 'PY'
import json, sys
with open("/home/luochenyi/AMD-Engine/bench/results/endpoint-b3-a0-final.jsonl") as f:
    rows = [json.loads(l) for l in f if '"type":"row"' in l]
    summ = [json.loads(l) for l in open("/home/luochenyi/AMD-Engine/bench/results/endpoint-b3-a0-final.jsonl") if '"type":"summary"' in l]
print(f"B3 AHEAD=0 rollback: {len(rows)} rows")
if summ:
    s = summ[0]
    print(f"  decode tok/s: {s['tok_s']}")
    print(f"  prefill tok/s: {s['prompt_tps']}")
    print(f"  round ms: {s['round_ms']}")
PY
fi

echo ""
echo "--- 10. Any v2 production baseline bench? ---"
# Old systemd-managed service bench, prior to 2026-12-16
find /home/luochenyi -name '*.jsonl' -newer /home/luochenyi -mtime +1 2>/dev/null | head -10
ls -lt /home/luochenyi/*.jsonl /home/luochenyi/AMD-Engine/*.jsonl 2>/dev/null

echo ""
echo "--- 11. prod2624 bench log ---"
ls -lt /home/luochenyi/logs/prod2624* /home/luochenyi/logs/d2* 2>/dev/null | head -10
for f in /home/luochenyi/logs/prod2624* /home/luochenyi/logs/d2r*; do
  if [ -f "$f" ]; then
    echo ""
    echo "=== $f (size=$(stat -c%s $f)) ==="
    head -5 "$f"
  fi
done

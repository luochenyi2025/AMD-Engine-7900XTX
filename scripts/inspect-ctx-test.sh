#!/bin/bash
echo "=== health ==="
curl -s http://127.0.0.1:18796/health; echo
echo "=== workloads ==="
ls -lh /home/luochenyi/AMD-Engine/bench/workloads/ 2>/dev/null
echo "=== long.txt head ==="
head -c 300 /home/luochenyi/AMD-Engine/bench/workloads/long.txt 2>/dev/null; echo
echo "=== tokenize route? ==="
grep -rn "tokenize" /home/luochenyi/AMD-Engine/src /home/luochenyi/AMD-Engine/crates --include="*.rs" 2>/dev/null | head -20
echo "=== routes ==="
grep -rn "route(\|\.route\|/v1/" /home/luochenyi/AMD-Engine/src /home/luochenyi/AMD-Engine/crates --include="*.rs" 2>/dev/null | head -30
echo "=== bench PROTOCOL ==="
head -60 /home/luochenyi/AMD-Engine/bench/PROTOCOL.md 2>/dev/null

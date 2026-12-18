#!/bin/bash
cd /home/luochenyi/AMD-Engine
export AMD_ENGINE_MODEL=/home/luochenyi/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
echo "=== tokenize hello ==="
time (printf 'hello' | ./target/release/amd-engine tokenize | head -c 300); echo
echo "=== tokenize long250k first 200 chars ==="
time (head -c 200 bench/workloads/long250k.txt | ./target/release/amd-engine tokenize | head -c 300); echo
echo "=== render long250k timing (count only) ==="
time (python3 -c '
import json
text = open("bench/workloads/long250k.txt").read()
print(json.dumps({"messages":[{"role":"user","content":text}]}))
' | ./target/release/amd-engine render > /tmp/render-long250k.txt)
grep -oE '^[0-9]+ tokens' /tmp/render-long250k.txt | tail -1
echo "=== tokenize long250k timing ==="
time (./target/release/amd-engine tokenize < bench/workloads/long250k.txt > /tmp/tok-long250k.txt)
python3 -c '
s=open("/tmp/tok-long250k.txt").read().strip()
print("tokenize output head:", s[:120])
print("count approx:", len(s.split()))
'

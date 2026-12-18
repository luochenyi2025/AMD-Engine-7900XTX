#!/bin/bash
cd /home/luochenyi/AMD-Engine
export AMD_ENGINE_MODEL=/home/luochenyi/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
echo "=== render small ==="
printf '%s' '{"messages":[{"role":"user","content":"hello"}]}' | ./target/release/amd-engine render > /tmp/render-small.json 2>/tmp/render-small.err
echo "exit=$?"
head -c 600 /tmp/render-small.json; echo
cat /tmp/render-small.err | head -5
echo "=== tokenize long250k ==="
./target/release/amd-engine tokenize < bench/workloads/long250k.txt > /tmp/tok-long250k.txt 2>/tmp/tok-long250k.err
echo "exit=$? lines=$(wc -l < /tmp/tok-long250k.txt) err=$(head -c 200 /tmp/tok-long250k.err)"

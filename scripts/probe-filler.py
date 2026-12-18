#!/usr/bin/env python3
import subprocess, json, os
ENG = "/home/luochenyi/AMD-Engine/target/release/amd-engine"
ENV = dict(os.environ, AMD_ENGINE_MODEL="/home/luochenyi/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")

def tok_count(s):
    p = subprocess.run([ENG, "tokenize"], input=s.encode(), capture_output=True, env=ENV)
    ids = json.loads(p.stdout.decode().strip().split("\n")[-1])
    return len(ids)

def render_count(s):
    req = json.dumps({"messages": [{"role": "user", "content": s}]})
    p = subprocess.run([ENG, "render"], input=req.encode(), capture_output=True, env=ENV)
    out = p.stdout.decode()
    line = [l for l in out.splitlines() if " tokens:" in l][-1]
    return int(line.split(" tokens:")[0].strip())

base = open("/home/luochenyi/AMD-Engine/bench/workloads/long250k.txt").read()
print("base render:", render_count(base))
for unit in [" the", " a", " x", "\n", " .", " foo"]:
    c0 = tok_count(unit * 10)
    c1 = tok_count(base + unit * 10) - tok_count(base)
    print(repr(unit), "10x tokens:", c0, "delta on base:", c1)

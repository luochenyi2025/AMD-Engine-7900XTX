#!/usr/bin/env python3
import subprocess, json, os

ENG = "/home/luochenyi/AMD-Engine/target/release/amd-engine"
ENV = dict(os.environ, AMD_ENGINE_MODEL="/home/luochenyi/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
base = open("/home/luochenyi/AMD-Engine/bench/workloads/long250k.txt").read()

def render_count(s):
    req = json.dumps({"messages": [{"role": "user", "content": s}]})
    p = subprocess.run([ENG, "render"], input=req.encode(), capture_output=True, env=ENV)
    out = p.stdout.decode()
    line = [l for l in out.splitlines() if " tokens:" in l][-1]
    return int(line.split(" tokens:")[0].strip())

base_n = render_count(base)
print("base rendered tokens:", base_n)
for name, target in [("full262k_max.txt", 262143), ("full262k_exact.txt", 262144)]:
    k = target - base_n
    text = base + " the" * k
    n = render_count(text)
    path = "/home/luochenyi/" + name
    open(path, "w").write(text)
    print(name, "k=", k, "rendered=", n, "target=", target, "OK" if n == target else "MISMATCH")

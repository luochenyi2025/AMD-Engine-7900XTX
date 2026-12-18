#!/bin/bash
cd /home/luochenyi/AMD-Engine
echo "=== 测试前 health ==="
curl -s http://127.0.0.1:18796/health; echo
echo "=== [1] 发送精确 262144 token prompt（预期引擎拒绝：np >= ctx）==="
python3 - <<'PY'
import json, urllib.request, urllib.error
text = open("/home/luochenyi/full262k_exact.txt").read()
body = json.dumps({"model":"amd-engine","messages":[{"role":"user","content":text}],"max_tokens":1,"temperature":0,"stream":False}).encode()
req = urllib.request.Request("http://127.0.0.1:18796/v1/chat/completions", data=body, headers={"Content-Type":"application/json"})
try:
    with urllib.request.urlopen(req, timeout=120) as r:
        print("HTTP", r.status, r.read(500).decode(errors="replace"))
except urllib.error.HTTPError as e:
    print("HTTP", e.code, e.read(500).decode(errors="replace"))
except Exception as e:
    print("ERR", type(e).__name__, e)
PY
echo ""
echo "=== [2] 满上下文测试：262143 token prompt + 1 output（总计 262144）==="
./target/release/bench-endpoint --url http://127.0.0.1:18796 \
  --prompts /home/luochenyi/full262k_max.txt \
  --n 1 --seeds 1 --no-warmup --expect-prompt-tokens 262143 \
  --out /home/luochenyi/cap-test-262k.jsonl 2>&1 | tail -12
echo ""
echo "=== 测试后 health ==="
curl -s http://127.0.0.1:18796/health; echo
echo "=== 测试后 VRAM ==="
amd-smi metric -m -g 0 2>/dev/null | grep -E "TOTAL_VRAM|USED_VRAM|FREE_VRAM" || true

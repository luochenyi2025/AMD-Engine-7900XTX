#!/bin/bash
# 对生产服务 127.0.0.1:18796 做真实在线测试（不重启/不改动服务）
set -e
cd /home/luochenyi/AMD-Engine
echo "=== 测试前健康 ==="
curl -s http://127.0.0.1:18796/health; echo
echo "=== 测试前 VRAM ==="
amd-smi metric -m -g 0 2>/dev/null | grep -E "TOTAL_VRAM|USED_VRAM|FREE_VRAM" || true
echo ""
echo "=== [1] copy prompt 1307 tok / n=256 / 3 seeds ==="
./target/release/bench-endpoint --url http://127.0.0.1:18796 \
  --prompts copy --n 256 --seeds 3 --no-warmup \
  --out /home/luochenyi/cap-test-copy.jsonl 2>&1 | tail -8
echo ""
echo "=== [2] long prompt 19505 tok / n=256 / 3 seeds ==="
./target/release/bench-endpoint --url http://127.0.0.1:18796 \
  --prompts long --n 256 --seeds 3 --no-warmup --expect-prompt-tokens 19505 \
  --out /home/luochenyi/cap-test-long.jsonl 2>&1 | tail -8
echo ""
echo "=== 测试后健康 ==="
curl -s http://127.0.0.1:18796/health; echo

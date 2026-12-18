#!/bin/bash
# P1: 正式升级 Mesa 26.3.2 到 /usr/lib/x86_64-linux-gnu/
# 用 sudo -S 从 stdin 读密码（sshpass 已传）
set -euo pipefail

PW=<YOUR_PASSWORD>
PROD_SHA="03ba104611f1eef6f6de94e49fac00dc90711d40f937e7272e78f1328ee53e47"
NEW_SHA="7da1ab7a77458546631fd5ef35450050ded8959242363a82d8494468a0ba34d4"
B2632_LD="/opt/mesa-26.3.2/lib/x86_64-linux-gnu"

SUDO() { echo "$PW" | sudo -S -n 2>/dev/null || echo "$PW" | sudo -S "$@"; }

echo "=== 升级前验证 ==="
echo "当前 /usr/lib SO sha: $(sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so | awk '{print $1}')"

echo ""
echo "=== 1. 备份 ==="
SUDO cp /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so \
        /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so.bak-26.2.4
echo "备份 sha: $(sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so.bak-26.2.4 | awk '{print $1}')"

echo ""
echo "=== 2. 替换为 26.3.2 ==="
SUDO cp $B2632_LD/libvulkan_radeon.so /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
CUR=$(sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so | awk '{print $1}')
echo "新 SO sha: $CUR"

if [ "$CUR" = "$NEW_SHA" ]; then
  echo "✅ 替换成功！"
else
  echo "❌ 替换失败，回滚..."
  SUDO cp /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so.bak-26.2.4 \
          /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
  exit 1
fi

echo ""
echo "=== 3. 停旧生产进程（如果还在）==="
OLD_PID=$(pgrep -f "amd-engine-server.*18796" | head -1)
if [ -n "$OLD_PID" ]; then
  echo "  kill PID $OLD_PID"
  kill $OLD_PID 2>/dev/null || true
  sleep 3
  for i in $(seq 1 15); do
    if ! ps -p $OLD_PID > /dev/null 2>&1; then break; fi
    sleep 3
  done
fi
pkill -f "amd-engine-server" 2>/dev/null || true
sleep 8

echo ""
echo "=== 4. 起生产 26.3.2（默认 /usr/lib）==="
/home/luochenyi/AMD-Engine/target/release/amd-engine-server \
  --model /home/luochenyi/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf \
  --host 127.0.0.1 --port 18796 \
  --ctx 262144 --kv q8 --park 0 --host-cache-budget 8 --spec 2 \
  --mmproj /home/luochenyi/qwen4-a3b/mmproj-BF16.gguf \
  --image-min-tokens 1024 --image-max-tokens 1024 --vision-reserve 256 \
  --preload \
  > /tmp/prod-2632.log 2>&1 &
PID=$!
echo "  新 PID=$PID"
for i in $(seq 1 90); do
  if curl -s http://127.0.0.1:18796/health 2>/dev/null | grep -q '"loaded":true'; then
    echo "  加载完成 (${i}0s)"
    break
  fi
  sleep 10
done

LOADED_SO=$(grep libvulkan_radeon.so /proc/$PID/maps 2>/dev/null | head -1 | awk '{print $6}')
LOADED_SHA=$(sha256sum "$LOADED_SO" 2>/dev/null | awk '{print $1}')
echo ""
echo "=== 5. 验证 ==="
echo "生产健康: $(curl -s http://127.0.0.1:18796/health)"
echo "加载 SO: $LOADED_SO"
echo "SO sha:  $LOADED_SHA"
echo "预期 26.3.2 sha: $NEW_SHA"
if [ "$LOADED_SHA" = "$NEW_SHA" ]; then
  echo "✅ 生产已成功运行 Mesa 26.3.2！"
else
  echo "❌ SO sha 不匹配！"
  exit 1
fi

echo ""
echo "=== 6. 升级后 baseline quick bench ==="
/home/luochenyi/AMD-Engine/target/release/bench-endpoint \
  --url http://127.0.0.1:18796 \
  --prompts copy --n 256 --seeds 3 --no-warmup 2>&1 | tail -8

echo ""
echo "========================================="
echo "升级完成！"
echo "回滚: sudo cp libvulkan_radeon.so.bak-26.2.4 libvulkan_radeon.so && systemctl restart amd-engine-server"
echo "========================================="

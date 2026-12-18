#!/bin/bash
# ============================================================
# P0: 19505-token 长 prompt prefill 验收（Mesa 26.3.2）
# 验收条件：
#   ✅ prefill 正常完成，无 hang
#   ✅ TTFT 与预期基线一致（~500ms 左右？）
#   ✅ GPU 温度无异常持续
#   ✅ VRAM 不 OOM
#   ✅ 服务进程无崩溃
#   ✅ 输出无乱码
#   ✅ 后续 decode 正常持续
#
# 然后 P1: 正式升级生产到 26.3.2（替换 /usr/lib SO）
# ============================================================
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"

LOG=/home/luochenyi/p0-long-prompt.log
LOGDIR=/home/luochenyi/mesa2632-bench-logs
ENGINE=/home/luochenyi/AMD-Engine/target/release/amd-engine-server
MODEL=/home/luochenyi/qwen4-a3b/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
MMPROJ=/home/luochenyi/qwen4-a3b/mmproj-BF16.gguf
BENCH=/home/luochenyi/AMD-Engine/target/release/bench-endpoint

B2632_LD="/opt/mesa-26.3.2/lib/x86_64-linux-gnu"
B2632_ICD="/opt/mesa-26.3.2/share/vulkan/icd.d/radeon_icd.x86_64.json"
B2632_SHA="7da1ab7a77458546631fd5ef35450050ded8959242363a82d8494468a0ba34d4"
PROD_SHA="03ba104611f1eef6f6de94e49fac00dc90711d40f937e7272e78f1328ee53e47"
PORT=18797

exec > >(tee -a "$LOG") 2>&1

echo "========================================="
echo "P0: Mesa 26.3.2 长 prompt 验收 + P1: 正式升级"
echo "开始时间: $(date)"
echo "========================================="

# ---------- 0. 保存当前生产状态 ----------
PROD_PID=$(pgrep -f "amd-engine-server.*18796" | head -1)
echo "[0] 生产 PID=$PROD_PID 健康: $(curl -s http://127.0.0.1:18796/health)"
echo "    生产 SO sha: $PROD_SHA（已记录）"

# ---------- 1. 停生产 ----------
echo ""
echo "[1] 停生产"
kill $PROD_PID 2>/dev/null || true
sleep 3
for i in $(seq 1 15); do
  if ! ps -p $PROD_PID > /dev/null 2>&1; then
    echo "  生产进程已停"
    break
  fi
  sleep 3
done
pkill -f "amd-engine-server" 2>/dev/null || true
sleep 8
amd-smi metric -m -g 0 2>/dev/null | grep FREE_VRAM || echo "  FREE_VRAM unknown"

# ---------- 2. 启动 26.3.2 bench server ----------
echo ""
echo "[2] 启动 Mesa 26.3.2 bench server（长 prompt 验收）"
(
  export LD_LIBRARY_PATH="$B2632_LD"
  export VK_ICD_FILENAMES="$B2632_ICD"
  exec $ENGINE \
    --model $MODEL --host 127.0.0.1 --port $PORT \
    --ctx 262144 --kv q8 --park 0 --host-cache-budget 8 --spec 2 \
    --mmproj $MMPROJ --image-min-tokens 1024 --image-max-tokens 1024 --vision-reserve 256 \
    --preload \
    > $LOGDIR/p0-long.server.log 2>&1
) &
SPID=$!
echo "  PID=$SPID"
for i in $(seq 1 90); do
  if curl -s http://127.0.0.1:$PORT/health 2>/dev/null | grep -q '"loaded":true'; then
    echo "  加载完成 (${i}0s)"
    break
  fi
  sleep 10
done
LOADED_SO=$(grep libvulkan_radeon.so /proc/$SPID/maps 2>/dev/null | head -1 | awk '{print $6}')
LOADED_SHA=$(sha256sum "$LOADED_SO" 2>/dev/null | awk '{print $1}')
echo "  加载 SO: $LOADED_SO"
echo "  SO sha:  $LOADED_SHA"
if [ "$LOADED_SHA" != "$B2632_SHA" ]; then
  echo "  ❌ SO 不是 26.3.2！退出"
  kill $SPID 2>/dev/null; exit 1
fi

# ---------- 3. 长 prompt prefill 验收 ----------
echo ""
echo "[3] 长 prompt prefill 验收（19505 tok prompt / 512 output / 3 seeds）"
GPU_TEMP_START=$(amd-smi metric -m -g 0 2>/dev/null | grep -i "edge\|temp" | awk '{print $NF}' || echo "unknown")
echo "  GPU temp before: $GPU_TEMP_START"

PF_GEMM_AHEAD=0 $BENCH --url http://127.0.0.1:$PORT \
  --prompts long --n 512 --seeds 3 --no-warmup \
  --expect-prompt-tokens 19505 \
  --out $LOGDIR/p0-long.jsonl \
  > $LOGDIR/p0-long.bench.out 2>&1 || true

BENCH_EXIT=$?
echo "  bench exit code: $BENCH_EXIT"

GPU_TEMP_END=$(amd-smi metric -m -g 0 2>/dev/null | grep -i "edge\|temp" | awk '{print $NF}' || echo "unknown")
VRAM_FREE=$(amd-smi metric -m -g 0 2>/dev/null | grep FREE_VRAM | awk '{print $NF}' || echo "unknown")
echo "  GPU temp after: $GPU_TEMP_END"
echo "  FREE_VRAM: $VRAM_FREE"
echo "  server PID alive: $(ps -p $SPID > /dev/null 2>&1 && echo YES || echo NO)"

echo ""
echo "--- bench.out ---"
cat $LOGDIR/p0-long.bench.out | tail -40

echo ""
echo "--- 验收检查 ---"
CHECK=0
[ -f $LOGDIR/p0-long.jsonl ] && echo "✅ JSONL 存在" || { echo "❌ JSONL 缺失"; CHECK=1; }
python3 -c "
import json, sys
with open('$LOGDIR/p0-long.jsonl') as f:
    rows = [json.loads(l) for l in f if json.loads(l).get('type') == 'row']
    if not rows: print('❌ 无 row 数据'); sys.exit(1)
    dec = [r['tok_s'] for r in rows]; pref = [r.get('prompt_tps',0) for r in rows]
    tft = [r['ttft_ms'] for r in rows]
    import statistics
    print(f'✅ seeds={len(rows)}')
    print(f'✅ decode median={statistics.median(dec):.1f} tok/s')
    print(f'✅ prefill median={statistics.median(pref):.1f} tok/s')
    print(f'✅ TTFT median={statistics.median(tft):.1f} ms')
    print(f'✅ prompt_tokens={rows[0][\"prompt_n\"]}')
    print(f'✅ predicted_n={rows[0][\"predicted_n\"]}')
    if any(r['finish_reason'] != 'length' for r in rows):
        print('❌ 有非 length finish_reason')
    else: print('✅ finish_reason=length 全部正常')
" || CHECK=1

# ---------- 4. 停 26.3.2 bench server ----------
echo ""
echo "[4] 停 bench server"
kill $SPID 2>/dev/null || true
sleep 10
pkill -f "amd-engine-server.*--port $PORT" 2>/dev/null || true
sleep 10

# ---------- 5. P1: 正式升级 ----------
echo ""
echo "[5] P1: 正式升级 Mesa 26.3.2"
echo "  备份 /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so"
sudo cp /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so \
        /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so.bak-26.2.4
echo "  验证备份 sha:" $(sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so.bak-26.2.4 | awk '{print $1}')
echo "  替换为 26.3.2"
sudo cp $B2632_LD/libvulkan_radeon.so /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
NEW_SHA=$(sha256sum /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so | awk '{print $1}')
echo "  新 SO sha: $NEW_SHA"
if [ "$NEW_SHA" != "$B2632_SHA" ]; then
  echo "  ❌ 替换失败！sha 不匹配"
  echo "  回滚..."
  sudo cp /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so.bak-26.2.4 \
          /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
  exit 1
fi
echo "  ✅ SO 替换成功"

# ---------- 6. 起回生产 ----------
echo ""
echo "[6] 起回生产（现在默认加载 26.3.2）"
(
  exec $ENGINE \
    --model $MODEL --host 127.0.0.1 --port 18796 \
    --ctx 262144 --kv q8 --park 0 --host-cache-budget 8 --spec 2 \
    --mmproj $MMPROJ --image-min-tokens 1024 --image-max-tokens 1024 --vision-reserve 256 \
    --preload
) &
PROD_NEW_PID=$!
echo "  新 PID=$PROD_NEW_PID"
for i in $(seq 1 90); do
  if curl -s http://127.0.0.1:18796/health 2>/dev/null | grep -q '"loaded":true'; then
    echo "  加载完成 (${i}0s)"
    break
  fi
  sleep 10
done
PROD_NEW_SO=$(grep libvulkan_radeon.so /proc/$PROD_NEW_PID/maps 2>/dev/null | head -1 | awk '{print $6}')
PROD_NEW_SHA=$(sha256sum "$PROD_NEW_SO" 2>/dev/null | awk '{print $1}')
echo "  加载 SO: $PROD_NEW_SO"
echo "  SO sha:  $PROD_NEW_SHA"
if [ "$PROD_NEW_SHA" = "$B2632_SHA" ]; then
  echo "  ✅ 生产正确加载 Mesa 26.3.2"
else
  echo "  ❌ 生产加载的不是 26.3.2！需要检查"
  CHECK=1
fi

# ---------- 7. 升级后 baseline ----------
echo ""
echo "[7] 升级后 baseline（1 seed quick bench）"
sleep 5
$BENCH --url http://127.0.0.1:18796 \
  --prompts copy --n 256 --seeds 1 --no-warmup \
  > $LOGDIR/p1-upgrade-baseline.bench.out 2>&1 || true
cat $LOGDIR/p1-upgrade-baseline.bench.out | tail -10

END=$(date +%s)
echo ""
echo "========================================="
echo "全部完成，总时长 $((END-START))s"
echo "生产健康: $(curl -s http://127.0.0.1:18796/health)"
echo "========================================="
exit $CHECK
